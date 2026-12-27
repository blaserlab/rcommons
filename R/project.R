rc_library_runtime <- function(config) config$runtime

# Recognize libraries created by the former abbreviated layout.
rc_legacy_runtime <- function(config) {
  version <- sub("^(R-[0-9]+[.][0-9]+).*", "\\1", config$runtime)
  paste0(version, "-", substr(rc_md5_text(config$runtime), 1L, 12L))
}

rc_rstudio_projects <- function(project) {
  files <- list.files(project, pattern = "[.]Rproj$", all.files = TRUE,
                      full.names = TRUE, ignore.case = TRUE)
  files[!dir.exists(files)]
}

rc_project_paths <- function(project = getwd(), config = NULL) {
  config <- rc_config(config)
  project <- rc_normalize(project, mustWork = FALSE)
  runtime <- rc_library_runtime(config)
  legacy <- rc_legacy_runtime(config)
  key <- rc_project_key(project)
  slot <- function(base, tag) rc_project_slot(file.path(base, config$user_key, tag), key, project)
  intended <- slot(config$library_root, runtime)
  candidates <- c(intended,
    slot(config$library_root, legacy))
  candidates <- unique(candidates)
  has_generation <- vapply(candidates, function(path) {
    dirs <- list.dirs(file.path(path, "generations"), recursive = FALSE,
                      full.names = TRUE)
    any(grepl("^[0-9]{12}$", basename(dirs)) &
          file.exists(file.path(dirs, "COMPLETE")))
  }, logical(1))
  if (sum(has_generation) > 1L)
    stop("Multiple initialized libraries exist for this user and project: ",
         paste(candidates[has_generation], collapse = "; "),
         ". Select the intended library_root explicitly or move the obsolete copy out of the managed tree; no libraries were merged.",
         call. = FALSE)
  root <- if (any(has_generation)) candidates[which(has_generation)[1L]] else intended
  generations <- file.path(root, "generations")
  dirs <- if (dir.exists(generations)) list.dirs(generations, full.names = TRUE, recursive = FALSE) else character()
  dirs <- dirs[grepl("^[0-9]{12}$", basename(dirs)) & file.exists(file.path(dirs, "COMPLETE"))]
  generation <- if (length(dirs)) sort(dirs, decreasing = TRUE)[1L] else file.path(generations, "000000000000")
  project_export <- file.path(project, "library_catalogs", config$user_key, runtime)
  list(project = project, root = root, generations = generations, generation = generation,
       library = file.path(generation, "library"),
       manifest = file.path(generation, "manifest.rds"),
       catalog = file.path(generation, "catalog.tsv"),
       dependencies = file.path(generation, "dependencies.tsv"),
       history = generations, lock = file.path(root, "project.lock"),
       library_root = dirname(dirname(dirname(root))),
       legacy_layout = !identical(root, intended), runtime_directory = basename(dirname(root)),
       project_export = project_export,
       project_catalog = file.path(project_export, "catalog.tsv"),
       project_manifest = file.path(project_export, "manifest.rds"),
       project_dependencies = file.path(project_export, "dependencies.tsv"),
       rstudio_project = rc_rstudio_projects(project))
}

rc_project <- function(project = getwd(), require = TRUE) {
  project <- rc_normalize(project, mustWork = require)
  root <- rc_project_root(project)
  if (!is.null(root) && length(root) && nzchar(root)) return(root)
  if (require) stop("No rcommons project was found at or above ", project,
                    ". Call rcommons::init() first.", call. = FALSE)
  project
}

rc_manifest <- function(project, config, paths = NULL) {
  if (is.null(paths)) paths <- rc_project_paths(project, config)
  if (!file.exists(paths$manifest)) {
    if (file.exists(file.path(paths$generation, "COMPLETE")))
      stop("Committed project generation is missing its manifest: ", paths$generation, call. = FALSE)
    return(NULL)
  }
  manifest <- tryCatch(readRDS(paths$manifest), error = function(e)
    stop("Unreadable committed project manifest: ", paths$manifest, ". ", conditionMessage(e), call. = FALSE))
  if (!is.list(manifest) || !identical(manifest$schema, 1L) || !is.data.frame(manifest$records))
    stop("Unsupported or corrupt project manifest: ", paths$manifest, call. = FALSE)
  if (!identical(manifest$runtime, config$runtime))
    stop("The project library belongs to a different R/platform runtime: ",
         paths$root, call. = FALSE)
  manifest
}

# The bootstrap namespace belongs to the tools library. Only project
# selections are filtered, never the shared cache or historical manifests.
rc_project_records <- function(records) {
  if ("rcommons" %in% records$package) records[records$package != "rcommons", , drop = FALSE]
  else records
}

rc_check_requests <- function(packages) {
  if ("rcommons" %in% packages)
    stop("rcommons belongs in the tools library. Use rcommons::update_rcommons().", call. = FALSE)
}

rc_current_records <- function(project, config) {
  manifest <- rc_manifest(project, config)
  if (is.null(manifest)) rc_empty_records() else rc_project_records(manifest$records)
}

rc_loaded_conflicts <- function(records, old = NULL) {
  loaded <- intersect(records$package, loadedNamespaces())
  result <- character()
  for (name in loaded) {
    # rcommons itself is the bootstrap entry point. Its code cannot switch in
    # place, so changing its cached build still requires a new R session.
    path <- tryCatch(getNamespaceInfo(asNamespace(name), "path"), error = function(e) "")
    row <- records[records$package == name, , drop = FALSE]
    if (nzchar(path) && identical(rc_normalize(path), rc_normalize(row$path))) next
    if (rc_bootstrap_match(name, path, row$path)) next
    version <- as.character(getNamespaceVersion(name))
    # A conflicting path cannot establish build identity from version alone.
    result <- c(result, paste0(name, " (loaded ", version, ", requested ", row$version, ")"))
  }
  result
}

rc_write_tsv <- function(x, path) {
  utils::write.table(x, file = path, sep = "\t", quote = TRUE, row.names = FALSE,
                     col.names = TRUE, na = "", fileEncoding = "UTF-8")
  invisible(path)
}

rc_commit <- function(records, project, config, reason = "update", expected = NULL,
                      allow_loaded = FALSE, verbose = getOption("rcommons.worker.verbose", FALSE),
                      requirements = NULL, pending = NULL, external = NULL) {
  records <- rc_project_records(records)
  if ("rcommons" %in% requirements$parent)
    requirements <- requirements[requirements$parent != "rcommons", , drop = FALSE]
  allow_loaded <- isTRUE(allow_loaded) || rc_worker()
  rc_management()
  paths <- rc_project_paths(project, config)
  dir.create(paths$generations, recursive = TRUE, showWarnings = FALSE)
  rc_fault("project_before_lock")
  rc_with_lock(paths$lock, {
    current <- rc_project_paths(project, config)
    if (!identical(paths$root, current$root)) stop("Project slot changed concurrently. Retry.")
    claim <- file.path(current$root, "project.rds")
    if (!file.exists(claim)) rc_atomic_save_rds(current$project, claim)
    if (!is.null(expected) && !identical(expected, current$generation))
      stop("The project changed in another R session while this operation was being prepared. Retry against its new catalog.", call. = FALSE)
    if (is.null(requirements)) {
      view <- rc_index_view(config)
      records <- rc_exact_records(records, view)
      requirements <- rc_index_deps(records, view)
    }
    if (verbose) message("Checking project dependencies ...")
    rc_validate_set(records, requirements = requirements)
    rc_check_cycles(records, requirements)
    old <- rc_current_records(project, config)
    removed_loaded <- intersect(setdiff(old$package, records$package), loadedNamespaces())
    if (length(removed_loaded) && !allow_loaded)
      stop("Restart R before removing loaded package builds: ", paste(removed_loaded, collapse = ", "), call. = FALSE)
    conflicts <- rc_loaded_conflicts(records, old)
    if (length(conflicts) && !allow_loaded)
      stop("Restart R before changing loaded package builds: ", paste(conflicts, collapse = ", "), call. = FALSE)
    committed <- list.dirs(paths$generations, recursive = FALSE, full.names = FALSE)
    committed <- committed[grepl("^[0-9]{12}$", committed)]
    number <- if (length(committed)) max(as.numeric(committed)) + 1 else 1
    target <- file.path(paths$generations, sprintf("%012.0f", number))
    prepared <- !is.null(pending) && config$link_method != "copy"
    if (prepared) {
      stage <- pending$next_dir
      rc_pending_prepare(pending, records)
    } else {
      stage <- tempfile(".staging-", tmpdir = paths$generations)
      dir.create(file.path(stage, "library"), recursive = TRUE)
      on.exit(if (dir.exists(stage)) rc_unlink_entry(stage), add = TRUE)
    }
    links <- data.frame(package = records$package, mode = character(nrow(records)),
                         target = records$path, stringsAsFactors = FALSE)
    if (.Platform$OS.type == "unix" && config$link_method %in% c("auto", "symlink") && nrow(records)) {
      if (verbose) message("Linking ", nrow(records), " packages ...")
      missing <- !dir.exists(records$path)
      if (any(missing)) stop("Missing cache target: ", records$path[which(missing)[1L]],
                             ". Run cache_reindex() on the affected cache.")
      dest <- file.path(stage, "library", records$package)
      add <- if (prepared) !file.exists(dest) else rep(TRUE, length(dest))
      if (any(add) && !all(file.symlink(records$path[add], dest[add])))
        stop("Could not create project symlinks.")
      links$mode <- "symlink"
      rc_fault("project_link")
    } else {
      progress <- rc_progress("Linking", records$package, verbose)
      for (i in seq_len(nrow(records))) {
        progress(i)
        dest <- file.path(stage, "library", records$package[i])
        links$mode[i] <- if (prepared && file.exists(dest)) {
          if (config$link_method == "auto") "junction" else config$link_method
        } else rc_link_package(records$path[i], dest, method = config$link_method)
        rc_fault("project_link")
      }
      progress()
    }
    if (verbose) message("Saving project library and catalog ...")
    manifest <- list(schema = 1L, rcommons_version = as.character(utils::packageVersion("rcommons")),
       project = project, user = config$user, runtime = config$runtime,
       r_version = as.character(getRversion()), created = rc_now(), reason = reason,
       repositories = config$repos, bioc_version = config$bioc_version,
       generation = basename(target), records = records, links = links,
       dependencies = requirements, system = rc_system_versions())
    rc_atomic_save_rds(manifest, file.path(stage, "manifest.rds"))
    rc_portable(records, manifest$dependencies, stage)
    rc_fault("project_metadata")
    writeLines("rcommons-project-generation-1", file.path(stage, "COMPLETE"))
    rc_fault("project_before_commit")
    rc_external_guard(current, config, external, full = TRUE)
    if (!file.rename(stage, target)) stop("Unable to commit the new project generation; the previous library is unchanged.", call. = FALSE)
    if (!is.null(pending)) rc_pending_cleanup(pending$root)
    # A fresh clone may already contain this user's recorded environment.
    # Do not replace that record just because a private library was created.
    if (reason != "initialize" || !file.exists(paths$project_catalog)) {
      exported <- rc_export_catalog(rc_project_paths(project, config), config, warn = TRUE)
      if (verbose && !identical(exported, FALSE)) message("Project catalog: ", paths$project_catalog)
    } else if (verbose) message("Kept existing project catalog: ", paths$project_catalog)
    if (verbose) {
      message("Saved generation ",basename(target)," with ",nrow(records)," packages in ",file.path(target,"library"))
      if (nrow(links)) message("Library entries: ",sum(links$mode!="copy")," linked, ",sum(links$mode=="copy")," copied.")
    }
    rc_fault("project_after_commit")
    invisible(target)
  }, timeout = config$lock_timeout)
}

rc_project_scaffold <- function(project) {
  write_new <- function(path, lines) {
    if (file.exists(path)) {
      if (dir.exists(path)) stop("A directory occupies the required project file: ", path, call. = FALSE)
      return(invisible(path))
    }
    temporary <- tempfile(".rcommons-project-", tmpdir = project)
    on.exit(unlink(temporary), add = TRUE)
    writeLines(lines, temporary, useBytes = TRUE)
    # file.copy(overwrite = FALSE) preserves existing project settings, even
    # if another initializer created the file while this one was preparing it.
    if (!file.exists(path) && !file.copy(temporary, path, overwrite = FALSE))
      stop("Cannot create project file: ", path, call. = FALSE)
    invisible(path)
  }
  had_project <- length(rc_rstudio_projects(project)) > 0L ||
    (file.exists(file.path(project, ".rcommons")) &&
       !dir.exists(file.path(project, ".rcommons")))
  error <- tryCatch({
    if (!length(rc_rstudio_projects(project))) {
      name <- rc_safe_component(basename(project), "project", 80L)
      if (grepl("^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$", name, ignore.case = TRUE))
        name <- paste0("project-", name)
      write_new(file.path(project, paste0(name, ".Rproj")),
        c("Version: 1.0", "", "RestoreWorkspace: No", "SaveWorkspace: No",
          "AlwaysSaveHistory: Default", "", "EnableCodeIndexing: Yes",
          "UseSpacesForTab: Yes", "NumSpacesForTab: 2", "Encoding: UTF-8"))
    }
    write_new(file.path(project, ".rcommons"),
      c("Format: rcommons-1", "Profile: user-or-site"))
    NULL
  }, error = identity)
  if (inherits(error, "error")) {
    if (!had_project) stop(error)
    warning(structure(list(message = paste0(
      "The existing project remains usable, but its RStudio project scaffolding could not be completed: ",
      conditionMessage(error)), call = NULL),
      class = c("rcommons_catalog_warning", "warning", "condition")))
  }
  invisible(rc_rstudio_projects(project))
}

# Only the interactive caller may ask the IDE to change projects. Startup,
# automatic reactivation and workers never call this helper.
rc_open_project <- function(project, api = NULL) {
  if (is.null(api)) {
    if (!interactive() || rc_worker() ||
        !(identical(Sys.getenv("RSTUDIO"), "1") || "tools:rstudio" %in% search()))
      return(invisible(FALSE))
    if (!requireNamespace("rstudioapi", quietly = TRUE) || !rstudioapi::isAvailable()) {
      warning("Project initialized. RStudio project switching needs rstudioapi in the site library. Open the .Rproj manually.", call. = FALSE)
      return(invisible(FALSE))
    }
    api <- list(current = rstudioapi::getActiveProject, open = rstudioapi::openProject)
  }
  current <- api$current()
  if (length(current) && nzchar(current) && identical(rc_normalize(current), project))
    return(invisible(FALSE))
  files <- rc_rstudio_projects(project)
  if (length(files) != 1L) {
    warning("Project initialized. Found ", length(files), " .Rproj files in ", project,
            ". Select the intended project in RStudio.", call. = FALSE)
    return(invisible(FALSE))
  }
  message("Opening ", files[[1L]], " in RStudio.")
  api$open(files[[1L]], newSession = FALSE)
  invisible(TRUE)
}

init <- function(project = getwd(), packages = NULL, config = NULL,
                  activate = interactive(), open = activate,
                  git = TRUE, github = FALSE, private = TRUE,
  template = NULL, kind = c("project", "package"), template_args = list(),
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  git <- rc_scalar_flag(git, "git")
  private <- rc_scalar_flag(private, "private")
  if (!git && !identical(github, FALSE)) stop("GitHub setup requires git = TRUE.")
  config <- rc_config(config)
  rc_check_requests(packages)
  rc_check_destination(project, config)
  activate <- rc_scalar_flag(activate, "activate")
  open <- rc_scalar_flag(open, "open")
  if (open && !activate) stop("Opening an RStudio project requires activate = TRUE.", call. = FALSE)
  if (!rc_worker()) {
    kind <- match.arg(kind)
    if (missing(template) && !file.exists(project)) template <- getOption("rcommons.template")
    rc_template(project, template, kind, template_args, verbose)
    result <- rc_mutation("init",
      list(project = project, packages = packages, config = config, activate = FALSE, verbose = verbose),
      project, config, activate_after = activate)
    if (git) {
      if (verbose) message(if (is.null(rc_git_head(result$project))) "Initializing local Git ..." else "Using existing Git repository ...")
      rc_git_setup(result$project, github, private, independent=is.character(template))
      if (verbose && !identical(github,FALSE)) message("Configured GitHub origin.")
      if (activate) try(rc_prompt(result$project, config$git_prompt), silent = TRUE)
    }
    if (open && verbose) message("Requesting RStudio project switch ...")
    if (open) tryCatch(rc_open_project(rc_normalize(project, mustWork = TRUE)),
      error = function(e) warning("Project initialized, but RStudio could not open it. ",
                                   conditionMessage(e), call. = FALSE))
    return(invisible(result))
  }
  rc_one_string(project, "project")
  dir.create(project, recursive = TRUE, showWarnings = FALSE)
  project <- rc_normalize(project, mustWork = TRUE)
  if (verbose) message("Preparing project files in ",project)
  rc_check_destination(project, config)
  rc_project_scaffold(project)
  initial <- rc_project_paths(project, config)
  if (!is.null(rc_manifest(project, config))) {
    if (verbose) message("Keeping existing library and refreshing its catalog.")
    rc_with_lock(initial$lock,
      rc_export_catalog(rc_project_paths(project, config), config, warn = TRUE),
      timeout = config$lock_timeout)
    if (isTRUE(activate)) rc_activate(project, config)
    return(invisible(rc_project_paths(project, config)))
  }
  view <- rc_index_view(config, verbose)
  automatic <- is.null(packages)
  if (automatic) {
    packages <- setdiff(unique(view$records$package), "rcommons")
    for (site in config$site_library)
      packages <- setdiff(packages, list.dirs(site, full.names = FALSE, recursive = FALSE))
  }
  if (verbose) message("Selecting compatible cached packages ...")
  selected <- rc_index_select(view, packages, automatic)
  rc_commit(selected$records, project, config, reason = "initialize", expected = initial$generation,
            allow_loaded = TRUE, requirements = selected$deps)
  if (isTRUE(activate)) rc_activate(project, config)
  invisible(rc_project_paths(project, config))
}

rc_activate <- function(project = getwd(), config = NULL,
  verbose = TRUE, notify = message) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config)
  project <- rc_project(project)
  paths <- rc_project_paths(project, config)
  manifest <- rc_manifest(project, config, paths)
  if (is.null(manifest) || !dir.exists(paths$library))
    stop("This user has no initialized library for the project. Call rcommons::init().", call. = FALSE)
  if (!identical(manifest$runtime, config$runtime))
    stop("The project library belongs to a different R/platform runtime.", call. = FALSE)
  # Site profiles activate quietly. External changes still need a visible
  # notice, and a bootstrap repair must never strand them in an old generation.
  notice <- rc_external_banner(rc_external_scan(paths, manifest))
  if (nzchar(notice)) notify(notice)
  # Repair a tracked or manually installed copy before checking conflicts.
  # Rebuild from the other exact cache records in a clean worker, preserving
  # previous generations and refusing a concurrent generation change.
  entry <- file.path(paths$library, "rcommons")
  if (!nzchar(notice) && ("rcommons" %in% manifest$records$package || file.exists(entry) ||
      isTRUE(nzchar(Sys.readlink(entry), keepNA = TRUE)))) {
    if (verbose) message("Removing the project copy of rcommons from the active selection.")
    rc_subprocess("rc_commit", list(records = rc_project_records(manifest$records),
      project = project, config = config, reason = "remove-project-rcommons",
      expected = paths$generation, verbose = verbose))
    paths <- rc_project_paths(project, config)
    manifest <- rc_manifest(project, config, paths)
  }
  missing <- manifest$records$package[!file.exists(file.path(paths$library, manifest$records$package, "DESCRIPTION"))]
  if (length(missing)) stop("Broken or missing project package links: ", paste(missing, collapse = ", "), call. = FALSE)
  # Read metadata only before setting paths: do not load hashing, table, or
  # application packages into a fresh session during activation.
  conflicts <- character()
  previous <- getOption("rcommons.active")
  if (!is.null(previous))
    conflicts <- intersect(setdiff(previous$records$package, c("rcommons", manifest$records$package)), loadedNamespaces())
  for (name in intersect(manifest$records$package, loadedNamespaces())) {
    nspath <- getNamespaceInfo(asNamespace(name), "path")
    expected <- file.path(paths$library, name)
    if (!identical(rc_normalize(nspath), rc_normalize(expected)) &&
        !rc_bootstrap_match(name, nspath, expected)) {
      conflicts <- c(conflicts, name)
    }
  }
  if (length(conflicts) && isTRUE(config$strict))
    stop("Restart R to activate this project; namespaces are already loaded from another library: ",
         paste(conflicts, collapse = ", "), call. = FALSE)
  if (length(conflicts)) warning("Loaded namespaces still come from another library: ", paste(conflicts, collapse = ", "), call. = FALSE)
  if (rc_guard_mode(config) == "enforce") {
    rc_check_destination(project, config)
    if (!identical(rc_project_root(getwd()), project) || rc_protected(getwd(), config, working_directory = TRUE)) setwd(project)
  }
  .libPaths(c(paths$library, config$site_library, .Library), include.site = FALSE)
  options(rcommons.config = config,
          rcommons.active = list(project = project, generation = paths$generation,
                                 records = manifest$records,
                                 library_root = paths$library_root,
                                 legacy_layout = paths$legacy_layout,
                                 project_library = paths$library,
                                 project_catalog = paths$project_catalog), repos = config$repos)
  rc_prompt(project, config$git_prompt)
  if (verbose) message("Activated ", nrow(manifest$records), " packages in ", paths$library)
  invisible(paths$library)
}

# Internal compatibility entry point for older worker calls.
link <- function(packages, project = getwd(), dependencies = TRUE, versions = NULL,
                 hashes = NULL, config = NULL,
                 verbose = TRUE) {
  install(packages, project, dependencies, mode = "cache", config = config,
          version = versions, hash = hashes, verbose = verbose)
}

rc_reactivate_if_current <- function(project, config) {
  active <- getOption("rcommons.active")
  if (!is.null(active) && identical(active$project, project)) rc_activate(project, config)
  invisible(NULL)
}

remove <- function(packages, project = getwd(), config = NULL,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  if (!rc_worker()) return(rc_mutation("remove", list(packages = packages, project = project,
    config = config, verbose = verbose), project, config))
  packages <- rc_package_names(packages)
  paths <- rc_project_paths(project, config)
  current <- rc_current_records(project, config)
  if (any(packages %in% loadedNamespaces()) && !rc_worker())
    stop("Restart R before removing loaded project packages.", call. = FALSE)
  if (verbose) message("Removing from this project only: ",paste(intersect(packages,current$package),collapse=", "),". Cached builds are retained.")
  remaining <- current[!current$package %in% packages, , drop = FALSE]
  rc_commit(remaining, project, config, reason = "remove", expected = paths$generation)
  rc_reactivate_if_current(project, config)
  invisible(remaining)
}

rollback <- function(project = getwd(), generation = NULL, config = NULL,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config); project <- rc_project(project)
  if (!rc_worker()) return(rc_mutation("rollback", list(project = project,
    generation = generation, config = config, verbose = verbose), project, config))
  paths <- rc_project_paths(project, config)
  candidates <- sort(list.dirs(paths$generations, full.names = FALSE, recursive = FALSE), decreasing = TRUE)
  candidates <- candidates[grepl("^[0-9]{12}$", candidates) &
    file.exists(file.path(paths$generations, candidates, "COMPLETE"))]
  if (is.null(generation)) {
    if (length(candidates) < 2L) stop("No previous committed generation exists.", call. = FALSE)
    generation <- candidates[2L]
  }
  rc_one_string(generation, "generation")
  if (!generation %in% candidates) stop("Unknown committed generation: ", generation, call. = FALSE)
  if (verbose) message("Restoring the selection from generation ",generation)
  old <- readRDS(file.path(paths$generations, generation, "manifest.rds"))
  rc_commit(old$records, project, config, reason = paste0("rollback-to-", generation), expected = paths$generation)
  rc_reactivate_if_current(project, config)
  invisible(rc_project_paths(project, config))
}
