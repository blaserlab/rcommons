# Activation must not load management packages or hash a whole library.
# Unix links are normally absolute. Resolve only nonstandard link targets.
rc_external_scan <- function(paths, manifest, full = FALSE) {
  lib <- paths$library
  records <- rc_project_records(manifest$records)
  entries <- setdiff(list.files(lib, all.files = TRUE, no.. = TRUE), "rcommons")
  names <- records$package
  extra <- setdiff(entries, names)
  missing <- setdiff(names, entries)
  present <- intersect(names, entries)
  mode <- manifest$links$mode[match(present, manifest$links$package)]
  copied <- present[mode == "copy"]
  linked <- setdiff(present, copied)
  targets <- records$path[match(linked, names)]
  if (length(linked)) {
    locations <- file.path(lib, linked)
    actual <- if (.Platform$OS.type == "windows")
      normalizePath(locations, winslash = "/", mustWork = FALSE) else Sys.readlink(locations)
    different <- is.na(actual) | actual != targets
    linked <- linked[different]
  }
  # An unexpected link is never an installation to publish. This also
  # distinguishes a replaced junction from an ordinary Windows directory.
  candidates <- character()
  unsafe <- character()
  for (name in c(extra, linked, copied)) {
    path <- file.path(lib, name)
    link <- Sys.readlink(path)
    if (isTRUE(nzchar(link, keepNA = TRUE)) ||
        (.Platform$OS.type == "windows" &&
         !.rc_storage_same_path(normalizePath(path, winslash = "/", mustWork = FALSE), path))) {
      if (name %in% linked &&
          .rc_storage_same_path(rc_normalize(path), records$path[match(name, names)])) next
      unsafe <- c(unsafe, name)
      next
    }
    # pkgdepends leaves its private working directory alongside packages.
    if (name == "_cache" && dir.exists(path)) next
    if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", name) || !dir.exists(path) ||
        !file.exists(file.path(path, "DESCRIPTION"))) {
      unsafe <- c(unsafe, name)
      next
    }
    if (name %in% copied) {
      i <- match(name, names)
      if (full) {
        if (identical(rc_hash_package(path), records$hash[i])) next
      } else {
        sums <- unname(tools::md5sum(file.path(c(path, records$path[i]), "DESCRIPTION")))
        if (!anyNA(sums) && sums[1L] == sums[2L]) next
      }
    }
    candidates <- c(candidates, name)
  }
  list(packages = candidates, unsafe = unsafe, missing = missing)
}

rc_external_notice <- function(scan) {
  lines <- character()
  if (length(scan$unsafe))
    lines <- paste0("Unexpected library entries or install locks (inspect before proceeding): ",
                    paste(scan$unsafe, collapse = ", "))
  if (length(scan$packages))
    lines <- c(lines, paste0("External package installations detected: ",
                             paste(scan$packages, collapse = ", ")),
               "Run rcommons::adopt() to keep them or rcommons::discard() to revert.",
               "Preview either operation with dry_run = TRUE.")
  paste(lines, collapse = "\n")
}

# Keep activation separate from the full error text used by managed operations.
rc_external_banner <- function(scan) {
  n <- length(scan$packages)
  if (!n && !length(scan$unsafe)) return("")
  lines <- c("", "=== rcommons WARNING ===================================")
  if (n) {
    shown <- scan$packages[seq_len(min(n, 6L))]
    if (n > length(shown)) shown <- c(shown, paste("and", n - length(shown), "more"))
    lines <- c(lines, paste(n, if (n == 1L) "package" else "packages",
                            "installed outside rcommons"),
               strwrap(paste(shown, collapse = ", "), width = 56L, indent = 2L, exdent = 2L))
  }
  if (length(scan$unsafe)) {
    lines <- c(lines, "Inspect unexpected entries or install locks first.",
               paste0("  ", paste(scan$unsafe, collapse = ", ")))
  } else {
    lines <- c(lines, "", "  Preview    rcommons::adopt(dry_run = TRUE)",
               "  Keep       rcommons::adopt()",
               "  Discard    rcommons::discard()")
  }
  paste(c(lines, strrep("=", 56L), ""), collapse = "\n")
}

# Check again under project.lock, immediately before the atomic rename.
# External installers do not participate in rcommons locking.
rc_external_guard <- function(paths, config, external = NULL, full = FALSE) {
  manifest <- rc_manifest(paths$project, config, paths)
  if (is.null(manifest)) return(invisible(NULL))
  scan <- rc_external_scan(paths, manifest, full)
  if (is.null(external)) {
    notice <- rc_external_notice(scan)
    if (nzchar(notice)) stop(notice, call. = FALSE)
  } else {
    if (length(scan$unsafe) || length(scan$missing) ||
        !setequal(scan$packages, names(external$hashes)))
      stop("Project library changed during ", external$operation, ". Review it again.", call. = FALSE)
    for (name in scan$packages) {
      path <- file.path(paths$library, name)
      if (.rc_storage_entry_type(path) != "directory" ||
          !identical(rc_hash_package(path), external$hashes[[name]]))
        stop("External package changed during ", external$operation, ": ", name, call. = FALSE)
    }
  }
  invisible(NULL)
}

adopt <- function(project = getwd(), config = NULL, dry_run = FALSE, verbose = TRUE) {
  rc_external_action("adopt", project, config, dry_run, verbose)
}

discard <- function(project = getwd(), config = NULL, dry_run = FALSE, verbose = TRUE) {
  rc_external_action("discard", project, config, dry_run, verbose)
}

rc_external_action <- function(action, project, config, dry_run, verbose) {
  project <- rc_project(project)
  config <- rc_config(config)
  dry_run <- rc_scalar_flag(dry_run, "dry_run")
  verbose <- rc_scalar_flag(verbose, "verbose")
  paths <- rc_project_paths(project, config)
  active <- getOption("rcommons.active")
  if (identical(active$project, project) && !identical(active$generation, paths$generation))
    stop("This session uses an older generation. Restart in the project before proceeding.",
         call. = FALSE)
  args <- list(action = action, project = project, config = config, expected = paths$generation,
               dry_run = dry_run, verbose = verbose)
  if (dry_run || rc_worker()) {
    result <- rc_display(do.call(rc_manage, c(list("rc_external_update"), args)))
    if (dry_run) return(result)
    return(invisible(result))
  }
  invisible(rc_display(rc_mutation("rc_external_update", args, project, config)))
}

rc_external_update <- function(action, project, config, expected, dry_run, verbose) {
  paths <- rc_project_paths(project, config)
  apply_action <- function() {
    if (!identical(rc_project_paths(project, config)$generation, expected))
      stop("Project generation changed. Review it again.")
    manifest <- rc_manifest(project, config, paths)
    if (is.null(manifest)) stop("No initialized project library. Run rcommons::init() first.")
    if (!dry_run && .rc_storage_exists(file.path(paths$generations, ".pending")))
      stop("An installation is pending. Review it before proceeding. ",
           "cache_resume(discard = TRUE) abandons unpublished pending work.", call. = FALSE)
    rc_management()
    if (.rc_storage_entry_type(paths$library) != "directory")
      stop("Missing or unsafe project library.")
    scan <- rc_external_scan(paths, manifest, full = TRUE)
    if (length(scan$unsafe)) stop(rc_external_notice(scan), call. = FALSE)
    if (length(scan$missing))
      stop("Missing managed packages require inspection: ", paste(scan$missing, collapse = ", "))
    run <- switch(action, adopt = rc_adopt_library, discard = rc_discard_library)
    run(paths, config, manifest, scan$packages, dry_run, verbose)
  }
  if (dry_run) return(apply_action())
  rc_with_lock(file.path(paths$root, "install.lock"), apply_action(), timeout = config$lock_timeout)
}

rc_adopt_library <- function(paths, config, manifest, packages, dry_run, verbose) {
  if (!length(packages)) {
    if (verbose) message("No external package installations detected.")
    return(data.frame(package = character(), version = character(), change = character(),
                      action = character(), cache = character(), hash = character()))
  }
  # Validate the entire proposed selection before publishing the first build.
  view <- rc_index_view(config)
  old <- rc_project_records(manifest$records)
  keep <- rc_exact_records(old[!old$package %in% packages, , drop = FALSE], view)
  hashes <- versions <- character(length(packages))
  desc <- deps <- vector("list", length(packages))
  for (i in seq_along(packages)) {
    name <- packages[i]
    path <- file.path(paths$library, name)
    if (.rc_storage_entry_type(path) != "directory") stop("Unsafe external package: ", name)
    hashes[i] <- rc_hash_package(path)
    d <- rc_installed_identity(path, name)
    if (.rc_storage_description_field(d, "Priority") == "base")
      stop("Cannot adopt base package: ", name)
    .rc_storage_check_built(d, path)
    desc[[i]] <- d
    versions[i] <- d[["Version"]]
    deps[[i]] <- rc_parse_dependencies(d, name, hashes[i])
  }
  proposed <- rbind(keep[c("package", "version")], data.frame(package = packages, version = versions))
  requirements <- rbind(rc_index_deps(keep, view), do.call(rbind, deps))
  rc_validate_set(proposed, requirements = requirements)
  rc_check_cycles(proposed, requirements)
  hit <- match(hashes, view$records$hash)
  new <- is.na(hit)
  destination <- view$records$cache[hit]
  destination[new] <- if (length(config$write_cache)) config$write_cache else NA_character_
  plan <- data.frame(package = packages, version = versions,
                     change = ifelse(packages %in% old$package, "replace", "add"),
                     action = ifelse(new, "publish", "reuse"), cache = destination, hash = hashes)
  for (i in which(!new)) rc_assert_record(view$records[hit[i], , drop = FALSE], verify = TRUE)
  if (dry_run) return(plan)
  if (any(new) && !length(config$write_cache))
    stop("No writable cache for new builds: ", paste(packages[new], collapse = ", "))
  if (verbose) message("Adopting ", length(packages), " packages. Publishing ", sum(new),
                       " and reusing ", sum(!new), ".")
  for (i in which(new)) {
    path <- file.path(paths$library, packages[i])
    if (.rc_storage_entry_type(path) != "directory") stop("External package changed: ", packages[i])
    .rc_storage_publish(path, desc[[i]], hashes[i], config,
                        .rc_storage_source(NULL, packages[i], desc[[i]]))
  }
  rc_index_flush(config)
  updated <- rc_index_view(config)
  wanted <- data.frame(package = packages, version = versions, hash = hashes, runtime = config$runtime)
  combined <- rc_merge_records(keep, rc_exact_records(wanted, updated))
  rc_commit(combined, paths$project, config, reason = "adopt", expected = paths$generation,
            verbose = verbose, external = list(operation = "adoption",
              hashes = stats::setNames(hashes, packages)))
  plan
}
