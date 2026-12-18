# Project copies are a portable record of the user's committed selection. The
# private generation remains authoritative when a shared project is read-only.
.rc_catalog_sources <- function(paths) {
  c(catalog = paths$catalog, manifest = paths$manifest,
    dependencies = paths$dependencies)
}

.rc_catalog_destinations <- function(paths) {
  c(catalog = paths$project_catalog, manifest = paths$project_manifest,
    dependencies = paths$project_dependencies)
}

.rc_catalog_result <- function(paths) {
  list(directory = paths$project_export, catalog = paths$project_catalog,
       manifest = paths$project_manifest,
       dependencies = paths$project_dependencies)
}

.rc_catalog_signature <- function(files) {
  kinds <- vapply(files, .rc_storage_entry_type, character(1))
  if (any(kinds != "file"))
    stop("Catalog metadata must consist of ordinary readable files: ",
         paste(files[kinds != "file"], collapse = ", "), call. = FALSE)
  value <- suppressWarnings(unname(tools::md5sum(files)))
  if (length(value) != length(files) || anyNA(value))
    stop("Cannot read every catalog metadata file.", call. = FALSE)
  value
}

.rc_catalog_directory <- function(path, create = FALSE, mode = "0777") {
  kind <- .rc_storage_entry_type(path)
  if (identical(kind, "missing") && isTRUE(create)) {
    dir.create(path, recursive = FALSE, showWarnings = FALSE, mode = mode)
    # Another host may create a shared parent at the same time. Inspect the
    # resulting entry instead of treating that harmless race as an error.
    kind <- .rc_storage_entry_type(path)
  }
  if (!identical(kind, "directory"))
    stop("Project catalog paths must be real directories, without symbolic links or junctions: ",
         path, call. = FALSE)
  invisible(path)
}

.rc_catalog_existing_entries <- function(directory, allowed) {
  entries <- as.character(fs::dir_ls(directory, all = TRUE, recurse = FALSE,
                                     fail = TRUE))
  extra <- entries[!basename(entries) %in% allowed]
  if (length(extra))
    stop("Unexpected entries in the project catalog; refusing to replace or delete them: ",
         paste(extra, collapse = ", "), call. = FALSE)
  kinds <- vapply(entries, .rc_storage_entry_type, character(1))
  if (any(kinds != "file"))
    stop("Project catalog metadata entries must be ordinary files, without symbolic links, junctions, or subdirectories: ",
         paste(entries[kinds != "file"], collapse = ", "), call. = FALSE)
  invisible(directory)
}

rc_project_catalog_check <- function(paths) {
  tryCatch({
    tmp <- tempfile("portable-")
    on.exit(unlink(tmp,recursive=TRUE),add=TRUE)
    paths <- rc_export_paths(paths,tmp)
    # Check the shared parents as well as the final directory, so a link cannot
    # redirect a user's export into another user's catalog.
    for (path in c(dirname(dirname(paths$project_export)),
                    dirname(paths$project_export), paths$project_export))
      .rc_catalog_directory(path)
    .rc_catalog_existing_entries(paths$project_export,
                                  basename(.rc_catalog_sources(paths)))
    source <- .rc_catalog_signature(.rc_catalog_sources(paths))
    exported <- .rc_catalog_signature(.rc_catalog_destinations(paths))
    if (!identical(source, exported))
      return(list(ok = FALSE,
        message = paste0("Project catalog differs from the current committed generation. Run sync_catalog() to refresh ",
                         paths$project_export, ".")))
    list(ok = TRUE,
      message = "Project catalog, exact manifest, and dependencies match the current committed generation.")
  }, error = function(e) list(ok = FALSE,
    message = paste0("Project catalog is unavailable or incomplete: ", conditionMessage(e),
                     " Private committed metadata: ", paths$manifest, ".")))
}

.rc_replace_catalog_bundle <- function(paths) {
  destination <- paths$project_export
  parent <- dirname(destination)
  .rc_catalog_directory(dirname(parent), create = TRUE)
  .rc_catalog_directory(parent, create = TRUE, mode = "0755")
  kind <- .rc_storage_entry_type(destination)
  if (!kind %in% c("missing", "directory"))
    stop("Refusing to replace a project catalog that is not a real directory: ",
         destination, call. = FALSE)

  source <- .rc_catalog_sources(paths)
  if (identical(kind, "directory"))
    .rc_catalog_existing_entries(destination, basename(source))
  checksum <- .rc_catalog_signature(source)
  stage <- tempfile(".rcommons-catalog-stage-", tmpdir = parent)
  backup <- tempfile(".rcommons-catalog-backup-", tmpdir = parent)
  if (!dir.create(stage, showWarnings = FALSE, mode = "0755"))
    stop("Cannot stage the project catalog in ", parent, call. = FALSE)
  # This helper completes cleanup/recovery before returning to the caller's
  # project lock. Never defer export rollback to rc_commit's on.exit handler:
  # that would run after its lock is released and could replace a newer export.
  on.exit(if (.rc_storage_exists(stage)) rc_unlink_entry(stage), add = TRUE)
  staged <- file.path(stage, basename(source))
  if (!all(suppressWarnings(file.copy(source, staged, overwrite = FALSE,
                                      copy.mode = FALSE, copy.date = FALSE))))
    stop("Cannot copy the committed metadata into the staged project catalog.", call. = FALSE)
  if (!all(Sys.chmod(staged, mode = "0644", use_umask = TRUE)))
    stop("Cannot set permissions on the new project catalog metadata.", call. = FALSE)
  if (!identical(checksum, .rc_catalog_signature(staged)))
    stop("Staged project catalog does not match the committed metadata.", call. = FALSE)

  backed_up <- FALSE
  installed <- FALSE
  failure <- tryCatch({
    rc_fault("catalog_before_replace")
    if (identical(kind, "directory")) {
      if (!suppressWarnings(file.rename(destination, backup)))
        stop("Cannot preserve the previous project catalog before replacement.", call. = FALSE)
      backed_up <- TRUE
    }
    rc_fault("catalog_after_backup")
    if (!suppressWarnings(file.rename(stage, destination)))
      stop("Cannot publish the staged project catalog.", call. = FALSE)
    installed <- TRUE
    rc_fault("catalog_after_replace")
    NULL
  }, error = identity, interrupt = identity)

  if (inherits(failure, "condition")) {
    recovery <- tryCatch(suspendInterrupts({
      current_kind <- .rc_storage_entry_type(destination)
      if (installed && !identical(current_kind, "missing")) {
        current_files <- file.path(destination, basename(source))
        .rc_catalog_existing_entries(destination, basename(source))
        if (!identical(current_kind, "directory") ||
            !identical(checksum, .rc_catalog_signature(current_files)))
          stop("The destination changed unexpectedly; refusing to overwrite it during recovery.", call. = FALSE)
        rc_unlink_entry(destination)
        current_kind <- "missing"
      }
      if (backed_up) {
        if (!identical(current_kind, "missing"))
          stop("The destination appeared during recovery; the previous catalog remains at ",
               backup, call. = FALSE)
        if (!suppressWarnings(file.rename(backup, destination)))
          stop("Cannot restore the previous catalog, preserved at ", backup, call. = FALSE)
      }
      NULL
    }), error = identity)
    if (inherits(recovery, "error"))
      stop(conditionMessage(failure), " Recovery also failed: ",
           conditionMessage(recovery), call. = FALSE)
    stop(failure)
  }

  if (backed_up) {
    .rc_catalog_existing_entries(backup, basename(source))
    rc_unlink_entry(backup)
  }
  invisible(.rc_catalog_result(paths))
}

rc_export_catalog <- function(paths, config, warn = TRUE) {
  rc_scalar_flag(warn, "warn")
  tryCatch({
    tmp <- tempfile("portable-")
    on.exit(unlink(tmp,recursive=TRUE),add=TRUE)
    paths <- rc_export_paths(paths,tmp)
    if (isTRUE(rc_project_catalog_check(paths)$ok))
      return(invisible(.rc_catalog_result(paths)))
    parent <- dirname(paths$project_export)
    .rc_catalog_directory(dirname(parent), create = TRUE)
    .rc_catalog_directory(parent, create = TRUE, mode = "0755")
    # Private locks can differ when the same person uses two machines or two
    # library_root settings. This stable project-side lock serializes their
    # shared export. Always acquire it after the private project lock.
    lock <- file.path(parent, paste0(".", basename(paths$project_export), ".catalog.lock"))
    rc_with_lock(lock, {
      if (isTRUE(rc_project_catalog_check(paths)$ok))
        invisible(.rc_catalog_result(paths))
      else .rc_replace_catalog_bundle(paths)
    }, timeout = config$lock_timeout)
  }, error = function(e) {
    message <- paste0("Project catalog could not be refreshed at ", paths$project_export,
      ". The private committed library remains usable, but the project copy may be missing or stale. ",
      "Current exact manifest: ", paths$manifest, ". ", conditionMessage(e),
      " Resolve the reported problem and run sync_catalog().")
    if (!isTRUE(warn)) stop(message, call. = FALSE)
    warning(structure(list(message = message, call = NULL,
      project_export = paths$project_export, private_manifest = paths$manifest),
      class = c("rcommons_catalog_warning", "warning", "condition")))
    invisible(FALSE)
  })
}

sync_catalog <- function(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive())) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config)
  project <- rc_project(project)
  if (!rc_worker()) return(rc_mutation("sync_catalog",
    list(project = project, config = config, verbose = verbose), project, config))
  paths <- rc_project_paths(project, config)
  if (is.null(rc_manifest(project, config)))
    stop("No initialized user/project library. Call init() first.", call. = FALSE)
  rc_with_lock(paths$lock, {
    # A writer may have committed while this request waited for the lock.
    current <- rc_project_paths(project, config)
    result <- rc_export_catalog(current, config, warn = FALSE)
    if (verbose) message("Catalog synchronized at ",current$project_catalog)
    invisible(result)
  }, timeout = config$lock_timeout)
}
