# Interactive guardrails apply between top-level console tasks. They cannot
# intercept filesystem operations inside an expression or another process.
rc_guard_mode <- function(config) {
  if (!interactive() || rc_worker() || is.null(config$project_guard)) "off"
  else config$project_guard
}

rc_protected <- function(path, config) {
  path <- rc_normalize(path)
  home <- rc_normalize("~")
  exact <- c(home, rc_normalize("~/workspace"), dirname(rc_normalize(config$base_project)))
  trees <- rc_normalize(c("~/.rcommons", config$cache, config$library_root,
                          config$site_library, config$protected_paths))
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

rc_guard_start <- function(root, config) {
  if (!is.null(root) && !rc_protected(root, config) && !rc_protected(getwd(), config))
    return(root)
  if (config$project_guard == "warn") {
    message("WARNING: OUTSIDE PROJECT. Open an RStudio project before working.")
    rc_prompt(NULL, FALSE)
    return(NULL)
  }
  base <- rc_normalize(config$base_project)
  rc_check_destination(base, config)
  if (dir.exists(base) && !identical(rc_project_root(base), base) &&
      (file.access(base, 4L) != 0L || length(list.files(base, all.files=TRUE, no..=TRUE))))
    stop("Base project directory contains unrelated files: ", base)
  message("Outside a project. Starting in ", base)
  if (!dir.exists(base) && !dir.create(base, recursive=TRUE, mode="0700") && !dir.exists(base))
    stop("Cannot create base project: ", base)
  setwd(base)
  base
}

rc_guard_tick <- function(config, project) {
  here <- getwd()
  if (!is.null(here) && !is.null(project) && !rc_protected(here, config) &&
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
  message("Returned to ", project, ". Use Open Project or rcommons::activate() to switch projects.")
  FALSE
}
