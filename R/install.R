rc_reference <- function(ref) {
  rc_one_string(ref, "package reference")
  if (grepl("^[A-Za-z][A-Za-z0-9.]*$", ref))
    return(list(name = ref, version = NULL, explicit = FALSE, ref = ref))
  exact <- regmatches(ref, regexec("^([A-Za-z][A-Za-z0-9.]*)@([0-9]+(?:[.-][0-9]+)*)$", ref, perl = TRUE))[[1L]]
  if (length(exact)) return(list(name = exact[2L], version = exact[3L], explicit = FALSE, ref = ref))
  if (file.exists(ref)) ref <- paste0("local::", rc_normalize(ref, mustWork = TRUE))
  list(name = NULL, version = NULL, explicit = TRUE, ref = ref)
}

# A deps:: request gives pak dependency constraints without making the
# constrained packages direct source requests.
rc_pak_proxy <- function(directory, ...) {
  if (!dir.create(directory)) stop("Cannot create temporary pak request.")
  description <- list(
    Package = paste0("rcommonsRequest", gsub("[^A-Za-z0-9]", "", basename(directory))),
    Version = "1.0.0", Title = "Temporary R Commons Installation Request",
    Description = "Required packages for one isolated installation plan.",
    License = "MIT", ...)
  write.dcf(as.data.frame(description, stringsAsFactors = FALSE, check.names = FALSE),
            file.path(directory, "DESCRIPTION"))
  paste0("deps::", normalizePath(directory, winslash = "/"))
}

rc_pak_request <- function(refs, dependencies = TRUE, upgrade = FALSE,
                             type = "auto") {
  root_pattern <- "^(?:(?:cran|bioc|standard)::)?([A-Za-z][A-Za-z0-9.]*)(?:@[^?]+)?(?:[?].*)?$"
  repository_roots <- grepl(root_pattern, refs, perl = TRUE)
  root_names <- sub(root_pattern, "\\1", refs[repository_roots], perl = TRUE)
  base_packages <- rownames(utils::installed.packages(lib.loc = .Library, priority = "base"))
  reinstall_names <- setdiff(unique(root_names), base_packages)
  reinstalls <- if (length(reinstall_names)) paste0(reinstall_names, "=?reinstall") else character()
  # Recommended packages in .Library otherwise satisfy a dependency request
  # without being installed in stage. Every requested repository root needs
  # its own staged artifact; leave ordinary dependencies and base R alone.
  request <- list(refs = unique(c(refs, reinstalls)), dependencies = if (dependencies) NA else FALSE,
                    packages = character(), directory = NULL, proxy = NULL)
  if (type != "auto" || upgrade) return(request)
  # pak's lazy policy prefers binaries for dependencies, but an unversioned
  # direct request always chooses the newest release, including newer source.
  # Express unversioned repository roots as required dependencies of a tiny
  # temporary request. This uses public deps:: and Config/Needs APIs, letting
  # pak solve binary preference and necessary source fallback together.
  pattern <- "^((?:(?:cran|bioc|standard)::)?([A-Za-z][A-Za-z0-9.]*))([?].*)?$"
  repository <- grepl(pattern, refs, perl = TRUE)
  if (!any(repository)) return(request)
  packages <- sub(pattern, "\\2", refs[repository], perl = TRUE)
  # Config/Needs fields do not retain a reference's query parameters in all
  # supported pak versions. Pass them through the documented downstream
  # parameter form instead (e.g. cli=?source), preserving their meaning.
  queries <- regexpr("?", refs[repository], fixed = TRUE)
  parameters <- ifelse(queries > 0L,
    paste0(packages, "=", substring(refs[repository], pmax(queries, 1L))), "")
  roots <- sub("[?].*$", "", refs[repository])
  directory <- tempfile("rcommons-request-")
  request$directory <- directory
  request$proxy <- rc_pak_proxy(directory, `Config/Needs/rcommons` = paste(roots, collapse = ", "))
  request$refs <- unique(c(refs[!repository], reinstalls, parameters[nzchar(parameters)], request$proxy))
  request$packages <- packages
  hard <- if (dependencies) "hard" else character()
  request$dependencies <- list(direct = c("Config/Needs/rcommons", hard), indirect = hard)
  request
}

rc_pak_plan <- function(refs, dependencies = TRUE, upgrade = FALSE,
                          type = c("auto", "source"), request = NULL) {
  type <- match.arg(type)
  if (is.null(request)) {
    request <- rc_pak_request(refs, dependencies, upgrade, type)
    if (!is.null(request$directory))
      on.exit(unlink(request$directory, recursive = TRUE), add = TRUE)
  }
  platforms <- getOption("pkg.platforms")
  if (is.null(platforms)) {
    configured <- Sys.getenv("PKG_PLATFORMS", "")
    platforms <- if (nzchar(configured)) trimws(strsplit(configured, ";", fixed = TRUE)[[1L]]) else
      unique(c(pak::system_r_platform(), "source"))
  }
  if (type == "source") platforms <- "source"
  previous <- options(pkg.platforms = platforms)
  on.exit(options(previous), add = TRUE)
  attempts <- 0L
  solve <- function(references, dependency_types, target_platforms) {
    attempts <<- attempts + 1L
    if (attempts > 1024L)
      stop("Binary preference planning exceeded 1024 feasibility checks. No packages were installed. Narrow the request or explicitly choose upgrade = TRUE or type = 'source'.", call. = FALSE)
    options(pkg.platforms = target_platforms)
    pak::pkg_deps(references, upgrade = upgrade, dependencies = dependency_types)
  }
  possible <- function(references, dependency_types, target_platforms) {
    tryCatch(solve(references, dependency_types, target_platforms),
      error = function(e) if (rc_pak_unavailable(e)) e else stop(e))
  }
  requested_packages <- function(plan) {
    direct <- if ("direct" %in% names(plan)) plan[plan$direct %in% TRUE, , drop = FALSE] else
      plan[plan$ref %in% refs, , drop = FALSE]
    if (!is.null(request$proxy)) direct <- direct[direct$ref != request$proxy, , drop = FALSE]
    unique(c(request$packages, direct$package))
  }
  finish <- function(plan, references, target_platforms, roots = requested_packages(plan)) {
    repository <- plan$type %in% c("cran", "bioc", "standard") & !is.na(plan$version)
    pins <- if (any(repository))
      paste0(plan$type[repository], "::", plan$package[repository], "@", plan$version[repository]) else character()
    # Freeze every selected repository version for pkg_install(), including
    # those that were already binary in the first plan. A repository update
    # between planning and staging must not substitute a newer source build.
    attr(plan, "rcommons.pak_refs") <- unique(c(references, pins))
    attr(plan, "rcommons.pak_platforms") <- target_platforms
    attr(plan, "rcommons.requested_packages") <- roots
    plan
  }
  if (type == "source" || upgrade)
    return(finish(solve(request$refs, request$dependencies, platforms), request$refs, platforms))

  forced_source <- rc_pak_source_names(refs)
  plan <- solve(request$refs, request$dependencies, platforms)
  roots <- requested_packages(plan)
  if (!length(setdiff(platforms, "source"))) return(finish(plan, request$refs, platforms, roots))
  references <- request$refs
  unavailable <- character(); blocked <- character()
  repeat {
    candidates <- plan[plan$type %in% c("cran", "bioc", "standard") &
      plan$platform %in% "source" & !plan$package %in% c(forced_source, blocked) &
      !plan$ref %in% unavailable, , drop = FALSE]
    if (!nrow(candidates)) break
    # Requested roots have priority; subsequent passes also consider source
    # dependencies introduced by a preferred older binary release.
    candidates <- candidates[order(!candidates$package %in% roots), , drop = FALSE]
    candidate <- candidates[1L, , drop = FALSE]
    # Keep the normal platforms while querying metadata. Linux binary PPM
    # repositories are exposed at source-style URLs; removing "source" from
    # pkg.platforms makes pak 0.11.2 unable to discover their metadata at all.
    options(pkg.platforms = platforms)
    metadata <- pak::meta_list(pkg = candidate$package[[1L]])
    if (!is.data.frame(metadata) || !all(c("package", "version", "platform") %in% names(metadata)))
      stop("pak did not return usable binary-candidate metadata. No packages were installed.", call. = FALSE)
    binary <- metadata[metadata$package == candidate$package[[1L]] &
      !is.na(metadata$platform) & metadata$platform != "source" & !is.na(metadata$version), , drop = FALSE]
    if (!nrow(binary)) {
      unavailable <- c(unavailable, candidate$ref[[1L]])
      next
    }
    # Numeric comparison chooses the order; preserve the repository's literal
    # version spelling (e.g. 0.2-20), which is also part of archive filenames.
    versions <- unique(binary$version)
    versions <- versions[order(package_version(versions), decreasing = TRUE)]
    accepted <- FALSE
    for (version in versions) {
      pin <- paste0(candidate$type[[1L]], "::", candidate$package[[1L]], "@", version)
      preferred_refs <- unique(c(references, pin))
      preferred <- possible(preferred_refs, request$dependencies, platforms)
      selected <- if (!inherits(preferred, "error"))
        preferred[preferred$package == candidate$package[[1L]], , drop = FALSE] else NULL
      # Full pak resolution checks R/platform, repository identity, version,
      # and the entire dependency graph. A nested ?source override can still
      # require source at this version, so inspect the selected candidate too.
      if (!is.null(selected) && nrow(selected) == 1L && selected$platform[[1L]] != "source") {
        references <- preferred_refs
        plan <- preferred
        blocked <- character()
        accepted <- TRUE
        break
      }
    }
    if (!accepted) {
      blocked <- c(blocked, candidate$package[[1L]])
    }
  }
  finish(plan, references, platforms, roots)
}

rc_pak_source_names <- function(refs) {
  forced <- vapply(strsplit(refs, "?", fixed = TRUE), function(parts) {
    if (length(parts) < 2L) return(FALSE)
    flags <- tolower(strsplit(parts[[2L]], "&", fixed = TRUE)[[1L]])
    any(grepl("^source(?:=(?:true|1))?$", flags, perl = TRUE))
  }, logical(1))
  refs <- sub("[?].*$", "", refs[forced])
  refs <- sub("=$", "", refs)
  refs <- sub("^(?:cran|bioc|standard)::", "", refs, perl = TRUE)
  refs <- sub("@.*$", "", refs)
  refs[grepl("^[A-Za-z][A-Za-z0-9.]*$", refs)]
}

rc_pak_unavailable <- function(error) {
  message <- conditionMessage(error)
  if (!grepl("Could not solve package dependencies:", message, fixed = TRUE)) return(FALSE)
  # pak exposes solve failures as generic R conditions. Limit fallback to
  # recognizable dependency/unavailability failures; transport, corruption,
  # and unexpected implementation errors must stop before installation.
  failure <- paste(c("SSL", "TLS", "certificate", "timed out", "timeout",
    "HTTP[ /][45][0-9][0-9]", "[Cc]onnection (refused|reset)", "checksum",
    "corrupt", "invalid JSON", "[Ff]ailed to (download|connect|fetch)",
    "[Cc]ould not (download|connect|resolve host)", "missing value where",
    "subscript out of bounds", "internal error"), collapse = "|")
  if (grepl(failure, message, perl = TRUE, ignore.case = TRUE)) return(FALSE)
  grepl("Can't (find package|install dependency)|[Pp]latform mismatch|[Nn]o metadata available|[Cc]onflicts? with|dependency conflict", message)
}

# Run the same lookup for diagnostics and installation in a fresh worker.
rc_load_pak <- function(context_library = NULL) {
  paths <- unique(c(.libPaths(), .rc_state$bootstrap, context_library))
  if (!length(find.package("pak", lib.loc = paths, quiet = TRUE)))
    stop("Installation worker cannot find pak. Install pak >= 0.11.2 in the configured site or bootstrap library.", call. = FALSE)
  ns <- loadNamespace("pak", lib.loc = paths)
  version <- package_version(getNamespaceVersion(ns))
  if (version < "0.11.2")
    stop("rcommons installation requires pak >= 0.11.2 for current binary repository support.", call. = FALSE)
  list(ok = TRUE, version = as.character(version), path = getNamespaceInfo(ns, "path"),
       r_bioc_version = Sys.getenv("R_BIOC_VERSION", unset = NA_character_))
}

rc_pak_worker <- function(refs, stage, context_library, repositories, dependencies, upgrade,
                           expected_versions = NULL, type = "auto", reuse = NULL) {
  rc_load_pak(context_library)
  type <- match.arg(type, c("auto", "source"))
  options(repos = repositories)
  options(pkg.sysreqs = FALSE, pkg.sysreqs_db_update = FALSE,
          pkg.sysreqs_lookup_system = FALSE,
          pkg.include_linkingto = TRUE)
  if (type == "source") options(pkg.platforms = "source")
  dir.create(stage, recursive = TRUE, showWarnings = FALSE)
  if (length(context_library) && all(dir.exists(context_library))) {
    .libPaths(unique(c(stage, context_library, .libPaths())), include.site = FALSE)
    # pak's installation subprocess inherits this explicit search path; its
    # destination remains the separate staging library, never cache targets.
    Sys.setenv(R_LIBS = paste(unique(c(context_library, .libPaths())), collapse = .Platform$path.sep))
  }
  request <- rc_pak_request(refs, dependencies, upgrade, type)
  if (!is.null(request$directory))
    on.exit(unlink(request$directory, recursive = TRUE), add = TRUE)
  metadata <- rc_timed("pak planning", rc_pak_plan(refs, dependencies = dependencies,
                           upgrade = upgrade, type = type, request = request))
  if (!is.data.frame(metadata) || !all(c("package", "ref") %in% names(metadata)))
    stop("pak did not return usable package-source metadata.", call. = FALSE)
  names <- attr(metadata, "rcommons.requested_packages")
  rc_check_requests(names)
  if (!length(names) || !all(names %in% metadata$package))
    stop("Could not identify the explicitly requested package(s) in pak's plan.", call. = FALSE)
  if (type == "source" && any(metadata$type %in% c("standard", "cran", "bioc") &
                              !is.na(metadata$platform) & metadata$platform != "source"))
    stop("Source-only resolution returned a binary. No packages were installed.", call. = FALSE)
  options(pkg.platforms = attr(metadata, "rcommons.pak_platforms"))
  candidates <- if (.Platform$OS.type == "unix") rc_pak_reuse(metadata, reuse) else rc_empty_records()
  reference <- NULL
  if (nrow(candidates)) {
    reference <- tempfile("rcommons-reference-")
    dir.create(reference)
    on.exit(unlink(reference, recursive = TRUE), add = TRUE)
    if (!all(file.symlink(candidates$path, file.path(reference, candidates$package))))
      stop("Unable to create isolated dependency library.")
    constraints <- tempfile("rcommons-constraints-")
    on.exit(unlink(constraints, recursive = TRUE), add = TRUE)
    attr(metadata, "rcommons.pak_refs") <- rc_pak_reuse_refs(metadata, candidates, constraints)
    message("Matching cached dependencies available to pak: ", nrow(candidates))
  }
  out <- rc_timed("pak staging", rc_pak_stage(metadata, stage, upgrade, request$dependencies, type, reference))
  out$reused <- candidates[!candidates$package %in% list.files(stage), , drop = FALSE]
  out
}

rc_source_refs <- function(library, packages, metadata = NULL) {
  refs <- stats::setNames(character(length(packages)), packages)
  for (name in packages) {
    desc <- rc_read_description(file.path(library, name))
    field <- function(x) if (x %in% names(desc) && !is.na(desc[[x]])) unname(desc[[x]]) else ""
    plan <- if (!is.null(metadata) && name %in% metadata$package)
      metadata[match(name, metadata$package), , drop = FALSE] else NULL
    ref <- if (!is.null(plan)) plan$ref[[1L]] else ""
    if (is.na(ref)) ref <- ""
    urls <- if (!is.null(plan) && "sources" %in% names(plan)) plan$sources[[1L]] else character()
    binary <- !is.null(plan) && "platform" %in% names(plan) &&
      !is.na(plan$platform[[1L]]) && plan$platform[[1L]] != "source"
    # PPM serves Linux binaries under src/contrib too. Their URL is not a
    # portable source reference; retain a versioned repository identity.
    source_urls <- if (binary) character() else
      urls[!is.na(urls) & grepl("^https?://.*/src/contrib/.*[.]tar[.]gz([?].*)?$", urls)]
    if (field("RemoteType") == "github" && nzchar(field("RemoteSha"))) {
      ref <- paste0("github::", field("RemoteUsername"), "/", field("RemoteRepo"))
      if (nzchar(field("RemoteSubdir"))) ref <- paste0(ref, "/", field("RemoteSubdir"))
      refs[[name]] <- paste0(name, "=", ref, "@", field("RemoteSha"))
    } else if (nzchar(ref) && grepl("^(?:(standard|cran|bioc)::)?[A-Za-z][A-Za-z0-9.]*(?:@[^?]+)?(?:[?].*)?$", ref, perl = TRUE)) {
      # A bare pak reference means the configured repositories, not necessarily
      # CRAN. Preserve custom source URLs when available. Binary plans retain a
      # versioned standard reference and snapshots also record the repositories.
      if (startsWith(ref, "cran::") || identical(field("Repository"), "CRAN")) {
        refs[[name]] <- paste0("cran::", name, "@", field("Version"))
      } else if (startsWith(ref, "bioc::") || grepl("bioc", field("Repository"), ignore.case = TRUE)) {
        refs[[name]] <- paste0("bioc::", name, "@", field("Version"))
      } else if (length(source_urls)) {
        refs[[name]] <- paste0(name, "=url::", source_urls[[1L]])
      } else {
        refs[[name]] <- paste0("standard::", name, "@", field("Version"))
      }
    } else if (nzchar(ref)) {
      if (grepl("^(?:[A-Za-z][A-Za-z0-9.]*=)?local::", ref, perl = TRUE)) {
        file_urls <- urls[!is.na(urls) & startsWith(urls, "file://")]
        local_path <- if (length(file_urls)) utils::URLdecode(sub("^file://", "", file_urls[[1L]])) else
          sub("^(?:[A-Za-z][A-Za-z0-9.]*=)?local::", "", ref, perl = TRUE)
        if (.Platform$OS.type == "windows" && grepl("^/[A-Za-z]:/", local_path))
          local_path <- substring(local_path, 2L)
        ref <- paste0(name, "=local::", rc_normalize(local_path, mustWork = TRUE))
      }
      refs[[name]] <- ref
    } else if (nzchar(field("Repository")) && grepl("bioc", field("Repository"), ignore.case = TRUE)) {
      refs[[name]] <- paste0("bioc::", name, "@", desc[["Version"]])
    } else if (identical(field("Repository"), "CRAN")) {
      refs[[name]] <- paste0("cran::", name, "@", desc[["Version"]])
    } else if (nzchar(field("RemoteUrl"))) {
      refs[[name]] <- field("RemoteUrl")
    } else {
      refs[[name]] <- paste0("installed::", name, "@", desc[["Version"]])
    }
  }
  refs
}

rc_fetch_packages <- function(refs, project, config, dependencies, upgrade,
                               expected_versions = NULL, type = "auto", verbose = FALSE,
                               build_library = NULL, reuse = NULL) {
  if (!length(config$write_cache))
    stop("Installation needs a writable cache. Configure a personal writable cache alongside the shared read-only cache.", call. = FALSE)
  rc_management()
  stage <- tempfile("rcommons-pak-library-")
  dir.create(stage)
  on.exit(if (dir.exists(stage)) rc_unlink_entry(stage), add = TRUE)
  result <- rc_stage_packages(stage, refs, project, config, dependencies, upgrade,
                              expected_versions, type, verbose, build_library, reuse)
  collected <- rc_collect_stage(stage, result, project, config, type, verbose, expected_versions)
  if (NROW(result$reused)) collected$records <- rbind(collected$records, result$reused)
  collected
}

rc_stage_packages <- function(stage, refs, project, config, dependencies, upgrade,
                              expected_versions, type, verbose, build_library = NULL,
                              reuse = NULL) {
  context <- c(build_library, rc_project_paths(project, config)$library)
  rc_subprocess("rc_pak_worker", list(refs = refs, stage = stage,
    context_library = context, repositories = config$repos,
    dependencies = dependencies, upgrade = upgrade, expected_versions = expected_versions,
    type = type, reuse = reuse), config = config, stream = verbose)
}

install <- function(packages, project = getwd(), dependencies = TRUE,
                    mode = c("auto", "new", "cache"), config = NULL, upgrade = FALSE,
                    type = c("auto", "source"), version = NULL, hash = NULL,
                    verbose = TRUE) {
  # Catch common requests before launching pak. The resolved plan also
  # checks package identity for arbitrary local paths, URLs and aliases.
  if (is.character(packages)) {
    refs <- sub("[?@].*$", "", sub("^(github|cran|standard|bioc)::", "", packages))
    rc_check_requests(sub("^[[:alnum:]._-]+/", "", refs))
    local <- sub("^local::", "", packages)
    for (path in local[dir.exists(local)]) {
      desc <- file.path(path, "DESCRIPTION")
      if (file.exists(desc)) rc_check_requests(read.dcf(desc, fields = "Package")[, 1L])
    }
  }
  brief <- is.null(verbose) && interactive() && !rc_worker()
  if (is.null(verbose)) verbose <- FALSE
  verbose <- rc_scalar_flag(verbose, "verbose")
  mode <- match.arg(mode)
  type <- match.arg(type)
  rc_scalar_flag(upgrade, "upgrade")
  config <- rc_config(config); project <- rc_project(project)
  if (!rc_worker()) {
    started <- proc.time()[["elapsed"]]
    result <- rc_mutation("install", list(packages = packages, project = project,
      dependencies = dependencies, mode = mode, config = config, upgrade = upgrade,
      type = type, version = version, hash = hash, verbose = verbose), project, config)
    if (verbose || brief) {
      report <- attr(result, "rcommons.receipt", exact = TRUE)
      if (verbose && length(report)) message(paste(report, collapse = "\n"))
      if (brief) message(attr(result, "rcommons.summary"))
      message(sprintf("Installation finished in %.1fs.", proc.time()[["elapsed"]]-started))
    }
    attr(result, "rcommons.receipt") <- attr(result, "rcommons.summary") <- NULL
    return(invisible(rc_display(result)))
  }
  rc_install_set(packages, project, dependencies, mode, config, upgrade, type, verbose,
                 version = version, hash = hash)
}

# A GitHub revision selects the requested source only. Let pak resolve it
# unchanged, then offer repository dependencies from the resolved plan.
# Existing local paths have already been normalized to local:: by rc_reference.
rc_pak_reuse_request <- function(refs) {
  plain <- grepl("^[A-Za-z][A-Za-z0-9.]*$", refs)
  github <- grepl(paste0(
    "^(?:[A-Za-z][A-Za-z0-9.]*=)?(?:github::|https?://github[.]com/|git@github[.]com:)?",
    "[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+(?:[/@#][^?[:space:]]+)?$"
  ), refs, perl = TRUE)
  all(plain | github)
}

rc_install_set <- function(packages, project, dependencies, mode, config, upgrade,
                           type, verbose, clean = FALSE, version = NULL, hash = NULL) {
  if (!is.character(packages) || !length(packages) || anyNA(packages))
    stop("Supply at least one package name or pak source reference.", call. = FALSE)
  rc_scalar_flag(dependencies, "dependencies")
  requests <- lapply(unname(packages), rc_reference)
  keys <- vapply(requests, function(x) if (x$explicit) "" else x$name, character(1))
  if (anyDuplicated(keys[nzchar(keys)])) stop("Duplicate package request.")
  pins <- rc_pins(version, keys, "version")
  hashes <- rc_pins(hash, keys, "hash")
  if (mode == "cache" && (type == "source" || any(!nzchar(keys)) || upgrade))
    stop("Cache-only mode requires package names and cannot request sources or upgrades.")
  if (length(hashes) && (type == "source" || mode == "new" || upgrade))
    stop("An exact hash requires a cached build. Cannot request a new build or upgrade.")
  if (verbose) message("Reading the installed package cache ...")
  view <- rc_index_view(config)
  available <- view$records
  previous_paths <- available$path
  cached <- list(); fetch <- character()
  for (request in requests) {
    if (request$explicit) {
      fetch <- c(fetch, request$ref)
      next
    }
    name <- request$name
    if (!is.null(request$version)) {
      if (name %in% names(pins) && pins[[name]] != request$version)
        stop("Conflicting version requests for ", name)
      pins[name] <- request$version
    }
    hits <- available$package == name
    if (name %in% names(pins)) {
      hits <- hits & available$version == pins[[name]]
      request$ref <- paste0(name, "@", pins[[name]])
    }
    if (name %in% names(hashes)) {
      hashes[[name]] <- rc_resolve_hash(hashes, name, available, hits)
      hits <- hits & available$hash == hashes[[name]]
    }
    if (!any(hits) && (mode == "cache" || name %in% names(hashes)))
      stop("No cached build satisfies the exact request for ", name, ".")
    if (mode != "new" && type == "auto" && any(hits)) {
      cached[[length(cached) + 1L]] <- request
    } else fetch <- c(fetch, request$ref)
  }
  paths <- rc_project_paths(project, config)
  if (dir.exists(file.path(paths$generations, ".pending")))
    stop("An installation is pending. Run cache_resume() or cache_resume(discard = TRUE).",
         call. = FALSE)
  request <- list(base = paths$generation, clean = clean, dependencies = dependencies,
                  upgrade = upgrade, type = type, pins = pins, hashes = hashes,
                  cached = vapply(cached, function(x) x$name, character(1)),
                  mode = mode, repair = FALSE)
  if (length(fetch)) {
    reuse <- NULL
    if (dependencies && !upgrade && type == "auto" && !length(hashes) &&
        !length(pins) && rc_pak_reuse_request(fetch)) {
      current <- if (clean) rc_empty_records() else rc_current_records(project, config)
      reuse <- rbind(available[available$hash %in% current$hash, , drop = FALSE], rc_sort_records(available))
    }
    return(rc_pending_install(project, config, verbose, request, fetch, reuse))
  }
  rc_finish_install(project, config, verbose, request, view, previous_paths)
}

rc_finish_install <- function(project, config, verbose, request, view, previous_paths,
                              result = NULL, pending = NULL) {
  current <- if (request$clean) rc_empty_records() else rc_current_records(project, config)
  dependencies <- request$dependencies
  pins <- request$pins
  hashes <- request$hashes
  mode <- request$mode
  fixed <- NULL
  roots <- request$cached
  if (!is.null(result) && !request$repair) {
    # Bind explicit source requests to the exact artifacts pak actually built.
    fixed <- result$records
    roots <- unique(c(roots, setdiff(result$packages, "rcommons")))
  }
  if (verbose) message("Selecting compatible packages for the project ...")
  attempted <- if (request$repair) result$packages else character()
  repeat {
    selected <- tryCatch(rc_index_select(view, roots, FALSE, current = current,
      dependencies = dependencies, versions = pins, hashes = hashes, fixed = fixed),
      rcommons_missing_dependency = identity)
    if (!inherits(selected, "rcommons_missing_dependency")) break
    missing <- selected$package
    if (mode == "cache" || !dependencies || !length(request$cached) || missing %in% attempted ||
        !length(config$repos) || !length(config$write_cache)) stop(selected)
    attempted <- c(attempted, missing)
    if (verbose) message("Fetching missing cached dependency: ", missing)
    if (is.null(pending)) {
      request$repair <- TRUE
      return(rc_pending_install(project, config, verbose, request, missing))
    }
    rc_fetch_packages(missing, project, config, TRUE, request$upgrade,
                      type = request$type, verbose = verbose)
    view <- rc_index_view(config)
  }
  requirements <- selected$deps
  selected <- selected$records
  combined <- rc_exact_records(rc_merge_records(current, selected), view)
  target <- rc_commit(combined, project, config,
                      reason = if (!is.null(result)) "pak-install" else if (mode == "cache") "cache-link" else "cache-install",
                      expected = request$base, verbose = verbose, requirements = requirements,
                      pending = pending)
  if (verbose) {
    # Read this operation's immutable manifest, even if another writer has
    # already advanced the project. Never claim success for an aborted commit.
    attr(selected, "rcommons.receipt") <- tryCatch({
      links <- readRDS(file.path(target, "manifest.rds"))$links
      mode <- links$mode[match(selected$package, links$package)]
      c(paste0("Project library: ", file.path(target, "library")),
        paste0("  ", selected$package, " ", selected$version, " - ",
          ifelse(selected$path %in% previous_paths, "reused from cache", "cached"),
          " and ", ifelse(mode == "copy", "copied", paste0("linked (", mode, ")"))),
        paste0("Cache: ", unique(selected$cache)))
    }, error = function(e) paste("Committed", target, "but could not read the installation summary:", conditionMessage(e)))
  }
  direct <- match(roots, selected$package)
  labels <- paste(selected$package[direct], selected$version[direct])
  attr(selected, "rcommons.summary") <- sprintf(
    "%s. %d new builds, %d reused. Generation %s contains %d packages.",
    paste(labels, collapse = ", "),
    sum(!selected$path %in% previous_paths), sum(selected$path %in% previous_paths),
    basename(target), nrow(combined))
  rc_reactivate_if_current(project, config)
  invisible(selected)
}

rebuild <- function(file, project = getwd(), config = NULL, clean = TRUE,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  if (!rc_worker()) return(rc_mutation("rebuild", list(file = file, project = project,
    config = config, clean = clean, verbose = verbose), project, config))
  saved <- rc_read_snapshot(file)
  records <- rc_project_records(saved$records)
  if (!is.null(saved$repositories)) {
    config$repos <- saved$repositories
    config <- rc_config(config)
  }
  bad <- !nzchar(records$source) | grepl("^(installed::|installed-library$|repository:)", records$source)
  if (any(bad)) stop("Source reconstruction is unavailable for: ", paste(records$package[bad], collapse = ", "),
                      ". Supply the original source or use exact restore on a compatible cache.", call. = FALSE)
  paths <- rc_project_paths(project, config)
  actual <- rc_empty_records()
  if (nrow(records)) {
    fetched <- rc_fetch_packages(records$source, project, config, dependencies = TRUE,
                                upgrade = FALSE, verbose = verbose, expected_versions = stats::setNames(records$version, records$package))
    actual <- rc_project_records(fetched$records)
  }
  for (i in seq_len(nrow(records))) {
    row <- actual[actual$package == records$package[i], , drop = FALSE]
    if (nrow(row) != 1L || row$version != records$version[i])
      stop("Source reconstruction did not preserve the requested version of ", records$package[i], call. = FALSE)
  }
  combined <- rc_merge_records(rc_current_records(project, config), actual, clean = isTRUE(clean))
  rc_commit(combined, project, config, reason = "source-rebuild-new-content-identities", expected = paths$generation)
  rc_reactivate_if_current(project, config)
  invisible(actual)
}
