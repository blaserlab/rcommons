# There is no project .Rprofile. The same generated startup block can be used
# in a user's .Rprofile or an administrator's Rprofile.site.

startup <- function(config = NULL, project = NULL,
  verbose = TRUE, notify = message) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  config <- rc_config(config)
  if (!is.null(config$bioc_version)) Sys.setenv(R_BIOC_VERSION = config$bioc_version)
  options(repos = config$repos, rcommons.config = config)
  # Existing group profiles set their fallback before calling startup().
  group <- getOption("rcommons.group")
  if (length(group) && file.path(group, "cache") %in% config$cache) {
    selected <- rc_template_default(group, "group")
    if (!is.null(selected))
      options(rcommons.template = selected, rcommons.group_template = selected)
  }
  if (verbose) message("Configured repositories. Looking for a project ...")
  root <- rc_project_root(if (is.null(project)) getwd() else project)
  guarded <- rc_guard_mode(config) != "off"
  before <- root
  if (guarded) root <- rc_guard_start(root, config, notify)
  if (!guarded && identical(config$project_guard, "enforce") &&
      !is.null(root) && rc_protected(root, config)) return(invisible(NULL))
  if (is.null(root)) return(invisible(NULL))

  paths <- rc_project_paths(root, config)
  if (!dir.exists(paths$library)) {
    if (!isTRUE(config$auto_init) &&
        !(guarded && identical(root, rc_normalize(config$base_project)))) {
      stop("This project has no rcommons library for the current user and runtime. Run rcommons::init() explicitly, or enable auto_init.",
           call. = FALSE)
    }
    # init(packages = NULL) uses the local compatible cache only. Startup
    # never installs from a repository or refreshes repository metadata.
    if (verbose) message("Creating a private project library from cached packages.")
    rc_init_subprocess(project = root, config = config)
  }
  rc_activate(project = root, config = config, verbose = verbose, notify = notify)
  rc_autoscan(root, config, verbose)
  if (guarded && !identical(before, root) && identical(Sys.getenv("RSTUDIO"), "1")) {
    # RStudio may still be initializing. Request a switch only once and
    # never close another open project or an unsaved interactive session.
    tryCatch({
      if (requireNamespace("rstudioapi", quietly=TRUE) && rstudioapi::isAvailable() &&
          !length(rstudioapi::getActiveProject())) rc_open_project(root)
      else notify("Working in ", rc_startup_path(root), ". Open its .Rproj to align the RStudio window.")
    }, error=function(e) notify("Open the base .Rproj manually: ", conditionMessage(e)))
  }
  invisible(root)
}

# These are candidates under R's standard startup rules. In particular, the
# current directory and environment may have changed after startup: selecting a
# candidate is not evidence that R executed it.
rc_startup_selection <- function(working_directory, home, environment, flags,
                                  r_etc = R.home("etc"), arch = Sys.getenv("R_ARCH")) {
  arch <- sub("^[/\\\\]+", "", arch)
  site_candidates <- function(name) {
    c(if (nzchar(arch)) file.path(r_etc, arch, name), file.path(r_etc, name))
  }
  user_candidates <- function(name, architecture = FALSE) {
    names <- c(if (architecture && nzchar(arch)) paste0(name, ".", arch), name)
    c(file.path(working_directory, names), file.path(home, names))
  }
  candidates <- list(
    site_environment = site_candidates("Renviron.site"),
    user_environment = user_candidates(".Renviron", architecture = TRUE),
    site_profile = site_candidates("Rprofile.site"),
    user_profile = user_candidates(".Rprofile")
  )
  selectors <- c(site_environment = "R_ENVIRON", user_environment = "R_ENVIRON_USER",
                 site_profile = "R_PROFILE", user_profile = "R_PROFILE_USER")
  switches <- c(site_environment = "--no-environ", user_environment = "--no-environ",
                site_profile = "--no-site-file", user_profile = "--no-init-file")
  rows <- lapply(names(candidates), function(role) {
    variable <- selectors[[role]]
    override <- unname(environment[variable])
    if (!length(override)) override <- NA_character_
    disabled <- "--vanilla" %in% flags || switches[[role]] %in% flags
    choices <- candidates[[role]]
    existing <- choices[file.exists(choices) & !dir.exists(choices)]
    if (!is.na(override)) {
      path <- if (nzchar(override)) {
        value <- path.expand(override)
        if (!grepl("^(/|[A-Za-z]:[/\\\\]|\\\\\\\\)", value)) {
          value <- file.path(working_directory, value)
        }
        rc_normalize(value)
      } else NA_character_
      source <- if (nzchar(override)) variable else paste0(variable, " is empty")
    } else if (length(existing)) {
      path <- rc_normalize(existing[[1L]])
      source <- if (startsWith(role, "user_")) {
        if (dirname(path) == rc_normalize(working_directory)) "working directory" else "home directory"
      } else "R installation"
    } else {
      path <- NA_character_
      source <- "no file found"
    }
    exists <- !is.na(path) && file.exists(path) && !dir.exists(path)
    data.frame(role = role, selector = variable, override = override, source = source,
               path = path, exists = exists,
               readable = exists && file.access(path, 4L) == 0L,
               disabled_by_flag = disabled, stringsAsFactors = FALSE)
  })
  list(selection = do.call(rbind, rows), candidates = candidates)
}

startup_status <- function(verbose = TRUE) {
  if (isTRUE(verbose)) message("Inspecting startup settings and testing pak in a separate R process ...")
  verbose <- rc_scalar_flag(verbose, "verbose")
  selectors <- c("R_PROFILE", "R_PROFILE_USER", "R_ENVIRON", "R_ENVIRON_USER")
  flags <- intersect(commandArgs(), c("--vanilla", "--no-init-file", "--no-site-file", "--no-environ"))
  current <- list(working_directory = getwd(), home = path.expand("~"),
                  environment = Sys.getenv(selectors, unset = NA_character_), flags = flags)
  observed <- getOption("rcommons.profile_state")
  recorded <- isTRUE(getOption("rcommons.profile_loaded")) && is.list(observed) &&
    all(c("working_directory", "home", "environment", "flags", "completed") %in% names(observed))
  context <- if (recorded) observed else current
  inferred <- rc_startup_selection(context$working_directory, context$home,
                                    context$environment, context$flags)
  config <- getOption("rcommons.config")
  active <- getOption("rcommons.active")
  project <- rc_project_root(current$working_directory)
  notes <- if (recorded) {
    if (isTRUE(observed$completed)) "The rcommons managed startup block ran successfully in this session."
    else "The rcommons managed startup block started but did not complete successfully."
  } else if (!is.null(config)) {
    "rcommons is configured, but no current-profile execution marker is available; an older profile or a manual startup() call may have configured it."
  } else {
    "No rcommons managed-profile execution has been recorded in this session."
  }
  user <- inferred$selection[inferred$selection$role == "user_profile", , drop = FALSE]
  home_profile <- file.path(context$home, ".Rprofile")
  if (user$source == "working directory" && file.exists(home_profile) &&
      !identical(user$path, rc_normalize(home_profile))) {
    notes <- c(notes, "The working-directory .Rprofile takes precedence over the home .Rprofile.")
  }
  if (!is.na(user$override)) {
    notes <- c(notes, "R_PROFILE_USER overrides normal working-directory/home profile discovery, including when it points to a missing file.")
  }
  if (is.null(active) && !is.null(config) && is.null(project)) {
    notes <- c(notes, "Configuration is loaded; no .Rproj file or .rcommons marker was found in the current directory or its ancestors, so no project library is active.")
  }
  if (any(inferred$selection$disabled_by_flag)) {
    notes <- c(notes, "Startup-suppression flags were found. Some graphical front ends handle command-line options differently; file selection alone does not prove execution.")
  }
  if (is.list(active) && isTRUE(active$legacy_layout)) {
    notes <- c(notes, "An existing legacy library layout is in use; no library was moved or renamed.")
  }
  list(
    r_version = R.version.string, r_home = R.home(),
    home = current$home, working_directory = current$working_directory,
    environment = current$environment, startup_flags = flags,
    inference_context = if (recorded) "recorded at managed-profile entry" else "current session (startup context was not recorded)",
    inference_note = "The selected paths are inferred from standard R startup rules and current files. R does not expose an authoritative list of executed profiles; a selected path is not proof it was read.",
    selection = inferred$selection, candidates = inferred$candidates,
    profile_observed = recorded,
    profile_completed = if (recorded) isTRUE(observed$completed) else NA,
    profile_working_directory = if (recorded) observed$working_directory else NULL,
    configured = !is.null(config), active_project = if (is.list(active)) active$project else NULL,
    project_found = project, startup_error = getOption("rcommons.startup_error"),
    bootstrap_library = Sys.getenv("RCOMMONS_BOOTSTRAP_LIBRARY", unset = NA_character_),
    configured_library_root = if (is.list(config)) config$library_root else NULL,
    library_root = if (is.list(active) && !is.null(active$library_root)) active$library_root
                   else if (is.list(config)) config$library_root else NULL,
    project_library = if (is.list(active)) active$project_library else NULL,
    runtime = if (is.list(config)) config$runtime else NULL,
    site_library = config$site_library,
    bioc_version = config$bioc_version,
    r_bioc_version = Sys.getenv("R_BIOC_VERSION", unset = NA_character_),
    template = getOption("rcommons.template"),
    template_root = rc_template_root(getOption("rcommons.template")),
    pak_worker = tryCatch(
      rc_subprocess("rc_load_pak", list(context_library = active$project_library), config),
      error = function(e) list(ok = FALSE, error = conditionMessage(e))),
    library_paths = .libPaths(),
    legacy_layout = if (is.list(active)) active$legacy_layout else NULL,
    notes = notes
  )
}

rc_profile_arguments <- function(config) {
  args <- attr(config, "rcommons.arguments", exact = TRUE)
  original <- attr(config, "rcommons.original", exact = TRUE)
  if (is.null(args) || is.null(original)) {
    stop("To preserve dynamic user defaults, generate the profile from commons_config() or a named list of its arguments.",
         call. = FALSE)
  }
  mapping <- c("cache", "library_root", "repos", "write_cache", "user",
               "link_method", "lock_timeout", "verify", "strict", "auto_init", "site_library",
                "git_prompt", "scan_dependencies", "project_guard", "base_project", "protected_paths",
                "bioc_version")
  for (field in mapping) {
    if (!identical(config[[field]], original[[field]])) {
      args[field] <- list(config[[field]])
    }
  }
  if (!identical(config$runtime, original$runtime)) {
    stop("Do not edit config$runtime directly; use commons_config(runtime_tag = ...).", call. = FALSE)
  }
  args
}

rc_profile_lines <- function(config, dynamic = NULL, policy_lines = NULL, after_startup = NULL) {
  args <- rc_profile_arguments(config)
  serialized <- if (!is.null(dynamic)) dynamic else paste(utils::capture.output(dput(args)), collapse = "\n")
  c(
    "# >>> rcommons managed startup >>>",
    "# This block works unchanged in .Rprofile and Rprofile.site.",
    "# Install rcommons in a startup-visible library, or set",
    "# RCOMMONS_BOOTSTRAP_LIBRARY for this R process/deployment.",
    "local({",
    paste0("  .rcommons_args <- ", serialized),
    "  .rcommons_observed <- list(working_directory = getwd(), home = path.expand(\"~\"),",
    "    environment = Sys.getenv(c(\"R_PROFILE\", \"R_PROFILE_USER\", \"R_ENVIRON\", \"R_ENVIRON_USER\"), unset = NA_character_),",
    "    flags = intersect(commandArgs(), c(\"--vanilla\", \"--no-init-file\", \"--no-site-file\", \"--no-environ\")),",
    "    completed = FALSE)",
    "  options(rcommons.profile_loaded = TRUE, rcommons.profile_state = .rcommons_observed)",
    "  tryCatch({",
    "    .rcommons_bootstrap <- Sys.getenv(\"RCOMMONS_BOOTSTRAP_LIBRARY\", unset = \"\")",
    "    if (!nzchar(.rcommons_bootstrap) && length(.rcommons_args$site_library) &&",
    "        file.exists(file.path(.rcommons_args$site_library, \"rcommons\", \"DESCRIPTION\")))",
    "      .rcommons_bootstrap <- .rcommons_args$site_library",
    "    .rcommons_ns <- tryCatch(",
    "      if (nzchar(.rcommons_bootstrap)) {",
    "        loadNamespace(\"rcommons\", lib.loc = .rcommons_bootstrap)",
    "      } else {",
    "        loadNamespace(\"rcommons\")",
    "      },",
    "      error = function(e) stop(paste0(",
    "        \"Cannot load the rcommons startup package. Install it in a startup-visible library or set RCOMMONS_BOOTSTRAP_LIBRARY. \",",
    "        conditionMessage(e)), call. = FALSE)",
    "    )",
    "    if (nzchar(.rcommons_bootstrap)) {",
    "      .rcommons_expected <- normalizePath(",
    "        file.path(.rcommons_bootstrap, \"rcommons\"), winslash = \"/\", mustWork = TRUE)",
    "      .rcommons_actual <- normalizePath(",
    "        getNamespaceInfo(.rcommons_ns, \"path\"), winslash = \"/\", mustWork = TRUE)",
    "      if (!identical(.rcommons_actual, .rcommons_expected)) {",
    "        stop(\"A different rcommons build is already loaded; restart R with the intended bootstrap library.\", call. = FALSE)",
    "      }",
    "    }",
    policy_lines,
    "    .rcommons_args$verbose <- FALSE",
    "    .rcommons_config <- do.call(get(\"commons_config\", .rcommons_ns), .rcommons_args)",
    "    get(\"rc_profile_startup\", .rcommons_ns)(.rcommons_config)",
    after_startup,
    "    .rcommons_observed$completed <- TRUE",
    "    options(rcommons.startup_error = NULL, rcommons.profile_state = .rcommons_observed)",
    "  }, error = function(e) {",
    "    .rcommons_message <- paste0(\"rcommons startup failed: \", conditionMessage(e),",
    "      \"\\nStart R --vanilla to repair the startup configuration or project library.\")",
    "    options(rcommons.startup_error = conditionMessage(e), rcommons.active = NULL)",
    "    if (!identical(.rcommons_args$strict, FALSE)) {",
    "      cat(.rcommons_message, \"\\n\", file = stderr())",
    "      base::quit(save = \"no\", status = 1L, runLast = FALSE)",
    "    }",
    "    .libPaths(.Library, include.site = FALSE)",
    "    warning(.rcommons_message, call. = FALSE, immediate. = TRUE)",
    "  })",
    "})",
    "# <<< rcommons managed startup <<<"
  )
}

rc_profile_read <- function(path) {
  size <- file.info(path)$size
  if (is.na(size)) stop("Cannot read startup profile: ", path, call. = FALSE)
  if (!size) return("")
  rawToChar(readBin(path, "raw", n = size))
}

rc_profile_region <- function(existing) {
  begin <- gregexpr("(?m)^# >>> rcommons managed startup >>>\\r?$",
                    existing, perl = TRUE)[[1L]]
  end <- gregexpr("(?m)^# <<< rcommons managed startup <<<\\r?$",
                  existing, perl = TRUE)[[1L]]
  nb <- if (begin[[1L]] < 0L) 0L else length(begin)
  ne <- if (end[[1L]] < 0L) 0L else length(end)
  if (nb == 0L && ne == 0L) return(NULL)
  if (nb != 1L || ne != 1L || begin[[1L]] >= end[[1L]]) {
    stop("The existing profile has incomplete or duplicate rcommons managed markers; it has not been changed.",
         call. = FALSE)
  }
  after_start <- end[[1L]] + attr(end, "match.length")[[1L]]
  if (substr(existing, after_start, after_start) == "\n") after_start <- after_start + 1L
  list(before = substr(existing, 1L, begin[[1L]] - 1L),
       block = substr(existing, begin[[1L]], after_start - 1L),
       after = substring(existing, after_start))
}

rc_profile_merge <- function(existing, block) {
  region <- rc_profile_region(existing)
  if (is.null(block)) {
    if (is.null(region)) return(existing)
    return(paste0(region$before, region$after))
  }
  newline <- if (grepl("\r\n", existing, fixed = TRUE)) "\r\n" else "\n"
  block <- gsub("\r?\n", newline, paste(block, collapse = "\n"))
  if (is.null(region)) {
    separator <- if (!nzchar(existing)) "" else if (endsWith(existing, "\n")) newline else paste0(newline, newline)
    return(paste0(existing, separator, block, newline))
  }
  paste0(region$before, block, newline, region$after)
}

write_profile <- function(path, config = NULL, overwrite = FALSE,
  verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  path <- rc_normalize(rc_scalar_text(path, "path"))
  config <- rc_config(config)
  overwrite <- rc_scalar_flag(overwrite, "overwrite")
  rc_profile_save(path, rc_profile_lines(config), overwrite, verbose)
}

rc_profile_save <- function(path, block, overwrite, verbose, validate = NULL,
                            source_text = NULL, source_path = NULL) {
  if (dir.exists(path)) stop("Profile path is a directory: ", path, call. = FALSE)
  exists <- file.exists(path)
  if (exists && !overwrite) {
    stop("The profile already exists. Use overwrite = TRUE to update only the rcommons managed block, preserving unrelated content.",
         call. = FALSE)
  }
  original <- if (exists) rc_profile_read(path) else ""
  if (!is.null(source_text) && !identical(source_text, rc_profile_read(source_path)))
    stop("Site profile changed while preparing the update. Retry.", call. = FALSE)
  if (!is.null(source_text) && exists &&
      !identical(rc_profile_merge(original, NULL), rc_profile_merge(source_text, NULL)))
    stop("Unmanaged profile content differs. Choose a new proposal path.", call. = FALSE)
  result <- rc_profile_merge(if (is.null(source_text)) original else source_text, block)
  if (identical(original, result)) {
    if (!is.null(validate)) validate(path)
    return(invisible(path))
  }
  parent <- dirname(path)
  if (!dir.exists(parent) &&
      !dir.create(parent, recursive = TRUE, showWarnings = FALSE) &&
      !dir.exists(parent)) {
    stop("Cannot create the profile directory: ", parent, call. = FALSE)
  }
  temporary <- tempfile(".rcommons-profile-", tmpdir = parent)
  on.exit(unlink(temporary), add = TRUE)
  writeBin(charToRaw(result), temporary)
  # A malformed original profile or serialized value must never replace a
  # working file. Parsing does not execute any user code.
  tryCatch(parse(file = temporary, keep.source = FALSE),
           error = function(e) stop("The proposed startup profile does not parse; the original has not been changed: ",
                                    conditionMessage(e), call. = FALSE))

  if (!is.null(validate)) validate(temporary)
  backup <- NULL
  if (exists) {
    if (!file.exists(path) || !identical(rc_profile_read(path), original)) {
      stop("The profile changed while the update was prepared; it has not been replaced.", call. = FALSE)
    }
    backup <- tempfile(paste0(basename(path), ".rcommons-backup-"), tmpdir = parent)
    if (!file.copy(path, backup, copy.mode = TRUE)) {
      stop("Cannot back up the existing profile; it has not been changed.", call. = FALSE)
    }
    if (!identical(.Platform$OS.type, "windows")) {
      Sys.chmod(temporary, mode = file.info(path)$mode)
    }
  }
  changed <- suppressWarnings(file.rename(temporary, path))
  if (!changed && exists) {
    # Windows may not replace an existing file with rename(). Keep a
    # recoverable original throughout the alternate replacement sequence.
    displaced <- tempfile(".rcommons-old-profile-", tmpdir = parent)
    if (!file.rename(path, displaced)) {
      stop("Cannot replace the profile; the original and its backup are intact.", call. = FALSE)
    }
    changed <- file.rename(temporary, path)
    if (!changed) {
      restored <- file.rename(displaced, path)
      if (!restored) {
        stop("Profile replacement failed. Restore the original from: ", backup,
             "; the displaced original is also at: ", displaced, call. = FALSE)
      }
      stop("Profile replacement failed; the original was restored.", call. = FALSE)
    }
    unlink(displaced)
  }
  if (!changed) stop("Cannot publish the generated profile: ", path, call. = FALSE)
  if (verbose) {
    if (!is.null(backup)) message("Original profile backed up at ",backup)
    message("Wrote managed startup block to ",path,". Restart R to use it.")
  }
  invisible(structure(path, backup = backup))
}

rc_profile_startup <- function(config) {
  if (!interactive() || isTRUE(getOption("rcommons.startup.quiet", FALSE)))
    return(startup(config, verbose = FALSE))

  # Show guard and library notices below the project summary.
  notices <- character()
  notify <- function(...) notices <<- c(notices, paste0(...))
  on.exit(for (notice in notices) message(notice))
  root <- startup(config, verbose = FALSE, notify = notify)
  rc_startup_banner(config, if (!is.null(root)) getOption("rcommons.active"))
  invisible(root)
}

rc_startup_banner <- function(config, active) {
  message("rcommons ", getNamespaceVersion("rcommons"))
  if (is.null(active)) {
    message("Open or create an RStudio project to activate a project library.")
  } else {
    n <- nrow(active$records)
    message(basename(active$project), ": ", n,
            if (n == 1L) " package" else " packages", " in the active project library.")
  }
  rc_startup_paths(config, active)
}

# Only shorten complete home-directory prefixes in the displayed paths.
rc_startup_path <- function(path, home = rc_normalize("~")) {
  prefix <- if (endsWith(home, "/")) home else paste0(home, "/")
  inside <- path != home & startsWith(path, prefix)
  if (any(inside)) path[inside] <- paste0("~/", substring(path[inside], nchar(prefix) + 1L))
  path[path == home] <- "~"
  path
}

rc_startup_paths <- function(config, active) {
  home <- rc_normalize("~")
  show <- function(label, value, path = TRUE) if (length(value)) {
    if (path) value <- rc_startup_path(value, home)
    message("  ", label, ": ", paste(value, collapse = ", "))
  }
  show("Project", active$project)
  show("Project library", active$project_library)
  if (is.null(active)) show("Project library root", config$library_root)
  show("Site library", config$site_library)
  show("System library", .Library)
  show("Cache", config$cache)
  show("Repositories", names(config$repos), path = FALSE)
  show("Bioconductor", config$bioc_version, path = FALSE)
  if (!length(config$write_cache)) message("  Cache access: read-only")
  else if (length(config$cache) > 1L) show("Writable cache", config$write_cache)
}
