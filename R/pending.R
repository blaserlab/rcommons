# One private, unnumbered generation per user, project and runtime. The install
# lock is separate from project.lock so a long pak job never blocks readers
# or rollback. rc_commit checks the starting generation again under project.lock.
cache_resume <- function(project = getwd(), config = NULL, verbose = TRUE,
                         discard = FALSE) {
  project <- rc_project(project)
  config <- rc_config(config)
  verbose <- rc_scalar_flag(verbose, "verbose")
  discard <- rc_scalar_flag(discard, "discard")
  if (!rc_worker()) {
    args <- list(project = project, config = config, verbose = verbose, discard = discard)
    if (discard) return(invisible(rc_subprocess("cache_resume", args, stream = verbose)))
    result <- rc_mutation("cache_resume", args, project, config)
    attr(result, "rcommons.receipt") <- attr(result, "rcommons.summary") <- NULL
    return(invisible(rc_display(result)))
  }
  rc_pending_install(project, config, verbose, discard = discard)
}

rc_pending_cleanup <- function(root) {
  # Detach before recursive cleanup. Even a crash during cleanup cannot make
  # a partially deleted installation eligible for another commit.
  trash <- tempfile(".discard-", tmpdir = dirname(root))
  if (!file.rename(root, trash)) {
    warning("Cannot detach pending installation: ", root)
    return(invisible(FALSE))
  }
  tryCatch(rc_unlink_entry(trash), error = function(e)
    warning("Could not finish cleaning ", trash, ": ", conditionMessage(e)))
  invisible(TRUE)
}

rc_pending_install <- function(project, config, verbose, request = NULL, refs = NULL,
                               reuse = NULL, discard = FALSE) {
  paths <- rc_project_paths(project, config)
  root <- file.path(paths$generations, ".pending")
  rc_with_lock(file.path(paths$root, "install.lock"), {
    kind <- .rc_storage_entry_type(root)
    if (!kind %in% c("missing", "directory")) stop("Unsafe pending installation path.")
    if (is.null(request) && kind == "missing")
      stop("No pending installation for this project and runtime.", call. = FALSE)
    if (discard) {
      if (!rc_pending_cleanup(root)) stop("Could not discard pending installation.")
      return(invisible(TRUE))
    }
    if (!is.null(request) && kind != "missing")
      stop("An installation is pending. Run cache_resume() or cache_resume(discard = TRUE).",
           call. = FALSE)
    rc_external_guard(paths, config, full = TRUE)
    rc_pending_run(root, project, config, verbose, request, refs, reuse)
  }, timeout = config$lock_timeout)
}

# pkgdepends creates _cache inside the target library for extraction and
# locking. Keep it outside next/ so it cannot become part of a generation.
rc_pending_validate_stage <- function(stage, root, entries) {
  scratch <- file.path(stage, "_cache")
  kind <- .rc_storage_entry_type(scratch)
  if (kind != "missing") {
    parked <- file.path(root, "pak-cache")
    if (kind != "directory" || .rc_storage_exists(parked) ||
        !file.rename(scratch, parked))
      stop("Cannot set aside pak's _cache directory in ", stage, call. = FALSE)
  }
  actual <- list.files(stage, all.files = TRUE, no.. = TRUE)
  extra <- setdiff(actual, entries)
  if (length(extra))
    stop("Unexpected pending library entries in ", stage, ": ",
         paste(sQuote(extra), collapse = ", "), call. = FALSE)
  invalid <- entries[vapply(file.path(stage, entries), .rc_storage_entry_type, "") != "directory"]
  if (length(invalid))
    stop("Missing or invalid staged package directories: ",
         paste(sQuote(invalid), collapse = ", "), call. = FALSE)
}

rc_pending_run <- function(root, project, config, verbose, request, refs, reuse) {
  resuming <- is.null(request)
  next_dir <- file.path(root, "next")
  stage <- file.path(next_dir, "library")
  staged <- file.path(root, "staged.rds")
  ready <- file.path(root, "ready.rds")
  context <- list(project = project, user = config$user, runtime = config$runtime,
                  cache = config$cache, write_cache = config$write_cache,
                  method = config$link_method, repos = config$repos)
  # With no pin, keep the context identical to pre-9027 pending installs.
  context$bioc_version <- config$bioc_version
  if (!is.null(request)) {
    if (!length(config$write_cache))
      stop("Installation needs a writable cache.", call. = FALSE)
    if (!dir.create(root, recursive = TRUE, mode = "0700", showWarnings = FALSE))
      stop("Cannot create pending generation: ", root)
    on.exit(if (dir.exists(root) && !file.exists(staged) && !file.exists(ready))
      rc_pending_cleanup(root), add = TRUE)
    if (!dir.create(stage, recursive = TRUE)) stop("Cannot create pending library.")
    if (verbose) message("Resolving and installing with pak ...")
    # Keep existing builds in pak's secondary library. Never expose writable
    # paths through cache links to the installer, even during an upgrade.
    result <- rc_stage_packages(stage, refs, project, config, request$dependencies,
                                request$upgrade, request$pins, request$type, verbose,
                                reuse = reuse)
    if (length(result$failure)) {
      # Preserve the ordinary salvage path, but never mark a failed plan ready.
      rc_collect_stage(stage, result, project, config, request$type, verbose, request$pins)
      stop("pak installation failed.")
    }
    # Checkpoint a successful pak run before validating the directory. Never
    # infer package identities from unrelated files or a partial pak failure.
    entries <- intersect(list.files(stage, all.files = TRUE, no.. = TRUE),
                         result$metadata$package)
    # Store just the plan fields needed for identity, provenance and retries.
    fields <- intersect(c("package", "ref", "version", "type", "platform", "sources"),
                        names(result$metadata))
    result$metadata <- as.data.frame(result$metadata)[, fields, drop = FALSE]
    rc_atomic_save_rds(list(schema = 1L, context = context, request = request,
                            entries = entries, result = result), staged)
    rc_fault("install_staged")
  }
  validating <- .rc_storage_entry_type(staged) != "missing"
  if (validating && .rc_storage_exists(ready)) stop("Conflicting pending installation plans.")
  plan <- if (validating) staged else ready
  if (.rc_storage_entry_type(plan) != "file")
    stop("No completed pak plan. Discard with cache_resume(discard = TRUE) and retry install().")
  state <- readRDS(plan)
  if (!identical(state$schema, 1L) || !identical(state$context, context))
    stop("Pending installation configuration changed. Restore the original settings or discard.")
  request <- state$request
  if (!identical(request$base, rc_project_paths(project, config)$generation))
    stop("The project changed since installation began. Discard the pending installation and retry.")
  if (.rc_storage_entry_type(next_dir) != "directory" ||
      .rc_storage_entry_type(stage) != "directory") stop("Invalid pending library.")
  rc_package_names(state$entries)
  if (length(state$result$failure) || length(setdiff(state$result$packages, state$entries)) ||
      length(setdiff(state$entries, state$result$metadata$package)))
    stop("Invalid pending installation plan.")
  if (validating) {
    rc_pending_validate_stage(stage, root, state$entries)
    if (!file.rename(staged, ready)) stop("Cannot finalize the pending installation plan.")
  }
  pending <- list(root = root, next_dir = next_dir, stage = stage, entries = state$entries)
  rc_fault("install_ready")
  if (verbose) message("Pending library: ", stage, ". If interrupted, run cache_resume().")
  result <- state$result
  if (resuming) rc_index_flush(config)
  existing <- rc_cache_catalog(config, verify = FALSE)
  collected <- rc_collect_stage(stage, result, project, config, request$type, verbose,
                                request$pins, pending = pending, existing = existing)
  if (NROW(result$reused)) collected$records <- rbind(collected$records, result$reused)
  rc_finish_install(project, config, verbose, request, rc_index_view(config), existing$path,
                    collected, pending)
}

# The link itself records completion. Move the original aside before creating
# the link. A stopped worker leaves either a recoverable directory or a link.
rc_pending_link <- function(pending, record, config) {
  name <- record$package
  path <- file.path(pending$stage, name)
  if (config$link_method == "copy") {
    # Physical copies cannot signal completion. Commit from the immutable cache
    # through the usual verified-copy path, never from an unchecked working copy.
    rc_atomic_save_rds(record, file.path(pending$root, paste0(name, ".copy.rds")))
  } else {
    backup <- file.path(pending$root, paste0(name, ".original"))
    if (.rc_storage_exists(backup) || !file.rename(path, backup))
      stop("Cannot set aside ", name, " before linking.")
    rc_fault("install_before_link")
    rc_link_package(record$path, path, config$link_method)
    rc_fault("install_after_link")
    rc_unlink_entry(backup)
  }
  rc_fault("install_cached")
}

rc_pending_scan <- function(pending, existing, config) {
  stage <- pending$stage
  extras <- setdiff(list.files(stage, all.files = TRUE, no.. = TRUE), pending$entries)
  for (name in extras) {
    # A previous commit attempt may already have linked unchanged dependencies.
    path <- file.path(stage, name)
    if (!file.exists(file.path(pending$root, "linking")) ||
        .rc_storage_entry_type(path) != "link")
      stop("Unexpected pending library entry: ", name)
    rc_unlink_entry(path)
  }
  done <- list()
  for (name in pending$entries) {
    path <- file.path(stage, name)
    # A retry after final selection may have unselected staged dependencies.
    parked <- file.path(pending$root, paste0(name, ".unselected"))
    if (.rc_storage_entry_type(parked) == "link") {
      if (.rc_storage_entry_type(path) == "link") rc_unlink_entry(path)
      if (.rc_storage_exists(path) || !file.rename(parked, path))
        stop("Cannot restore pending link: ", name)
    }
    backup <- file.path(pending$root, paste0(name, ".original"))
    kind <- .rc_storage_entry_type(path)
    if (.rc_storage_exists(backup)) {
      if (.rc_storage_entry_type(backup) != "directory") stop("Invalid pending backup.")
      if (kind == "missing") {
        if (!file.rename(backup, path)) stop("Unable to recover ", name)
        kind <- "directory"
      } else if (kind != "link") stop("Ambiguous pending entry: ", name)
    }
    receipt <- file.path(pending$root, paste0(name, ".copy.rds"))
    if (config$link_method == "copy" && .rc_storage_entry_type(receipt) == "file") {
      saved <- readRDS(receipt)
      hit <- which(existing$package == name & existing$hash == saved$hash)
    } else if (kind == "directory") {
      next
    } else if (kind == "link" && config$link_method != "copy") {
      target <- rc_normalize(path, mustWork = TRUE)
      hit <- which(existing$package == name & existing$path == target)
    } else stop("Missing or invalid pending package: ", name)
    if (length(hit) != 1L) stop("Pending entry has no matching cache record: ", name)
    record <- existing[hit, , drop = FALSE]
    rc_assert_record(record, verify = FALSE)
    done[[name]] <- record
    if (.rc_storage_exists(backup)) rc_unlink_entry(backup)
  }
  done
}

# Reuse the actual pending library in the atomic generation rename. Only
# uncommitted metadata and links excluded by final selection may be replaced.
rc_pending_prepare <- function(pending, records) {
  marker <- file.path(pending$root, "linking")
  if (!file.exists(marker) && !file.create(marker)) stop("Cannot mark pending commit.")
  for (name in c("manifest.rds", "catalog.tsv", "dependencies.tsv", "COMPLETE"))
    rc_unlink_entry(file.path(pending$next_dir, name))
  for (name in list.files(pending$stage, all.files = TRUE, no.. = TRUE)) {
    path <- file.path(pending$stage, name)
    if (.rc_storage_entry_type(path) != "link") stop("Uncached pending package: ", name)
    index <- match(name, records$package)
    if (is.na(index) || !.rc_storage_same_path(rc_normalize(path, TRUE), records$path[index])) {
      parked <- file.path(pending$root, paste0(name, ".unselected"))
      if (.rc_storage_exists(parked) || !file.rename(path, parked))
        stop("Cannot set aside unselected link: ", name)
    }
  }
}
