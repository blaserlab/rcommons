# Only a completed, planned installation is eligible for recovery. Check
# loadability in a separate worker on the error path, away from the caller.
rc_probe_staged <- function(stage, packages, context) {
  .libPaths(c(stage, context, .libPaths()), include.site = FALSE)
  vapply(packages, function(name) tryCatch({
    ns <- loadNamespace(name, lib.loc = stage)
    identical(rc_normalize(getNamespaceInfo(ns, "path")),
              rc_normalize(file.path(stage, name)))
  }, error = function(e) FALSE), logical(1))
}

rc_installed_identity <- function(path, name) {
  desc <- rc_read_description(path)
  index <- file.path(path, "Meta", "package.rds")
  if (!file.exists(index)) stop("missing installed metadata", call. = FALSE)
  meta <- readRDS(index)
  version <- desc[["Version"]]
  if (!identical(desc[["Package"]], name) ||
      !identical(meta$DESCRIPTION[["Package"]], name) ||
      !identical(meta$DESCRIPTION[["Version"]], version) ||
      is.null(meta$Built$R) || !file.exists(file.path(path, "NAMESPACE")))
    stop("incomplete or inconsistent installed metadata", call. = FALSE)
  desc
}

rc_stage_identity <- function(stage, name, metadata, expected_versions) {
  path <- file.path(stage, name)
  if (.rc_storage_entry_type(path) != "directory" ||
      dir.exists(file.path(stage, paste0("00LOCK-", name))))
    stop("incomplete staging directory", call. = FALSE)
  desc <- rc_installed_identity(path, name)
  version <- desc[["Version"]]
  row <- match(name, metadata$package)
  if (is.na(row)) stop("not in pak plan", call. = FALSE)
  planned <- metadata$version[row]
  if (length(planned) && !is.na(planned) && nzchar(planned) && planned != version)
    stop("installed version disagrees with pak plan", call. = FALSE)
  wanted <- expected_versions[name]
  if (length(wanted) && !is.na(wanted) && unname(wanted) != version)
    stop("Requested ", name, " ", wanted, " but pak installed ", version, ".", call. = FALSE)
  desc
}

rc_collect_stage <- function(stage, result, project, config, type, verbose,
                             expected_versions = NULL, fetch = rc_fetch_packages,
                             pending = NULL, existing = NULL) {
  plan <- result$metadata
  entries <- list.dirs(stage, recursive = FALSE, full.names = FALSE)
  entries <- entries[grepl("^[A-Za-z][A-Za-z0-9.]*$", entries)]
  errors <- result$failure
  missing <- setdiff(result$packages, if (is.null(pending)) entries else pending$entries)
  if (length(missing)) errors <- c(errors, paste("Missing from staging:", paste(missing, collapse = ", ")))
  if (verbose) message("Checking staged packages against the cache ...")
  if (is.null(existing)) existing <- rc_cache_catalog(config, verify = FALSE)
  records <- list()
  if (!is.null(pending)) {
    records <- rc_pending_scan(pending, existing, config)
    for (name in names(records)) {
      planned <- plan$version[match(name, plan$package)]
      if (length(planned) && !is.na(planned) && nzchar(planned) &&
          records[[name]]$version != planned)
        stop("Pending link disagrees with the pak plan: ", name)
    }
    entries <- setdiff(pending$entries, names(records))
    if (verbose) message(length(records), " already cached, ", length(entries), " remaining.")
  }
  retries <- list()
  eligible <- list()
  for (name in entries) {
    checked <- tryCatch(rc_stage_identity(stage, name, plan, expected_versions), error = identity)
    if (inherits(checked, "error")) {
      errors <- c(errors, paste0(name, ": ", conditionMessage(checked)))
    } else eligible[[name]] <- checked
  }
  if (length(result$failure) && length(eligible)) {
    # A pak exception is never converted into a successful project install.
    context <- rc_project_paths(project, config)$library
    ok <- tryCatch(rc_subprocess("rc_probe_staged",
      list(stage = stage, packages = names(eligible), context = context), config),
      error = function(e) rep(FALSE, length(eligible)))
    eligible <- eligible[ok]
  }
  progress <- rc_progress("Caching", names(eligible), verbose)
  for (i in seq_along(eligible)) {
    name <- names(eligible)[i]
    progress(i)
    desc <- eligible[[name]]
    row <- match(name, plan$package)
    built <- tryCatch(.rc_storage_check_built(desc, file.path(stage, name)), error = identity)
    if (inherits(built, "error")) {
      platform <- plan$platform[row]
      kind <- plan$type[row]
      if (!length(result$failure) && type == "auto" &&
          length(platform) && !is.na(platform) && nzchar(platform) && platform != "source" &&
          length(kind) && kind %in% c("standard", "cran", "bioc") &&
          grepl("lacks platform identity|^Incompatible (R|platform|operating-system) build",
                conditionMessage(built))) {
        retries[[name]] <- list(ref = paste0(kind, "::", name, "@", desc[["Version"]]),
                                version = desc[["Version"]], reason = conditionMessage(built))
      } else errors <- c(errors, paste0(name, ": ", conditionMessage(built)))
      next
    }
    entry <- tryCatch({
      source <- rc_source_refs(stage, name, plan)
      rc_import_one(stage, name, config, source, existing)
    }, error = identity)
    if (inherits(entry, "error")) errors <- c(errors, paste0(name, ": ", conditionMessage(entry)))
    else {
      if (!is.null(pending)) rc_pending_link(pending, entry, config)
      records[[name]] <- entry
    }
  }
  progress()
  rc_index_flush(config)
  # One exact-version source attempt per incompatible repository binary.
  # A separate staging library prevents reuse of the rejected entry.
  for (name in names(retries)) {
    retry <- retries[[name]]
    if (verbose) message(retry$reason, " Retrying ", name, " ", retry$version, " from source.")
    entry <- tryCatch({
      out <- fetch(retry$ref, project, config, dependencies = FALSE, upgrade = FALSE,
                   expected_versions = stats::setNames(retry$version, name),
                   type = "source", verbose = verbose, build_library = stage)
      item <- out$records[out$records$package == name, , drop = FALSE]
      if (nrow(item) != 1L || item$version != retry$version)
        stop("source retry did not return the exact package version")
      item
    }, error = identity)
    if (inherits(entry, "error")) errors <- c(errors, paste0(retry$reason, " Source retry: ", conditionMessage(entry)))
    else {
      if (!is.null(pending)) rc_pending_link(pending, entry, config)
      records[[name]] <- entry
    }
  }
  if (length(errors)) {
    retained <- if (length(records)) paste(names(records), collapse = ", ") else "none"
    stop(paste(c(unique(errors), paste0("Validated packages retained in cache: ", retained),
                 "Project library unchanged."), collapse = "\n"), call. = FALSE)
  }
  imported <- if (length(records)) do.call(rbind, unname(records)) else rc_empty_records()
  rownames(imported) <- NULL
  list(records = imported, packages = result$packages)
}

# Compare pak's resolved GitHub metadata with the installed DESCRIPTION.
# Branch names can move and unrelated commits often share a package version.
rc_pak_github_identity <- function(desc) {
  if (!is.character(desc) || anyDuplicated(names(desc))) return(NULL)
  fields <- c("RemoteType", "RemoteHost", "RemoteUsername", "RemoteRepo", "RemoteSha")
  id <- tolower(desc[fields])
  if (anyNA(id) || any(!nzchar(id)) || id[1L] != "github" ||
      !grepl("^[0-9a-f]{40}$", id[5L])) return(NULL)
  # GitHub owner and repository names are case-insensitive, paths are not.
  c(unname(id), .rc_storage_description_field(desc, "RemoteSubdir"))
}

rc_pak_github_match <- function(metadata, row, path) {
  if (is.null(metadata$metadata)) return(FALSE)
  target <- rc_pak_github_identity(metadata$metadata[[row]])
  if (is.null(target)) return(FALSE)
  desc <- tryCatch(rc_read_description(path), error = function(e) NULL)
  !is.null(desc) && identical(desc[["Package"]], metadata$package[[row]]) &&
    identical(desc[["Version"]], metadata$version[[row]]) &&
    identical(rc_pak_github_identity(desc), target)
}

# Limit pak's secondary library to exact dependencies of this plan.
# Only the first library is writable by pak. Never pass a project generation
# or a shared cache directory as its installation destination.
rc_pak_reuse <- function(metadata, records) {
  if (is.null(records) || !nrow(records)) return(rc_empty_records())
  roots <- attr(metadata, "rcommons.requested_packages")
  # Use the resolved package names, not the GitHub repository basename.
  # The latter may differ for aliases, subdirectories and renamed packages.
  if (!length(roots)) return(rc_empty_records())
  # The plan determines which dependencies require a particular source.
  # rc_index_view already restricts records to the configured runtime. Their
  # source strings describe provenance, including imports and repository URLs.
  repository <- metadata$type %in% c("standard", "cran", "bioc")
  github <- metadata$type %in% "github"
  # Ambiguous source requirements must go back through pak.
  excluded <- c(roots, "rcommons", metadata$package[duplicated(metadata$package)])
  ids <- which((repository | github) & !metadata$package %in% excluded &
               !is.na(metadata$version) & nzchar(metadata$version))
  if (!length(ids)) return(rc_empty_records())
  key <- function(x) paste(x$package, x$version, sep = "@")
  found <- records[key(records) %in% key(metadata)[ids], , drop = FALSE]
  # Records are already ordered with the current project's hashes first.
  # A missing preferred build must not hide a second usable match.
  found <- found[dir.exists(found$path), , drop = FALSE]
  rows <- match(found$package, metadata$package)
  remote <- which(github[rows])
  if (length(remote)) {
    keep <- rep(TRUE, nrow(found))
    keep[remote] <- vapply(remote, function(i)
      rc_pak_github_match(metadata, rows[i], found$path[i]), logical(1))
    found <- found[keep, , drop = FALSE]
  }
  found[!duplicated(found$package), , drop = FALSE]
}

# rc_pak_plan freezes repository versions as direct references. A direct
# source request can disqualify an installed package with incomplete origin
# metadata. Keep exact versions for cache matches as ordinary dependencies.
rc_pak_reuse_refs <- function(metadata, candidates, directory) {
  refs <- attr(metadata, "rcommons.pak_refs")
  rows <- match(candidates$package, metadata$package)
  # Leave GitHub Remotes intact so pak can check the installed commit again.
  # Only repository matches need to move into the version constraints.
  repository <- metadata$type[rows] %in% c("standard", "cran", "bioc")
  if (!any(repository)) return(refs)
  candidates <- candidates[repository, , drop = FALSE]
  rows <- rows[repository]
  pins <- paste0(metadata$type[rows], "::", candidates$package, "@", candidates$version)
  exact <- sprintf("%s (== %s)", candidates$package, candidates$version)
  proxy <- rc_pak_proxy(directory, Imports = paste(exact, collapse = ", "))
  c(setdiff(refs, pins), proxy)
}
