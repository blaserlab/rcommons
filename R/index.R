# CURRENT selects both tables with one rename. Readers never take a writer lock.
rc_index_dir <- function(cfg) file.path(cfg$cache, cfg$runtime, ".rcommons")
rc_index_files <- c("packages.tsv", "dependencies.tsv")

rc_index_read <- function(cfg, pending = FALSE) {
  base <- rc_index_dir(cfg)
  pointer <- file.path(base, "CURRENT")
  if (!file.exists(pointer) || (!pending && file.exists(file.path(base, "pending"))))
    return(NULL)
  tryCatch({
    stopifnot(.rc_storage_entry_type(dirname(base)) == "directory",
              .rc_storage_entry_type(base) == "directory")
    id <- readLines(pointer, warn = FALSE)
    stopifnot(length(id) == 3L, grepl("^index-[a-zA-Z0-9]+$", id[1L]))
    paths <- file.path(base, id[1L], rc_index_files)
    stopifnot(identical(unname(tools::md5sum(paths)), id[-1L]))
    read <- function(path) utils::read.delim(path, colClasses = "character",
      na.strings = character(), quote = '"', comment.char = "", fill = FALSE)
    r <- read(paths[1L])
    d <- read(paths[2L])
    stopifnot(identical(names(r), setdiff(names(rc_empty_records()), "cache")),
      identical(names(d), names(rc_empty_dependencies())), !anyNA(r), !anyNA(d),
      all(r$runtime == cfg$runtime), !anyDuplicated(r$hash),
      all(grepl("^[A-Za-z][A-Za-z0-9.]*$", r$package)),
      all(grepl("^[0-9]+([.-][0-9]+)*$", r$version)),
      all(grepl("^[0-9a-f]{64}$", r$hash)),
      all(d$parent == r$package[match(d$parent_hash, r$hash)]))
    id <- basename(dirname(r$path))
    stopifnot(all(grepl("^[0-9a-f]{12,64}$", id)), all(startsWith(r$hash, id)))
    prefix <- file.path(r$package, r$version, id)
    stopifnot(all(r$path == file.path(prefix, r$package)))
    r$path <- file.path(cfg$cache, cfg$runtime, r$path)
    r$cache <- rep(cfg$cache, nrow(r))
    list(records = r[names(rc_empty_records())], deps = d)
  }, error = function(e) {
    warning("Unreadable cache index in ", base, ". Scanning artifacts. Run cache_reindex().",
            call. = FALSE)
    NULL
  })
}

rc_index_scan <- function(cfg, builds = .rc_storage_artifacts(cfg)) {
  if (!length(builds)) return(list(records = rc_empty_records(), deps = rc_empty_dependencies()))
  records <- lapply(builds, function(x)
    .rc_storage_read_record(x$path, x$cache, x$runtime, verify = FALSE))
  deps <- lapply(builds, function(x) .rc_storage_read_dependencies(x$path))
  list(records = do.call(rbind, records), deps = do.call(rbind, deps))
}

rc_index_merge <- function(parts) {
  r <- rc_empty_records()
  d <- rc_empty_dependencies()
  for (part in parts) {
    keep <- !part$records$hash %in% r$hash
    r <- rbind(r, part$records[keep, , drop = FALSE])
    d <- rbind(d, part$deps[part$deps$parent_hash %in% part$records$hash[keep], , drop = FALSE])
  }
  rownames(r) <- rownames(d) <- NULL
  list(records = r, deps = d)
}

rc_index_view <- function(cfg, verbose = FALSE) {
  parts <- lapply(cfg$cache, function(root) {
    cfg$cache <- root
    part <- rc_index_read(cfg)
    if (is.null(part)) {
      part <- rc_index_scan(cfg)
      if (verbose && nrow(part$records)) message("Scanned unindexed cache: ", root)
    } else if (verbose) message("Read ", nrow(part$records), " indexed builds from ", root)
    part
  })
  rc_index_merge(parts)
}

# Caller holds .publish.lock. Keep the preceding generation for concurrent readers.
rc_index_write <- function(cfg, data) {
  base <- rc_index_dir(cfg)
  if (isTRUE(getOption("rcommons.timing"))) {
    started <- proc.time()[["elapsed"]]
    on.exit(message(sprintf("[rcommons] Index publication %.3f s", proc.time()[["elapsed"]] - started)), add = TRUE)
  }
  dir.create(base, recursive = TRUE, showWarnings = FALSE)
  if (.rc_storage_entry_type(base) != "directory") stop("Invalid index directory.")
  stage <- tempfile("index-", tmpdir = base)
  if (!dir.create(stage)) stop("Cannot stage cache index.")
  pointer <- file.path(base, "CURRENT")
  tmp <- tempfile("current-", tmpdir = base)
  on.exit(unlink(tmp), add = TRUE)
  old <- if (file.exists(pointer)) readLines(pointer, n = 1L, warn = FALSE)
  r <- data$records
  r$path <- file.path(r$package, r$version, basename(dirname(r$path)), basename(r$path))
  r$cache <- NULL
  paths <- file.path(stage, rc_index_files)
  write <- function(x, path) utils::write.table(x, path, sep = "\t", quote = TRUE,
    qmethod = "double", row.names = FALSE, na = "")
  write(r, paths[1L])
  write(data$deps, paths[2L])
  sums <- unname(tools::md5sum(paths))
  if (anyNA(sums)) stop("Failed to read staged index.")
  writeLines(c(basename(stage), sums), tmp)
  if (rc_multiwriter(dirname(base))) {
    if (!Sys.chmod(stage, "2770", use_umask = FALSE) ||
        !all(Sys.chmod(c(paths, tmp), "0640", use_umask = FALSE)))
      stop("Cannot set shared index permissions.")
  }
  rc_fault("index_before_commit")
  if (!file.rename(tmp, pointer)) stop("Cannot commit cache index.")
  dirty <- file.path(base, "pending")
  if (file.exists(dirty) && !file.remove(dirty)) stop("Cannot clear pending cache updates.")
  obsolete <- setdiff(list.files(base, "^index-[a-zA-Z0-9]+$"), c(basename(stage), old))
  if (length(obsolete)) unlink(file.path(base, obsolete), recursive = TRUE)
  invisible(data$records)
}

cache_reindex <- function(cache = NULL, config = NULL,
                          verbose = TRUE) {
  invisible(rc_manage("rc_cache_reindex", cache = cache,
                      config = rc_config(config), verbose = verbose))
}

rc_cache_reindex <- function(cache, config, verbose) {
  rc_management()
  cfg <- config
  rc_scalar_flag(verbose, "verbose")
  if (is.null(cache)) cache <- cfg$write_cache
  cfg$cache <- rc_normalize(rc_scalar_text(cache, "cache"), mustWork = TRUE)
  ns <- file.path(cfg$cache, cfg$runtime)
  if (.rc_storage_entry_type(ns) != "directory") stop("Expected runtime directory: ", ns)
  rc_with_lock(file.path(ns, ".publish.lock"), {
    data <- rc_index_scan(cfg)
    rc_index_write(cfg, data)
    if (verbose) message("Indexed ", nrow(data$records), " builds and ",
                         nrow(data$deps), " dependencies in ", ns)
    invisible(data$records)
  }, timeout = cfg$lock_timeout)
}

# Append before publishing. A crash at any later point forces a scan on read.
# Multiple concurrent imports can safely drain the same log under the lock.
rc_index_pending <- function(namespace, relative) {
  base <- file.path(namespace, ".rcommons")
  dir.create(base, showWarnings = FALSE)
  if (.rc_storage_entry_type(base) != "directory") stop("Invalid index directory.")
  if (!.rc_storage_entry_type(file.path(base, "pending")) %in% c("missing", "file"))
    stop("Invalid pending index log.")
  log <- file.path(base, "pending")
  fresh <- !file.exists(log)
  cat(relative, "\n", sep = "", file = log, append = TRUE)
  if (fresh && rc_multiwriter(namespace) && !Sys.chmod(log, "0660", use_umask = FALSE))
    stop("Cannot set shared journal permissions.")
}

rc_index_flush <- function(cfg) {
  if (!length(cfg$write_cache)) return(invisible(NULL))
  cfg$cache <- cfg$write_cache
  ns <- file.path(cfg$cache, cfg$runtime)
  pending <- file.path(rc_index_dir(cfg), "pending")
  if (!file.exists(pending)) return(invisible(NULL))
  if (.rc_storage_entry_type(rc_index_dir(cfg)) != "directory") stop("Invalid index directory.")
  rc_with_lock(file.path(ns, ".publish.lock"), {
    if (file.exists(pending)) {
      old <- rc_index_read(cfg, pending = TRUE)
      keys <- unique(readLines(pending, warn = FALSE))
      if (is.null(old) || !length(keys) ||
          !all(grepl("^[A-Za-z][A-Za-z0-9.]*/[0-9]+([.-][0-9]+)*/[0-9a-f]{12,64}$", keys))) {
        data <- rc_index_scan(cfg)
      } else {
        paths <- file.path(ns, keys)
        builds <- lapply(paths[dir.exists(paths)], function(path)
          list(path = path, cache = cfg$cache, runtime = cfg$runtime))
        data <- rc_index_merge(list(old, rc_index_scan(cfg, builds)))
      }
      rc_index_write(cfg, data)
    }
  }, timeout = cfg$lock_timeout)
}

# Start with the highest version of every requested package. Only branch
# when a constraint fails. Each branch excludes one conflicting build.
rc_index_select <- function(view, packages, automatic, systems = rc_system_versions(),
                            current = rc_empty_records(), dependencies = TRUE,
                            versions = NULL, hashes = NULL, fixed = NULL,
                            project_library = TRUE) {
  r <- rc_sort_records(view$records)
  if (project_library) r <- rc_project_records(r)
  if (length(versions)) r <- r[!r$package %in% names(versions) |
    r$version == versions[r$package], , drop = FALSE]
  if (length(hashes)) r <- r[!r$package %in% names(hashes) |
    r$hash == hashes[r$package], , drop = FALSE]
  if (!is.null(fixed)) r <- r[!r$package %in% fixed$package |
    r$hash %in% fixed$hash, , drop = FALSE]
  d <- view$deps
  packages <- rc_package_names(packages)
  if (automatic) {
    repeat {
      missing <- !d$package %in% c(names(systems), r$package)
      if (!any(missing)) break
      r <- r[!r$hash %in% d$parent_hash[missing], , drop = FALSE]
      d <- d[d$parent_hash %in% r$hash, , drop = FALSE]
    }
    packages <- intersect(packages, r$package)
  }
  absent <- setdiff(packages, r$package)
  if (length(absent)) stop("No cached build for ", paste(absent, collapse = ", "))
  gap <- NULL
  todo <- list(character())
  for (attempt in seq_len(10000L)) {
    excluded <- todo[[length(todo)]]
    todo[[length(todo)]] <- NULL
    candidates <- r[!r$hash %in% excluded, , drop = FALSE]
    top <- candidates[!duplicated(candidates$package), , drop = FALSE]
    needed <- packages
    repeat {
      s <- top[top$package %in% needed, , drop = FALSE]
      deps <- d[d$parent_hash %in% s$hash, , drop = FALSE]
      if (!dependencies) break
      more <- setdiff(intersect(deps$package, r$package), c("R", needed))
      if (!length(more)) break
      needed <- c(needed, more)
    }
    missing <- setdiff(needed, s$package)
    if (length(missing)) {
      choices <- deps$parent_hash[deps$package == missing[1L]]
      problem <- paste("Incompatible package set. No remaining compatible build for", missing[1L])
    } else {
      combined <- if (nrow(current)) rc_merge_records(current, s) else s
      deps <- rc_index_deps(combined, view)
      bad <- rc_invalid(combined, deps, systems, FALSE)
      if (!length(bad)) {
        cycle <- rc_cycle(combined, deps)
        if (!length(cycle)) {
          s <- s[match(needed, s$package), , drop = FALSE]
          rownames(s) <- rownames(deps) <- NULL
          return(list(records = s, deps = deps))
        }
        choices <- s$hash[s$package %in% cycle]
        problem <- paste("Dependency cycle in selected builds:", paste(cycle, collapse = ", "))
      } else {
        req <- deps[bad[1L], ]
        if (dependencies && !req$package %in% c(combined$package, names(systems)) &&
            req$parent_hash %in% s$hash) gap <- req$package
        choices <- intersect(c(s$hash[s$package == req$package], req$parent_hash), s$hash)
        problem <- paste("Incompatible package set:", req$parent, "requires", req$package,
                         req$op, req$version)
      }
    }
    alternatives <- candidates$package[duplicated(candidates$package)]
    for (id in rev(unique(choices))) {
      name <- s$package[match(id, s$hash)]
      if (name %in% alternatives || !name %in% packages)
        todo[[length(todo) + 1L]] <- c(excluded, id)
    }
    if (!length(todo)) {
      if (!is.null(gap)) stop(errorCondition(paste("Missing cached dependency", gap),
        package = gap, class = "rcommons_missing_dependency"))
      stop(problem, call. = FALSE)
    }
  }
  stop("Dependency selection exceeded 10000 states.")
}
