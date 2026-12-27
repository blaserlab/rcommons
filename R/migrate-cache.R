# Normal readers require the named payload and separate metadata.
rc_meta <- function(artifact) {
  meta <- file.path(artifact, ".rcommons")
  if (!dir.exists(meta) || isTRUE(nzchar(Sys.readlink(meta), keepNA = TRUE)))
    stop("Incomplete cache artifact (missing COMPLETE or unsafe .rcommons directory): ", artifact)
  meta
}

rc_payload <- function(artifact, name) file.path(artifact, rc_package_names(name))

# Maintenance only. An interrupted run can derive the same destinations
# again from the surviving full identities, without trusting the old index.
rc_consolidation_plan <- function(cfg, relink_only) {
  r <- rc_index_scan(cfg)$records
  if (!nrow(r)) stop("No builds for ", cfg$runtime)
  if (anyDuplicated(r$hash)) stop("Duplicate build identities. Review the cache.")
  old <- dirname(r$path)
  parent <- dirname(old)
  ids <- basename(old)
  reserved <- split(ids, parent)
  dest <- old
  for (i in order(r$hash)) {
    if (relink_only || nchar(ids[i]) != 64L) next
    slots <- substring(r$hash[i], 1L, seq(12L, 60L, 4L))
    used <- reserved[[parent[i]]]
    free <- setdiff(slots, used)
    if (length(free)) {
      dest[i] <- file.path(parent[i], free[1L])
      reserved[[parent[i]]] <- c(used, free[1L])
    }
  }
  alias <- logical(nrow(r))
  for (i in seq_len(nrow(r))) {
    a <- old[i]
    name <- r$package[i]
    entries <- list.files(a, all.files = TRUE, no.. = TRUE)
    if (length(setdiff(entries, c(".rcommons", name, "package"))))
      stop("Unexpected cache entry in ", a)
    if (name != "package" && "package" %in% entries) {
      link <- file.path(a, "package")
      if (.rc_storage_entry_type(link) != "link" || !identical(Sys.readlink(link), name))
        stop("Unexpected package alias: ", link)
      if (!relink_only && file.info(a)$uname != unname(Sys.info()[["user"]]))
        stop("Only the build owner can retire this alias: ", link)
      alias[i] <- !relink_only
    }
    if (dest[i] != a && (.rc_storage_exists(dest[i]) || file.access(parent[i],3L) != 0L))
      stop("Cannot move build to ", dest[i])
  }
  data.frame(package=r$package, version=r$version, hash=r$hash,
             from=old, to=dest, remove_alias=alias, links=integer(nrow(r)))
}

rc_generation_dirs <- function(cfg) {
  base <- file.path(cfg$library_root, cfg$user_key)
  children <- function(path, pattern) {
    if (.rc_storage_entry_type(path) == "missing") return(character())
    if (.rc_storage_entry_type(path) != "directory" || file.access(path,5L) != 0L)
      stop("Unsafe or unreadable library directory: ", path)
    paths <- list.files(path, pattern=pattern, full.names=TRUE)
    for (p in paths) if (.rc_storage_entry_type(p) != "directory")
      stop("Unexpected library entry: ", p)
    paths
  }
  dirs <- character()
  if (.rc_storage_entry_type(base) == "missing") return(dirs)
  if (.rc_storage_entry_type(base) != "directory") stop("Unsafe user library: ", base)
  for (tag in unique(c(cfg$runtime, rc_legacy_runtime(cfg)))) {
    for (p in children(file.path(base,tag), "^p-")) {
      gs <- children(file.path(p,"generations"), "^[0-9]{12}$")
      for (g in gs) {
        if (file.access(g,5L) != 0L) stop("Unreadable generation: ",g)
        if (file.exists(file.path(g,"COMPLETE"))) dirs <- c(dirs,g)
      }
    }
  }
  dirs
}

rc_retarget_plan <- function(cfg, plan) {
  updates <- list()
  counts <- integer(nrow(plan))
  for (g in rc_generation_dirs(cfg)) {
    file <- file.path(g, "manifest.rds")
    lib <- file.path(g, "library")
    if (.rc_storage_entry_type(file) != "file" || .rc_storage_entry_type(lib) != "directory")
      stop("Invalid committed generation: ", g)
    m <- readRDS(file)
    if (!identical(m$runtime,cfg$runtime) || !identical(m$user,cfg$user) ||
        !identical(m$generation,basename(g)) || !identical(m$schema,1L))
      stop("Unexpected generation identity: ", file)
    r <- m$records
    if (!is.data.frame(r) || !all(names(rc_empty_records()) %in% names(r)) ||
        !is.data.frame(m$links) || !all(c("package","mode","target") %in% names(m$links)) ||
        anyDuplicated(m$links$package) || anyNA(r$cache))
      stop("Invalid project records: ",file)
    if (file.access(lib,5L) != 0L) stop("Unreadable library: ",lib)
    extra <- setdiff(list.files(lib,all.files=TRUE,no..=TRUE),r$package)
    if (length(extra)) {
      to <- Sys.readlink(file.path(lib,extra))
      if (any(startsWith(to,paste0(cfg$cache,"/")),na.rm=TRUE))
        stop("Untracked cache link. Review ",lib)
    }
    idx <- which(r$cache == cfg$cache)
    if (!length(idx)) next
    rows <- match(r$hash[idx],plan$hash)
    pos <- match(r$package[idx],m$links$package)
    if (anyNA(rows) || anyNA(pos) || anyDuplicated(r$package) ||
        any(plan$package[rows] != r$package[idx]) || any(plan$version[rows] != r$version[idx]))
      stop("Missing or inconsistent exact build in ", file)
    links <- targets <- previous <- character()
    before <- m
    for (k in seq_along(idx)) {
      i <- idx[k]; j <- rows[k]; h <- pos[k]
      name <- r$package[i]
      target <- file.path(plan$to[j], name)
      dirs <- unique(c(plan$from[j], plan$to[j], file.path(dirname(plan$to[j]), r$hash[i])))
      allowed <- c(file.path(dirs,name),file.path(dirs,"package"))
      if (!all(c(r$path[i], m$links$target[h]) %in% allowed))
        stop("Unexpected recorded path for ", name, " in ", g)
      if (m$links$mode[h] == "symlink") {
        link <- file.path(lib, name)
        actual <- Sys.readlink(link)
        if (!actual %in% allowed) stop("Unexpected project link: ",link)
        if (actual != target) {
          links <- c(links,link)
          targets <- c(targets,target)
          previous <- c(previous,actual)
          counts[j] <- counts[j] + 1L
        }
      } else if (m$links$mode[h] != "copy") stop("Unexpected link mode in ", g)
      m$records$path[i] <- target
      m$links$target[h] <- target
    }
    if (length(links) || !identical(m,before)) {
      if (file.access(g,3L) != 0L || (length(links) && file.access(lib,3L) != 0L))
        stop("Cannot repair ", g)
      updates[[g]] <- list(file=file, before=before, after=m, links=links,
                           targets=targets, previous=previous)
    }
  }
  list(counts=counts, updates=updates)
}

rc_replace_link <- function(link, target, previous) {
  if (!identical(Sys.readlink(link), previous)) stop("Link changed: ", link)
  tmp <- tempfile(".relink-",tmpdir=dirname(link))
  on.exit(unlink(tmp))
  if (!file.symlink(target,tmp) || !file.rename(tmp,link)) stop("Cannot replace ",link)
}

rc_replace_manifest <- function(file, before, after) {
  if (.rc_storage_entry_type(file) != "file" || !identical(readRDS(file),before))
    stop("Manifest changed: ", file)
  tmp <- tempfile(".manifest-",tmpdir=dirname(file))
  on.exit(unlink(tmp))
  rc_atomic_save_rds(after,tmp)
  if (!Sys.chmod(tmp,file.info(file)$mode,use_umask=FALSE) || !file.rename(tmp,file))
    stop("Cannot replace ",file)
}

rc_retarget_apply <- function(cfg, changes) {
  for (u in changes) {
    for (i in seq_along(u$links))
      rc_replace_link(u$links[i],u$targets[i],u$previous[i])
    # Refresh only identical exports. Never replace a colleague's selection,
    # a newer generation, or an independently edited project catalog.
    project <- u$before$project
    export <- file.path(project,"library_catalogs",cfg$user_key,cfg$runtime,"manifest.rds")
    if (file.exists(export) && identical(rc_normalize(export),export) &&
        .rc_storage_entry_type(export) == "file" && identical(readRDS(export),u$before)) {
      if (file.access(dirname(export),3L) == 0L)
        rc_replace_manifest(export,u$before,u$after)
      else message("Read-only export. Run sync_catalog() when writable: ", export)
    }
    rc_replace_manifest(u$file,u$before,u$after)
  }
}

rc_drop_alias <- function(dir, name) {
  link <- file.path(dir,"package")
  if (name == "package" || !identical(Sys.readlink(link),name))
    stop("Refusing to remove unexpected entry: ",link)
  if (!Sys.chmod(dir,"0755",use_umask=FALSE)) stop("Cannot unseal ",dir)
  on.exit(if (!Sys.chmod(dir,"0555",use_umask=FALSE)) stop("Cannot seal ",dir))
  if (!file.remove(link)) stop("Cannot retire ",link)
}

cache_consolidate <- function(cache, dry_run = TRUE, config = NULL,
                              relink_only = FALSE, verbose = TRUE) {
  if (.Platform$OS.type != "unix") stop("Consolidation requires Unix.")
  rc_scalar_flag(dry_run,"dry_run")
  rc_scalar_flag(relink_only,"relink_only")
  rc_scalar_flag(verbose,"verbose")
  if (!dry_run && !is.null(getOption("rcommons.active")))
    stop("Close project sessions and run from Rscript --vanilla.")
  rc_manage("rc_cache_consolidate", cache = cache, dry_run = dry_run,
            config = rc_config(config), relink_only = relink_only, verbose = verbose)
}

rc_cache_consolidate <- function(cache, dry_run, config, relink_only, verbose) {
  rc_management()
  cfg <- config
  cfg$cache <- rc_normalize(rc_scalar_text(cache,"cache"),mustWork=TRUE)
  ns <- file.path(cfg$cache,cfg$runtime)
  if (.rc_storage_entry_type(ns) != "directory") stop("Missing runtime: ", ns)
  if (!dry_run && !relink_only && rc_multiwriter(ns))
    stop("Consolidate only a single-owner cache during a maintenance window.")
  run <- function() {
    plan <- rc_consolidation_plan(cfg,relink_only)
    changes <- rc_retarget_plan(cfg,plan)
    plan$links <- changes$counts
    moves <- which(plan$from != plan$to)
    aliases <- which(plan$remove_alias)
    if (verbose) message(if (dry_run) "Preview: " else "Maintenance: ", nrow(plan),
      " builds, ", length(moves)," moves, ",length(aliases)," aliases, ",
      sum(plan$links)," links in ",length(changes$updates)," affected generations.")
    if (dry_run) return(rc_display(plan))
    dirty <- file.exists(file.path(ns,".rcommons","pending"))
    if (!length(moves) && !length(aliases) && !length(changes$updates) &&
        (relink_only || (!dirty && !is.null(rc_index_read(cfg))))) return(rc_display(plan))
    if (!relink_only) rc_index_pending(ns,"rebuild")
    rc_retarget_apply(cfg, changes$updates)
    rc_fault("consolidate_before_move")
    for (i in moves) {
      if (.rc_storage_exists(plan$to[i]) || !file.rename(plan$from[i],plan$to[i]))
        stop("Cannot move ", plan$from[i])
      rc_fault("consolidate_after_move")
    }
    for (i in aliases) rc_drop_alias(plan$to[i],plan$package[i])
    after <- rc_index_scan(cfg)
    ix <- match(plan$hash,after$records$hash)
    if (anyNA(ix) || length(ix) != nrow(after$records) ||
        any(after$records$path[ix] != file.path(plan$to,plan$package)))
      stop("Cache identities changed during consolidation.")
    if (length(rc_retarget_plan(cfg,plan)$updates)) stop("Unresolved project links.")
    if (!relink_only) rc_index_write(cfg,after)
    rc_display(plan)
  }
  if (dry_run || relink_only) run() else
    rc_with_lock(file.path(ns,".publish.lock"), run(), timeout=cfg$lock_timeout)
}
