# Configuration and project discovery deliberately use only base/recommended R.
# They run before a project library has been selected.

rc_scalar_flag <- function(x, name) {
  if (!is.logical(x) || length(x) != 1L || is.na(x)) {
    stop(name, " must be TRUE or FALSE.", call. = FALSE)
  }
  x
}

rc_scalar_text <- function(x, name) {
  if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(x)) {
    stop(name, " must be one non-empty character string.", call. = FALSE)
  }
  x
}

rc_md5_text <- function(text) {
  path <- tempfile("rcommons-key-")
  on.exit(unlink(path), add = TRUE)
  writeBin(charToRaw(enc2utf8(text)), path)
  unname(as.character(tools::md5sum(path)))
}

rc_safe_component <- function(x, fallback = "item", max_length = 64L) {
  value <- gsub("[^A-Za-z0-9._-]+", "-", enc2utf8(x))
  value <- gsub("^[. -]+|[. -]+$", "", value)
  if (!nzchar(value)) value <- fallback
  substr(value, 1L, max_length)
}

rc_user_key <- function(user) {
  clean <- rc_safe_component(user, "user", 40L)
  # Prefixing also avoids Windows device names such as CON or NUL.
  if (identical(clean, user)) return(paste0("u-", clean))
  paste0("u-", substr(clean, 1L, 20L), "-", rc_md5_text(user))
}

rc_normalize <- function(path, mustWork = FALSE) {
  rc_scalar_flag(mustWork, "mustWork")
  if (!is.character(path) || anyNA(path) || any(!nzchar(path))) {
    stop("Paths must be non-empty character strings without missing values.",
         call. = FALSE)
  }
  if (!length(path)) return(character())

  normalize_one <- function(value) {
    value <- path.expand(value)
    windows <- identical(.Platform$OS.type, "windows")
    if (windows) {
      value <- gsub("\\", "/", value, fixed = TRUE)
      if (grepl("^[A-Za-z]:($|[^/])", value)) {
        stop("Drive-relative paths are ambiguous; use an absolute path: ",
             value, call. = FALSE)
      }
      absolute <- grepl("^([A-Za-z]:/|//)", value)
      if (!absolute && startsWith(value, "/")) {
        wd <- gsub("\\", "/", getwd(), fixed = TRUE)
        if (!grepl("^[A-Za-z]:/", wd)) {
          stop("Use a complete drive or UNC path: ", value, call. = FALSE)
        }
        value <- paste0(substr(wd, 1L, 2L), value)
        absolute <- TRUE
      }
    } else {
      absolute <- startsWith(value, "/")
    }
    if (!absolute) value <- file.path(getwd(), value)

    if (mustWork) {
      return(normalizePath(value, winslash = "/", mustWork = TRUE))
    }

    # Resolve existing ancestors first, so paths below a symlinked workspace
    # receive the same identity even before their final directories exist.
    current <- value
    tail <- character()
    repeat {
      if (file.exists(current) || dir.exists(current)) break
      parent <- dirname(current)
      if (identical(parent, current)) break
      tail <- c(basename(current), tail)
      current <- parent
    }
    current <- normalizePath(current, winslash = "/", mustWork = FALSE)
    for (component in tail) {
      if (identical(component, ".") || !nzchar(component)) next
      if (identical(component, "..")) {
        current <- dirname(current)
      } else {
        current <- file.path(current, component)
      }
    }
    if (windows) current <- gsub("\\", "/", current, fixed = TRUE)
    # Existing paths get the filesystem's canonical spelling on Windows.
    normalizePath(current, winslash = "/", mustWork = FALSE)
  }
  unname(vapply(path, normalize_one, character(1)))
}

rc_os_tag <- function() {
  system <- unname(Sys.info()[["sysname"]])
  if (is.null(system) || is.na(system) || !nzchar(system)) system <- .Platform$OS.type
  if (identical(system, "Linux")) {
    release <- if (file.exists("/etc/os-release")) {
      tryCatch(readLines("/etc/os-release", warn = FALSE),
               error = function(e) character())
    } else character()
    get_release <- function(key) {
      value <- release[startsWith(release, paste0(key, "="))]
      if (!length(value)) return("")
      value <- substring(value[[1L]], nchar(key) + 2L)
      sub("['\"]$", "", sub("^['\"]", "", value))
    }
    id <- get_release("ID")
    version <- get_release("VERSION_ID")
    if (nzchar(id)) {
      return(paste(c("linux", id, version[nzchar(version)]), collapse = "-"))
    }
  }
  if (identical(system, "Darwin")) {
    major <- strsplit(unname(Sys.info()[["release"]]), ".", fixed = TRUE)[[1L]][1L]
    if (!is.na(major) && nzchar(major)) return(paste0("darwin-", major))
  }
  tolower(system)
}

rc_runtime <- function(runtime_tag = NULL) {
  minor <- strsplit(R.version$minor, ".", fixed = TRUE)[[1L]][1L]
  parts <- c(paste0("R-", R.version$major, ".", minor),
             R.version$platform, rc_os_tag())
  if (!is.null(runtime_tag)) {
    runtime_tag <- rc_scalar_text(runtime_tag, "runtime_tag")
    if (nchar(runtime_tag) > 64L || !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", runtime_tag)) {
      stop("runtime_tag must be at most 64 characters, contain only letters, digits, dots, underscores, or hyphens, and start with a letter or digit.",
           call. = FALSE)
    }
    parts <- c(parts, runtime_tag)
  }
  rc_safe_component(paste(parts, collapse = "-"), "runtime", 220L)
}

# Store the policy by R major.minor so a copied profile cannot silently
# apply a scalar pin to a different R series. Never consult a network map.
rc_bioc_policy <- function(x, series) {
  if (is.null(x)) return(NULL)
  valid <- function(v) is.character(v) && is.null(dim(v)) && length(v) > 0L &&
    !anyNA(v) && all(grepl("^[1-9][0-9]*[.](0|[1-9][0-9]*)$", v))
  if (!valid(x))
    stop("bioc_version must contain release strings such as \"3.24\".", call. = FALSE)
  if (length(x) == 1L && is.null(names(x))) names(x) <- series
  if (!valid(names(x)) || anyDuplicated(names(x)))
    stop("Name each bioc_version entry with a unique R major.minor such as \"4.6\".",
         call. = FALSE)
  x
}

# Resolve private paths in the running user's session, never at build time.
rc_user_path <- function(...) file.path(path.expand("~/.rcommons"), ...)

commons_config <- function(cache = NULL, library_root = NULL,
                           repos = NULL,
                           write_cache = NULL, user = NULL,
                           link_method = "auto", lock_timeout = 10000,
                           runtime_tag = NULL, verify = FALSE, strict = TRUE,
                           auto_init = TRUE, site_library = NULL,
                           git_prompt = TRUE, scan_dependencies = TRUE,
  verbose = TRUE,
  project_guard = c("off", "warn", "enforce"),
  base_project = "~/.rcommons/baseproject", protected_paths = character(),
  bioc_version = NULL) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  # Keep NULLs as NULLs: a saved startup profile must resolve these defaults
  # for the person running R, not the person who wrote the profile.
  if (!is.null(site_library)) {
    site_library <- rc_normalize(rc_scalar_text(site_library, "site_library"))
    if (!dir.exists(site_library) || file.access(site_library, 4L) != 0L)
      stop("site_library must be an existing readable library directory: ", site_library, call. = FALSE)
  }
  git_prompt <- rc_scalar_flag(git_prompt, "git_prompt")
  scan_dependencies <- rc_scalar_flag(scan_dependencies, "scan_dependencies")
  project_guard <- match.arg(project_guard)
  base_project <- rc_scalar_text(base_project, "base_project")
  paths <- c(base_project, protected_paths)
  if (!is.character(protected_paths) || anyNA(paths) ||
      any(!grepl("^(/|~/|[A-Za-z]:/)", paths)))
    stop("Use absolute or ~/ paths for base_project and protected_paths.")
  series <- as.character(getRversion()[1, 1:2])
  bioc_policy <- rc_bioc_policy(bioc_version, series)
  bioc_version <- if (series %in% names(bioc_policy)) bioc_policy[[series]]
  arguments <- list(cache = cache, library_root = library_root, repos = repos,
                    write_cache = write_cache, user = user,
                    link_method = link_method, lock_timeout = lock_timeout,
                    runtime_tag = runtime_tag, verify = verify, strict = strict,
                    auto_init = auto_init, site_library = site_library,
                    git_prompt = git_prompt, scan_dependencies = scan_dependencies,
                    project_guard = project_guard, base_project = base_project,
                    protected_paths = protected_paths, bioc_version = bioc_policy)

  if (is.null(cache)) cache <- rc_user_path("cache")
  cache <- unique(rc_normalize(cache))
  if (!is.null(arguments$cache)) arguments["cache"] <- list(cache)

  if (is.null(library_root)) {
    library_root <- rc_user_path("user_project")
  }
  library_root <- rc_normalize(rc_scalar_text(library_root, "library_root"))
  if (!is.null(arguments$library_root)) arguments["library_root"] <- list(library_root)

  if (is.null(user)) {
    candidates <- c(unname(Sys.info()[["user"]]), Sys.getenv("USERNAME"),
                    Sys.getenv("USER"))
    candidates <- candidates[!is.na(candidates) & nzchar(candidates)]
    if (!length(candidates)) stop("Cannot determine the operating-system user; supply user explicitly.", call. = FALSE)
    user <- candidates[[1L]]
  }
  user <- rc_scalar_text(user, "user")

  if (is.null(repos)) repos <- rc_default_repos()
  if (!is.character(repos) || anyNA(repos) || any(!nzchar(repos))) {
    stop("repos must be a character vector of repository URLs.", call. = FALSE)
  }
  if (length(repos)) {
    nms <- names(repos)
    if (is.null(nms)) nms <- rep("", length(repos))
    missing_names <- is.na(nms) | !nzchar(nms)
    nms[missing_names] <- paste0("repo", which(missing_names))
    if (anyDuplicated(nms)) stop("Repository names must be unique.", call. = FALSE)
    names(repos) <- nms
  }
  if (!is.null(arguments$repos)) arguments["repos"] <- list(repos)

  if (is.null(write_cache)) {
    write_cache <- if (length(cache)) cache[[1L]] else character()
  } else if (identical(write_cache, FALSE) || identical(write_cache, character())) {
    write_cache <- character()
  } else {
    write_cache <- rc_normalize(rc_scalar_text(write_cache, "write_cache"))
    if (!write_cache %in% cache) {
      stop("write_cache must be included among the configured cache roots.", call. = FALSE)
    }
    arguments["write_cache"] <- list(write_cache)
  }

  link_method <- match.arg(link_method, c("auto", "symlink", "junction", "copy"))
  if (!is.numeric(lock_timeout) || length(lock_timeout) != 1L ||
      is.na(lock_timeout) || !is.finite(lock_timeout) || lock_timeout < 0) {
    stop("lock_timeout must be a non-negative finite number of milliseconds.", call. = FALSE)
  }
  verify <- rc_scalar_flag(verify, "verify")
  strict <- rc_scalar_flag(strict, "strict")
  auto_init <- rc_scalar_flag(auto_init, "auto_init")
  runtime <- rc_runtime(runtime_tag)

  result <- list(cache = cache, write_cache = write_cache,
                 library_root = library_root, user = user,
                 user_key = rc_user_key(user), runtime = runtime,
                 repos = repos, link_method = link_method,
                 lock_timeout = lock_timeout, verify = verify,
                 strict = strict, auto_init = auto_init, site_library = site_library,
                    git_prompt = git_prompt, scan_dependencies = scan_dependencies,
                    project_guard = project_guard, base_project = base_project,
                    protected_paths = protected_paths, bioc_version = bioc_version)
  arguments$link_method <- link_method
  original <- result
  attr(result, "rcommons.arguments") <- arguments
  attr(result, "rcommons.original") <- original
  class(result) <- "rcommons_config"
  if (verbose) message("Configuration for ",result$user,". Project libraries under ",result$library_root,
                       ". Cache search order: ",paste(result$cache,collapse=", "),
                       ". Writable cache: ",if(length(result$write_cache)) result$write_cache else "none")
  result
}

rc_config <- function(config = NULL) {
  if (is.null(config)) config <- getOption("rcommons.config")
  if (is.null(config)) return(commons_config(verbose=FALSE))
  if (inherits(config, "rcommons_config")) {
    required <- c("cache", "write_cache", "library_root", "user", "user_key",
                  "runtime", "repos", "link_method", "lock_timeout", "verify",
                  "strict", "auto_init")
    if (!all(required %in% names(config))) {
      stop("Incomplete rcommons_config; supply a named configuration list.", call. = FALSE)
    }
    original <- attr(config, "rcommons.original", exact = TRUE)
    arguments <- attr(config, "rcommons.arguments", exact = TRUE)
    if (is.null(original) || is.null(arguments)) {
      stop("Supply a named configuration list.", call. = FALSE)
    }
    if (!identical(config$runtime, original$runtime) ||
        !identical(config$user_key, original$user_key)) {
      stop("Do not edit derived runtime or user_key fields; supply a named configuration list.", call. = FALSE)
    }
    fields <- c("cache", "library_root", "repos", "write_cache", "user",
                "link_method", "lock_timeout", "verify", "strict", "auto_init", "site_library",
                "git_prompt", "scan_dependencies", "project_guard", "base_project", "protected_paths",
                "bioc_version")
    changed <- fields[!vapply(fields, function(field)
      identical(config[[field]], original[[field]]), logical(1))]
    if (length(changed)) {
      for (field in changed) arguments[field] <- list(config[[field]])
      return(do.call(commons_config, c(arguments,list(verbose=FALSE))))
    }
    return(config)
  }
  if (!is.list(config) || is.null(names(config)) || any(!nzchar(names(config)))) {
    stop("config must be a named list of configuration settings.", call. = FALSE)
  }
  unknown <- setdiff(names(config), names(formals(commons_config)))
  if (length(unknown)) {
    stop("Unknown configuration argument(s): ", paste(unknown, collapse = ", "), call. = FALSE)
  }
  config$verbose <- FALSE
  do.call(commons_config, config)
}

rc_project_root <- function(path = getwd()) {
  current <- rc_normalize(rc_scalar_text(path, "path"))
  if (file.exists(current) && !dir.exists(current)) current <- dirname(current)
  repeat {
    marker <- file.path(current, ".rcommons")
    if (file.exists(marker) && !dir.exists(marker)) return(current)
    projects <- list.files(current, pattern = "[.]Rproj$", all.files = TRUE,
                           full.names = TRUE, ignore.case = TRUE)
    if (length(projects) && any(!dir.exists(projects))) return(current)
    parent <- dirname(current)
    if (identical(parent, current)) return(NULL)
    current <- parent
  }
}

rc_project_key <- function(path) {
  path <- rc_normalize(rc_scalar_text(path, "path"))
  name <- rc_safe_component(basename(path), "project", 24L)
  paste0("p-", name, "-", rc_md5_text(path))
}
