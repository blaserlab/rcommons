# Publish from an already installed cache without resolving or reinstalling.
cache_transfer <- function(from, to, packages = NULL, dry_run = FALSE,
                           config = NULL, verbose = TRUE,
                           verify = FALSE) {
  rc_manage("rc_cache_transfer", from = from, to = to, packages = packages,
            dry_run = dry_run, config = rc_config(config), verbose = verbose,
            verify = verify)
}

rc_cache_transfer <- function(from, to, packages, dry_run, config, verbose, verify) {
  rc_scalar_flag(verify, "verify")
  rc_management()
  cfg <- config
  rc_scalar_flag(dry_run, "dry_run")
  rc_scalar_flag(verbose, "verbose")
  from <- rc_normalize(rc_scalar_text(from, "from"), mustWork = TRUE)
  to <- rc_normalize(rc_scalar_text(to, "to"), mustWork = TRUE)
  if (!dir.exists(from) || !dir.exists(to) ||
      startsWith(paste0(to, "/"), paste0(from, "/")) ||
      startsWith(paste0(from, "/"), paste0(to, "/")))
    stop("Use two separate, non-nested cache directories.")
  src <- dst <- cfg
  src$cache <- from
  src$write_cache <- character()
  dst$cache <- dst$write_cache <- to
  rows <- rc_cache_catalog(src, verify = FALSE, verbose = FALSE)
  if (!is.null(packages)) {
    rc_package_names(packages)
    missing <- setdiff(packages, rows$package)
    if (length(missing)) stop("Missing source packages: ", paste(missing, collapse = ", "))
    rows <- rows[rows$package %in% packages, , drop = FALSE]
  }
  if (!nrow(rows)) stop("No source builds for ", cfg$runtime)
  rc_transfer_rows(rows, dst, dry_run, verbose, verify)
}

rc_transfer_rows <- function(rows, dst, dry_run, verbose, verify) {
  to <- dst$write_cache
  existing <- rc_cache_catalog(dst, verify = FALSE, verbose = FALSE)
  key <- function(x) paste(x$package, x$version, x$hash, sep = "/")
  hit <- match(key(rows), key(existing))
  result <- rows[c("package", "version", "hash", "runtime")]
  result$action <- ifelse(is.na(hit), "copy", "reuse")
  result$path <- file.path(to, dst$runtime, key(rows), rows$package)
  result$path[!is.na(hit)] <- existing$path[hit[!is.na(hit)]]
  if (dry_run) for (i in which(is.na(hit))) {
    parent <- file.path(to, dst$runtime, rows$package[i], rows$version[i])
    prior <- dirname(result$path[seq_len(i-1L)])
    reserved <- basename(prior[dirname(prior) == parent])
    result$path[i] <- file.path(rc_cache_slot(parent, rows$hash[i], reserved), rows$package[i])
  }
  progress <- rc_progress("Checking builds", rows$package, verbose)
  for (i in seq_len(nrow(rows))) {
    progress(i)
    rc_assert_record(rows[i, , drop = FALSE], verify = verify)
    desc <- rc_read_description(rows$path[i])
    .rc_storage_check_built(desc, rows$path[i])
    if (!is.na(hit[i])) rc_assert_record(existing[hit[i], , drop = FALSE], verify = verify)
  }
  progress()
  if (dry_run) return(rc_display(result))
  progress <- rc_progress("Transferring", rows$package, verbose)
  for (i in seq_len(nrow(rows))) {
    progress(i)
    if (is.na(hit[i])) {
      desc <- rc_read_description(rows$path[i])
      out <- .rc_storage_publish(rows$path[i], desc, rows$hash[i], dst, rows$source[i])
      if (!identical(key(out), key(rows[i, , drop = FALSE]))) stop("Unexpected published build.")
      result$path[i] <- out$path
      result$action[i] <- "copied"
    } else result$action[i] <- "reused"
  }
  progress()
  rc_index_flush(dst)
  if (verbose) message(sum(is.na(hit)), " copied, ", sum(!is.na(hit)), " reused.")
  rc_display(result)
}

# Promote the caller's own artifacts. Never remove a personal target:
# old generations can continue to reference it indefinitely.
promote <- function(packages = NULL, dry_run = FALSE, config = NULL,
                    verbose = TRUE,
                    verify = FALSE) {
  rc_manage("rc_promote", packages = packages, dry_run = dry_run,
            config = rc_config(config), verbose = verbose, verify = verify)
}

rc_promote <- function(packages, dry_run, config, verbose, verify) {
  rc_management()
  rc_scalar_flag(dry_run, "dry_run")
  rc_scalar_flag(verbose, "verbose")
  rc_scalar_flag(verify, "verify")
  cfg <- config
  dst <- src <- cfg
  dst$cache <- dst$write_cache <- rc_scopes(cfg, "shared")
  src$cache <- rc_scopes(cfg, "personal")
  src$write_cache <- character()
  if (!length(cfg$write_cache)) stop("Cannot promote under a read-only policy.")
  if (!dry_run && !rc_can_publish(dst$cache, cfg$runtime))
    stop("Shared cache publication requires publisher access.")
  if (dir.exists(src$cache) && identical(rc_normalize(src$cache), rc_normalize(dst$cache)))
    stop("Personal and shared caches must be separate.")
  personal <- rc_index_view(src)
  shared <- rc_index_view(dst)
  rows <- personal$records
  if (!is.null(packages)) {
    packages <- rc_package_names(packages)
    absent <- setdiff(packages, rows$package)
    if (length(absent)) stop("Missing personal builds: ", paste(absent, collapse = ", "))
    # Roots must be personal. Shared-only dependencies are already installed.
    view <- rc_index_merge(list(personal, shared))
    view$records <- view$records[!view$records$package %in% packages |
      view$records$cache == src$cache, , drop = FALSE]
    selection <- rc_index_select(view, packages, FALSE, project_library = FALSE)
    rows <- rows[rows$hash %in% selection$records$hash, , drop = FALSE]
  } else if (nrow(rows)) {
    # All versions are eligible. Check that each hard requirement has a
    # candidate, without requiring mutually exclusive versions in one library.
    view <- rc_index_merge(list(personal, shared))
    deps <- personal$deps
    systems <- rc_system_versions()
    versions <- split(view$records$version, view$records$package)
    for (i in seq_len(nrow(deps))) {
      name <- deps$package[i]
      available <- c(versions[[name]], unname(systems[name]))
      available <- available[!is.na(available)]
      if (!length(available) || !any(rc_version_ok(available, deps$op[i], deps$version[i])))
        stop("Unsatisfied requirement for ", deps$parent[i], ": ", name)
    }
  }
  if (!nrow(rows)) {
    out <- rows[c("package", "version", "hash", "runtime")]
    out$action <- out$path <- character()
    return(out)
  }
  rc_transfer_rows(rows, dst, dry_run, verbose, verify)
}

# Side-by-side migration keeps existing symlinks and rollback generations valid.
cache_compact <- function(from, to, dry_run = TRUE, config = NULL,
                          verbose = TRUE) {
  cfg <- rc_config(config)
  dest <- rc_normalize(rc_scalar_text(to, "to"), mustWork = TRUE)
  ns <- file.path(dest, cfg$runtime)
  if (file.exists(ns)) stop("Use a fresh destination for this runtime. Resume with cache_transfer().")
  cache_transfer(from, dest, dry_run = dry_run, config = cfg, verbose = verbose,
                 verify = !dry_run)
}
