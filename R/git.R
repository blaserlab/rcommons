# Interactive project navigation. Only explicit init/clone may set up Git.
rc_command <- function(exe, args) {
  path <- Sys.which(exe)
  if (!nzchar(path)) stop("Cannot find ", exe, " on PATH.", call. = FALSE)
  err <- tempfile()
  on.exit(unlink(err), add = TRUE)
  out <- suppressWarnings(system2(path, shQuote(args), stdout = TRUE, stderr = err))
  if (!is.null(attr(out, "status")))
    stop(exe, " failed. ", paste(readLines(err, warn = FALSE), collapse = "\n"), call. = FALSE)
  out
}

rc_git <- function(project, ...) rc_command("git", c("-C", project, ...))

rc_git_head <- function(directory) {
  repeat {
    marker <- file.path(directory, ".git")
    if (dir.exists(marker)) return(file.path(marker, "HEAD"))
    if (file.exists(marker)) {
      line <- readLines(marker, n = 1L, warn = FALSE)
      if (!length(line) || !startsWith(line, "gitdir: ")) return(NULL)
      path <- substring(line, 9L)
      if (!grepl("^(/|[A-Za-z]:[/\\\\])", path)) path <- file.path(directory, path)
      return(file.path(path, "HEAD"))
    }
    parent <- dirname(directory)
    if (identical(directory, parent)) return(NULL)
    directory <- parent
  }
}

rc_git_setup <- function(project, github, private, independent=FALSE) {
  if (!nzchar(Sys.which("git")) && identical(github, FALSE)) {
    warning("Git is unavailable. Continuing with a local R project.", call. = FALSE)
    return(invisible(NULL))
  }
  if (independent || is.null(rc_git_head(project))) {
    if (file.exists(file.path(project, ".git")))
      stop("Unrecognized .git entry in ", project, call. = FALSE)
    if (independent) rc_git(project, "-c","init.defaultBranch=main","init","--quiet") else rc_git(project, "init", "--quiet")
  }
  ignore <- file.path(project, ".gitignore")
  if (isTRUE(nzchar(Sys.readlink(ignore), keepNA = TRUE)) || dir.exists(ignore))
    stop("Refusing to edit a linked or non-file .gitignore.", call. = FALSE)
  patterns <- c(".Rproj.user/", ".Rhistory", ".RData", ".Renviron",
    "/library_catalogs/*/*/manifest.rds", "/library_catalogs/*/.*.catalog.lock",
    "/library_catalogs/*/.rcommons-catalog-*/", "/library_catalogs/.rcommons-*")
  old <- if (file.exists(ignore)) readLines(ignore, warn = FALSE) else character()
  add <- setdiff(patterns, old)
  if (length(add)) cat(if (length(old)) "\n" else "", "# rcommons\n",
                       paste(add, collapse = "\n"), "\n", file = ignore, append = TRUE, sep = "")
  if (!identical(github, FALSE)) {
    name <- if (isTRUE(github)) basename(project) else rc_scalar_text(github, "github")
    if (!grepl("^([a-zA-Z0-9][a-zA-Z0-9-]*/)?[a-zA-Z0-9_.][a-zA-Z0-9_.-]*$", name))
      stop("Provide a GitHub repository name or owner/name.", call. = FALSE)
    top <- rc_git(project, "rev-parse", "--show-toplevel")
    if (!identical(rc_normalize(top), project)) stop("Cannot create a GitHub remote for a nested project.", call. = FALSE)
    if ("origin" %in% rc_git(project, "remote")) stop("An origin remote already exists.", call. = FALSE)
    rc_command("gh", c("repo", "create", name, if (private) "--private" else "--public",
                       "--source", project, "--remote", "origin"))
  }
  invisible(NULL)
}

clone <- function(repo, project = NULL, config = NULL, activate = interactive(),
                  open = activate, packages = NULL,
  verbose = getOption("rcommons.verbose", interactive())) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  repo <- rc_scalar_text(repo, "repo")
  if (is.null(project)) project <- sub("[.]git$", "", basename(repo))
  project <- rc_normalize(rc_scalar_text(project, "project"))
  rc_check_destination(project, rc_config(config))
  if (file.exists(project)) stop("Clone destination already exists: ", project, call. = FALSE)
  if (dir.exists(repo)) repo <- rc_normalize(repo)
  else if (grepl("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", repo)) repo <- paste0("https://github.com/", repo)
  if (verbose) message("Cloning into ",project)
  rc_command("git", c("clone", "--", repo, project))
  init(project, packages = packages, config = config, activate = activate, open = open, verbose = verbose)
}

rc_branch <- function(head) {
  if (!length(head) || !file.exists(head)) return(NULL)
  line <- readLines(head, n = 1L, warn = FALSE)
  if (!length(line)) return(NULL)
  if (startsWith(line, "ref: refs/heads/")) return(substring(line, 17L))
  if (grepl("^[0-9a-f]{40,64}$", line)) return(substr(line, 1L, 8L))
  NULL
}

rc_prompt_update <- function() {
  here <- getwd()
  guarded <- .rc_state$guarded
  if (!identical(here, .rc_state$cwd) || isTRUE(.rc_state$outside)) {
    if (guarded) {
      .rc_state$outside <- rc_guard_tick(.rc_state$config, .rc_state$project)
      here <- getwd()
    }
    .rc_state$cwd <- here
    .rc_state$head <- if (.rc_state$git && length(here)) rc_git_head(here)
  }
  branch <- tryCatch(suppressWarnings(rc_branch(.rc_state$head)), error = function(e) NULL)
  next_prompt <- if (is.null(branch)) .rc_state$original else paste0("[ ", branch, " ] ", .rc_state$original)
  if (guarded) {
    label <- if (isTRUE(.rc_state$outside)) "WARNING: OUTSIDE PROJECT" else
      paste(c(basename(.rc_state$project), branch), collapse = " | ")
    next_prompt <- paste0("[ ", label, " ] ", .rc_state$original)
  }
  if (!identical(getOption("prompt"), next_prompt)) options(prompt = next_prompt)
  .rc_state$last_prompt <- next_prompt
  TRUE
}

rc_prompt_stop <- function() {
  if (isTRUE(.rc_state$callback)) {
    removeTaskCallback("rcommons.branch")
    if (identical(getOption("prompt"), .rc_state$last_prompt)) options(prompt = .rc_state$original)
    .rc_state$callback <- FALSE
  }
  invisible(NULL)
}

rc_prompt <- function(project, enabled) {
  if (!interactive() || rc_worker()) return(invisible(NULL))
  rc_prompt_stop()
  .rc_state$config <- getOption("rcommons.config")
  .rc_state$guarded <- rc_guard_mode(.rc_state$config) != "off"
  .rc_state$project <- project
  .rc_state$outside <- FALSE
  .rc_state$git <- isTRUE(enabled)
  if (!.rc_state$git && !.rc_state$guarded) return(invisible(NULL))
  .rc_state$original <- getOption("prompt")
  .rc_state$cwd <- FALSE
  .rc_state$head <- NULL
  rc_prompt_update()
  addTaskCallback(function(expr, value, ok, visible) {
    tryCatch(rc_prompt_update(), error = function(e) {
      if (.rc_state$guarded) {
        options(prompt = "[ WARNING: OUTSIDE PROJECT ] > ")
        message("Project guard: ", conditionMessage(e))
      }
      TRUE
    })
  }, name = "rcommons.branch")
  .rc_state$callback <- TRUE
  invisible(NULL)
}

.onUnload <- function(libpath) rc_prompt_stop()
