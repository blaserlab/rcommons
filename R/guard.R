# Interactive guardrails apply between top-level console tasks. They cannot
# intercept filesystem operations inside an expression or another process.
rc_guard_mode <- function(config) {
  if (!interactive() || rc_worker() || is.null(config$project_guard)) "off"
  else config$project_guard
}

rc_protected <- function(path, config, working_directory = FALSE) {
  path <- rc_normalize(path)
  home <- rc_normalize("~")
  base <- rc_normalize(config$base_project)
  exact <- c(home, rc_normalize("~/workspace"), dirname(base))
  private <- rc_normalize("~/.rcommons")
  # Only the fallback may be a project root here. Its ordinary working
  # subdirectories are valid, but never exempt other protected trees.
  fallback <- identical(base, file.path(private, "baseproject")) &&
    (identical(path, base) || (working_directory && startsWith(path, paste0(base, "/"))))
  trees <- rc_normalize(c(config$cache, config$library_root,
                          config$site_library, config$protected_paths))
  if (!fallback) trees <- c(private, trees)
  dirname(path) == path || path %in% exact ||
    any(path == trees | startsWith(path, paste0(trees, "/")) |
        startsWith(trees, paste0(path, "/")))
}

rc_check_destination <- function(path, config) {
  if (is.null(config$project_guard) || config$project_guard == "off") return(invisible(NULL))
  if (rc_protected(path, config)) {
    msg <- paste("Protected project destination:", path)
    if (config$project_guard == "enforce") stop(msg, call. = FALSE)
    warning(msg, call. = FALSE)
  }
}

rc_guard_start <- function(root, config, notify = message) {
  if (!is.null(root) && !rc_protected(root, config) && !rc_protected(getwd(), config, working_directory = TRUE))
    return(root)
  if (config$project_guard == "warn") {
    notify("WARNING: OUTSIDE PROJECT. Open an RStudio project before working.")
    rc_prompt(NULL, FALSE)
    return(NULL)
  }
  if (identical(config$base_project, "~/.rcommons/baseproject") &&
      isTRUE(nzchar(Sys.readlink(path.expand(config$base_project)), keepNA = TRUE)))
    stop("The default base project must not be a symbolic link.")
  base <- rc_normalize(config$base_project)
  rc_check_destination(base, config)
  if (dir.exists(base) && !identical(rc_project_root(base), base) &&
      (file.access(base, 4L) != 0L || length(list.files(base, all.files=TRUE, no..=TRUE))))
    stop("Base project directory contains unrelated files: ", base)
  notify("Outside a project. Starting in ", rc_startup_path(base))
  if (!dir.exists(base) && !dir.create(base, recursive=TRUE, mode="0700") && !dir.exists(base))
    stop("Cannot create base project: ", base)
  setwd(base)
  base
}

rc_guard_tick <- function(config, project) {
  here <- getwd()
  if (!is.null(here) && !is.null(project) && !rc_protected(here, config, working_directory = TRUE) &&
      identical(rc_project_root(here), project)) return(FALSE)
  if (config$project_guard == "warn" || is.null(project)) {
    if (!is.null(here) && identical(here, .rc_state$cwd)) return(TRUE)
    message("WARNING: OUTSIDE PROJECT. Open the intended project before continuing.")
    return(TRUE)
  }
  if (!dir.exists(project) || rc_protected(project, config) ||
      !identical(rc_project_root(project), project))
    stop("Active project unavailable. Restart in a valid project.")
  setwd(project)
  message("Returned to ", project, ". Open the other project in a fresh R session to switch projects.")
  FALSE
}
