catalog <- function(project = getwd(), config = NULL,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  paths <- rc_project_paths(project, config)
  rc_fault("catalog_selected_generation")
  manifest <- rc_manifest(project, config, paths)
  if (is.null(manifest)) stop("No user/project catalog exists. Call init() first.", call. = FALSE)
  if (verbose) message("Reading generation ",paths$generation," from ",paths$library)
  result <- manifest$records
  result$link_mode <- manifest$links$mode[match(result$package, manifest$links$package)]
  result$generation <- rep(manifest$generation, nrow(result))
  attr(result, "project_catalog") <- paths$project_catalog
  attr(result, "project_manifest") <- paths$project_manifest
  attr(result, "library") <- paths$library
  rc_display(result)
}

status <- function(project = getwd(), config = NULL,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  result <- catalog(project, config, verbose=verbose)
  result$library_path <- file.path(attr(result, "library"), result$package)
  result$present <- file.exists(file.path(result$library_path, "DESCRIPTION"))
  result$loaded <- result$package %in% loadedNamespaces()
  result$loaded_path <- vapply(result$package, function(name) {
    if (name %in% loadedNamespaces()) getNamespaceInfo(asNamespace(name), "path") else ""
  }, character(1))
  result$active_generation <- vapply(result$library_path, function(path)
    dirname(path) %in% .libPaths(), logical(1))
  result
}

snapshot <- function(project = getwd(), file = NULL, config = NULL,
  verbose = TRUE, verify = FALSE) {
  rc_scalar_flag(verify, "verify")
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  paths <- rc_project_paths(project, config)
  manifest <- rc_manifest(project, config, paths)
  if (is.null(manifest)) stop("No initialized user/project library.", call. = FALSE)
  active <- getOption("rcommons.active")
  if (!is.null(active) && identical(active$project, project) &&
      !identical(active$generation, paths$generation))
    stop("This session uses an older project generation. Restart R in the project before snapshotting it.", call. = FALSE)
  extra <- rc_untracked(paths$library, manifest$records)
  if (length(extra)) stop("Untracked entries in the project library: ", paste(extra, collapse = ", "),
                           ". Import or remove them explicitly before snapshotting.", call. = FALSE)
  conflicts <- rc_loaded_conflicts(manifest$records)
  if (length(conflicts))
    stop("Loaded and on-disk package builds disagree: ", paste(conflicts, collapse = ", "), call. = FALSE)
  invisible(rc_manage("rc_snapshot", paths = paths, manifest = manifest, file = file,
                      config = config, verbose = verbose, verify = verify))
}

rc_snapshot <- function(paths, manifest, file, config, verbose, verify) {
  rc_management()
  progress <- rc_progress("Checking project",manifest$records$package,verbose)
  for (i in seq_len(nrow(manifest$records))) {
    progress(i)
    record <- manifest$records[i, , drop = FALSE]
    actual <- file.path(paths$library, record$package)
    if (!rc_project_entry(actual, record, manifest, verify))
      stop("Installed state differs from the catalog for ", record$package,
           ". Inspect doctor() before recording it.", call. = FALSE)
  }
  progress()
  manifest$snapshot_at <- rc_now()
  if (!is.null(file)) {
    rc_one_string(file, "file")
    if (file.exists(file)) stop("Snapshot destination already exists; choose a new versioned filename.", call. = FALSE)
    dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
    rc_with_lock(paste0(file, ".lock"), rc_atomic_save_rds(manifest, file),
                   timeout = config$lock_timeout)
  }
  if (verbose) message(if (is.null(file)) "Recorded snapshot in memory." else paste("Wrote snapshot to",file))
  invisible(manifest)
}

rc_read_snapshot <- function(file) {
  snapshot <- if (is.list(file)) file else readRDS(rc_one_string(file, "file"))
  if (!is.list(snapshot) || !identical(snapshot$schema, 1L) ||
      !is.data.frame(snapshot$records) ||
      !all(c("package", "version", "hash", "runtime", "source") %in% names(snapshot$records)))
    stop("Not a supported rcommons snapshot (schema 1).", call. = FALSE)
  rc_package_names(snapshot$records$package)
  if (anyDuplicated(snapshot$records$package) || anyNA(snapshot$records$hash) ||
      any(!grepl("^[0-9a-f]{64}$", snapshot$records$hash)))
    stop("Snapshot contains duplicate packages or invalid content hashes.", call. = FALSE)
  snapshot
}

restore <- function(file, project = getwd(), clean = TRUE, config = NULL,
                    ref = NULL, runtime = NULL, upgrade = FALSE, rebuild = FALSE,
                    verbose = TRUE) {
  config <- rc_config(config); project <- rc_project(project)
  rc_scalar_flag(clean, "clean")
  rc_scalar_flag(upgrade, "upgrade")
  rc_scalar_flag(rebuild, "rebuild")
  rc_scalar_flag(verbose, "verbose")
  if (!rc_worker()) return(rc_mutation("restore", list(file = file, project = project,
    config = config, clean = clean, ref = ref, runtime = runtime, upgrade = upgrade,
    rebuild = rebuild, verbose = verbose), project, config))
  if (verbose) message("Restoring ", if (is.character(file)) file else "in-memory snapshot", if (clean) " as a replacement selection." else " merged with current packages.")
  special <- is.character(file) && length(file)==1L && file %in% c("new", "minimal")
  if (upgrade && !identical(file,"new")) stop("upgrade requires restore('new').")
  if (special) {
    if (!is.null(ref) || !is.null(runtime) || rebuild) stop("Use these options with a named catalog.")
    return(rc_restore_set(file, project, config, clean, upgrade, verbose))
  }
  named <- is.character(file) && length(file)==1L &&
    (!is.null(ref) || !is.null(runtime) || !file.exists(file) || dir.exists(file))
  if (named) snapshot <- rc_named_snapshot(file,project,config,ref,runtime)
  else {
    if (!is.null(ref) || !is.null(runtime)) stop("Select a user for historical restore.")
    snapshot <- rc_read_snapshot(file)
  }
  if (rebuild) return(get("rebuild", asNamespace("rcommons"))(snapshot,project,config,clean,verbose))
  if (!identical(snapshot$runtime, config$runtime) ||
      any(snapshot$records$runtime != config$runtime))
    stop("Exact restore requires the same R/platform/runtime namespace. Use rebuild() explicitly for source/version reconstruction on another runtime.", call. = FALSE)
  paths <- rc_project_paths(project, config)
  view <- rc_index_view(config, verbose)
  selected <- rc_exact_records(rc_project_records(snapshot$records), view)
  combined <- rc_merge_records(rc_current_records(project, config), selected, clean = isTRUE(clean))
  combined <- rc_exact_records(combined, view)
  rc_commit(combined, project, config, reason = "exact-restore", expected = paths$generation,
            requirements = rc_index_deps(combined, view))
  rc_reactivate_if_current(project, config)
  invisible(combined)
}

doctor <- function(project = getwd(), config = NULL,
  verbose = TRUE, verify = FALSE) {
  rc_scalar_flag(verify, "verify")
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config)
  # Pin one selection for both the session checks and the worker's disk audit.
  root <- rc_project_root(project)
  paths <- if (length(root)) rc_project_paths(root, config)
  manifest <- if (length(root)) rc_manifest(root, config, paths)
  active <- getOption("rcommons.active")
  stale <- !is.null(active) && identical(active$project, root) &&
    !identical(active$generation, paths$generation)
  conflicts <- if (!is.null(manifest)) rc_loaded_conflicts(manifest$records)
  rc_manage("rc_doctor", config = config, verbose = verbose, verify = verify,
            root = root, paths = paths, manifest = manifest,
            stale = stale, conflicts = conflicts)
}

rc_doctor <- function(config, verbose, verify, root, paths, manifest, stale, conflicts) {
  checks <- data.frame(check = character(), package = character(), ok = logical(),
                       message = character(), stringsAsFactors = FALSE)
  add <- function(check, package = "", ok = TRUE, message = "") {
    checks <<- rbind(checks, data.frame(check = check, package = package, ok = ok,
                                       message = message, stringsAsFactors = FALSE))
  }
  cache <- rc_audit(config, verbose, full = verify)
  if (nrow(cache)) for (i in seq_len(nrow(cache)))
    add("cache-artifact", cache$package[i], cache$ok[i], cache$message[i])
  if (!length(root)) {
    add("project", ok = FALSE, message = "No project marker found.")
    return(checks)
  }
  if (is.null(manifest)) {
    add("project", ok = FALSE, message = "No library exists for this user/runtime.")
    return(checks)
  }
  exported <- rc_project_catalog_check(paths)
  add("project-catalog", ok = exported$ok, message = exported$message)
  extra <- rc_untracked(paths$library, manifest$records)
  if (length(extra)) add("untracked-library-entries", ok = FALSE,
                         message = paste(extra, collapse = ", "))
  if (stale)
    add("active-generation", ok = FALSE, message = "This session still uses an older committed library generation.")
  progress <- rc_progress("Checking project",manifest$records$package,verbose)
  for (i in seq_len(nrow(manifest$records))) {
    progress(i)
    row <- manifest$records[i, , drop = FALSE]
    path <- file.path(paths$library, row$package)
    ok <- tryCatch(rc_project_entry(path, row, manifest, verify), error = function(e) FALSE)
    add("project-content", row$package, ok, if (ok) if (verify) "Content matches catalog." else "Metadata matches catalog." else "Missing, broken, or changed installed contents.")
  }
  progress()
  deps <- tryCatch({rc_validate_set(manifest$records); ""}, error = conditionMessage)
  add("dependencies", ok = !nzchar(deps), message = if (nzchar(deps)) deps else "Requirements satisfied.")
  add("loaded-namespaces", ok = !length(conflicts), message = paste(conflicts, collapse = "; "))
  if (file.exists(file.path(root, ".Rprofile")))
    add("startup-profile", ok = FALSE, message = "A project .Rprofile exists; R may read it instead of the user's profile. rcommons never creates this file.")
  if (verbose) message(sum(!checks$ok)," of ",nrow(checks)," checks need attention.")
  checks
}

rc_untracked <- function(library, records) {
  entries <- list.files(library, all.files = TRUE, no.. = TRUE)
  setdiff(entries, records$package)
}

migrate_library <- function(source_library, project = getwd(), config = NULL,
                            packages = NULL,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config)
  if (!rc_worker()) return(rc_mutation("migrate_library", list(source_library = source_library,
    project = project, config = config, packages = packages, verbose = verbose), project, config))
  rc_one_string(source_library, "source_library")
  if (verbose) message("Importing installed packages from ",source_library)
  imported <- cache_import(source_library, packages = packages, config = config, verbose=verbose)
  if (is.null(rc_manifest(rc_normalize(project, mustWork = FALSE), config)))
    init(project, packages = character(), config = config, activate = FALSE)
  project <- rc_project(project)
  paths <- rc_project_paths(project, config)
  rc_commit(imported, project, config, reason = "import-existing-library", expected = paths$generation)
  invisible(catalog(project, config))
}

rc_project_entry <- function(path, record, manifest, verify) {
  if (!dir.exists(path)) return(FALSE)
  rc_assert_record(record, verify = FALSE)
  mode <- manifest$links$mode[match(record$package, manifest$links$package)]
  if (!identical(mode, "copy") &&
      !.rc_storage_same_path(rc_normalize(path), rc_normalize(record$path))) return(FALSE)
  desc <- rc_read_description(path)
  identical(desc[["Package"]], record$package) &&
    identical(desc[["Version"]], record$version) &&
    (!verify || identical(rc_hash_package(path), record$hash))
}
