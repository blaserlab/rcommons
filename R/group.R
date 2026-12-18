# Group configuration is evaluated in the reader's process. Never serialize
# the administrator's identity, private paths or installation permissions.
rc_group_dir <- function(root, create = FALSE) {
  if (.Platform$OS.type != "unix") stop("Group installations require Unix.")
  root <- rc_normalize(rc_scalar_text(root, "root"))
  for (p in file.path(root, c("", "config", "bootstrap", "tools", "cache", "admin", "logs"))) {
    p <- sub("/$", "", p)
    if (create && !dir.exists(p)) dir.create(p, recursive = TRUE, mode = "2750")
    if (!dir.exists(p) || isTRUE(nzchar(Sys.readlink(p), keepNA = TRUE)) ||
        bitwAnd(as.integer(file.info(p)$mode), 18L) != 0L)
      stop("Expected a protected directory without group or other write access: ", p)
  }
  root
}

rc_group_version <- function() paste0("R-", getRversion()[1, 1:2])

rc_group_loader <- function(root, join = FALSE) {
  c("local({",
    paste0("  root <- ", encodeString(root, quote = '"')),
    '  lib <- file.path(root, "tools", paste0("R-", getRversion()[1, 1:2]))',
    '  if (!file.exists(file.path(lib, "rcommons", "DESCRIPTION")))',
    '    stop("No group tools for this R version at ", lib)',
    '  .libPaths(c(lib, .libPaths()))',
    '  ns <- loadNamespace("rcommons", lib.loc = lib)',
    '  if (!identical(normalizePath(getNamespaceInfo(ns, "path")),',
    '                 normalizePath(file.path(lib, "rcommons"))))',
    '    stop("Another rcommons is loaded. Restart in a clean R session.")',
    if (join) '  rcommons::join_group(root)' else
      '  sys.source(file.path(root, "config", paste0(basename(lib), ".R")), envir = environment())',
    "})")
}

rc_group_file <- function(path, lines, overwrite) {
  if (file.exists(path)) {
    if (identical(readLines(path, warn = FALSE), lines)) return(invisible(path))
    if (!overwrite) stop("Existing group file differs: ", path, ". Review before using overwrite = TRUE.")
  }
  tmp <- tempfile(tmpdir = dirname(path))
  on.exit(unlink(tmp))
  writeLines(lines, tmp)
  parse(file = tmp)
  if (!Sys.chmod(tmp, "0640") || !file.rename(tmp, path)) stop("Cannot publish ", path)
  invisible(path)
}

setup_group <- function(root, personal_cache = NULL, repos = NULL, overwrite = FALSE, verbose = FALSE,
                        cache_policy = c("hybrid", "shared", "readonly"), publishers = character(),
  project_guard = c("off", "warn", "enforce"),
  base_project = "~/workspace/baseproject", protected_paths = character(), template = NULL) {
  if (!is.null(template)) rc_template_spec(template)
  rc_scalar_flag(verbose, "verbose")
  if (!is.null(personal_cache)) {
    rc_scalar_flag(personal_cache, "personal_cache")
    if (!missing(cache_policy)) stop("Specify only one of cache_policy and personal_cache.")
    cache_policy <- if (personal_cache) "hybrid" else "readonly"
  }
  cache_policy <- match.arg(cache_policy)
  rc_policy(cache_policy, publishers)
  rc_scalar_flag(overwrite, "overwrite")
  root <- rc_group_dir(root, TRUE)
  lib <- file.path(root, "tools", rc_group_version())
  if (!dir.exists(lib) || bitwAnd(as.integer(file.info(lib)$mode), 18L) != 0L ||
      normalizePath(lib) != lib) stop("Prepare a protected tools library at ", lib)
  for (pkg in c("rcommons", "digest", "fs", "filelock", "pak", "rstudioapi"))
    if (!length(find.package(pkg, lib.loc = lib, quiet = TRUE)))
      stop("Install ", pkg, " in ", lib)
  if (utils::packageVersion("pak", lib.loc = lib) < "0.11.2" ||
      utils::packageVersion("rstudioapi", lib.loc = lib) < "0.13")
    stop("Group tools require pak >= 0.11.2 and rstudioapi >= 0.13.")
  cfg <- commons_config(site_library = lib, cache = file.path(root, "cache"),
                        write_cache = FALSE, repos = repos, verbose = FALSE,
                        project_guard = match.arg(project_guard), base_project = base_project,
                        protected_paths = unique(c(root, protected_paths)))
  arg <- paste(utils::capture.output(dput(rc_profile_arguments(cfg))), collapse = "\n")
  lines <- c('options(rcommons.group = root)',
    paste0("policy <- ", arg),
    paste0("options(rcommons.template = ",if (is.null(template)) "NULL" else encodeString(template,quote='"'),
           ", rcommons.group_template = ",if (is.null(template)) "NULL" else encodeString(template,quote='"'),")"),
    'home <- path.expand("~/.rcommons")',
    'private <- file.path(home, "cache")',
    'policy$library_root <- file.path(home, "u_p")',
    paste0('default_policy <- "', cache_policy, '"'),
    paste0('publishers <- ', paste(utils::capture.output(dput(unname(publishers))), collapse = "\n")),
    'effective <- get("rc_policy", ns)(default_policy, publishers)',
    'options(rcommons.group_policy = effective, rcommons.group_default = default_policy)',
    'if (effective == "hybrid") {',
    '  policy$cache <- c(policy$cache, private)',
    '  policy$write_cache <- private',
    '} else if (effective == "shared") {',
    '  policy$write_cache <- policy$cache[[1L]]',
    '  policy$lock_timeout <- 120000',
    '  if (!get("rc_can_publish", ns)(policy$write_cache, get("commons_config", ns)(verbose=FALSE)$runtime))',
    '    stop("Shared publication unavailable. Ask the group owner to check permissions.")',
    '}',
    'for (p in c(home, policy$library_root, if (effective == "hybrid") private)) {',
    '  if (!dir.exists(p) && !dir.create(p, mode = "0700") && !dir.exists(p)) stop("Cannot create ", p)',
    '  if (file.access(p, 3L) != 0L) stop("Cannot write ", p)',
    '}',
    rc_profile_lines(cfg, "policy"))
  rc_group_file(file.path(root, "config", paste0(rc_group_version(), ".R")),
                unlist(strsplit(lines, "\n", fixed = TRUE)), overwrite)
  rc_group_file(file.path(root, "config", "Rprofile.R"), rc_group_loader(root), overwrite)
  rc_group_file(file.path(root, "bootstrap", "setup_user.R"), rc_group_loader(root, TRUE), overwrite)
  if (verbose) message("Configured group at ", root)
  invisible(cfg)
}

rc_group_home <- function() {
  p <- path.expand("~/.Rprofile")
  if (isTRUE(nzchar(Sys.readlink(p), keepNA = TRUE)) || dir.exists(p))
    stop("Refusing to edit a linked profile or directory.")
  p
}

rc_group_probe <- function(path) {
  script <- tempfile(fileext = ".R")
  on.exit(unlink(script))
  writeLines(c('setwd(tempdir())',
    'sys.source(commandArgs(TRUE)[1L], envir = globalenv())',
    'stopifnot(isTRUE(getOption("rcommons.profile_state")$completed),',
    '          !is.null(getOption("rcommons.group")),',
    '          isTRUE(rcommons::startup_status(verbose = FALSE)$pak_worker$ok))',
    'cat("GROUP_PROBE_OK\\n")'), script)
  out <- system2(file.path(R.home("bin"), "Rscript"),
                 c("--vanilla", shQuote(script), shQuote(path)), stdout = TRUE, stderr = TRUE)
  if (!is.null(attr(out, "status")) || !"GROUP_PROBE_OK" %in% out)
    stop("Group startup test failed. Profile unchanged.\n", paste(out, collapse = "\n"))
}

join_group <- function(root, verbose = FALSE) {
  rc_scalar_flag(verbose, "verbose")
  root <- rc_group_dir(root)
  p <- rc_group_home()
  sel <- Sys.getenv("R_PROFILE_USER")
  if (nzchar(sel) && rc_normalize(sel) != rc_normalize(p)) stop("R_PROFILE_USER selects another profile.")
  target <- file.path(root, "config", "Rprofile.R")
  block <- c("# >>> rcommons managed startup >>>", "# rcommons group membership",
             paste0("sys.source(", encodeString(target, quote = '"'),
                    ", envir = new.env(parent = globalenv()))"),
             "# <<< rcommons managed startup <<<")
  if (file.exists(p)) {
    old <- rc_profile_read(p)
    if (grepl("# >>> rcommons managed startup >>>", old, fixed = TRUE) &&
        !identical(rc_profile_merge(old, block), old))
      stop("Another managed profile exists. Back it up and remove its managed block first.")
  }
  result <- rc_profile_save(p, block, TRUE, TRUE, rc_group_probe)
  if (verbose) message("Group startup configured in ", p)
  invisible(result)
}

leave_group <- function(verbose = FALSE) {
  rc_scalar_flag(verbose, "verbose")
  p <- rc_group_home()
  if (!file.exists(p)) return(invisible(FALSE))
  lines <- readLines(p, warn = FALSE)
  i <- which(lines == "# >>> rcommons managed startup >>>")
  if (length(i) != 1L || !identical(lines[i + 1L], "# rcommons group membership"))
    stop("No unique group block. Profile unchanged.")
  result <- rc_profile_save(p, NULL, TRUE, TRUE)
  if (verbose) message("Removed group startup from ", p)
  invisible(result)
}

group_status <- function(verbose = FALSE) {
  rc_scalar_flag(verbose, "verbose")
  root <- getOption("rcommons.group")
  if (verbose) message(if (is.null(root)) "No active group" else paste("Group root", root))
  if (is.null(root)) return(list(active = FALSE))
  cfg <- getOption("rcommons.config")
  shared <- file.path(root, "cache")
  list(active = isTRUE(getOption("rcommons.profile_state")$completed),
       root = root, tools = cfg$site_library, shared_cache = shared,
       shared_readable = file.access(shared, 5L) == 0L,
       publisher_access = rc_can_publish(shared, cfg$runtime),
       cache_policy = if (!length(cfg$write_cache)) "readonly" else
         if (identical(cfg$write_cache, shared)) "shared" else "hybrid",
       default_policy = getOption("rcommons.group_default", NULL),
       project_guard = cfg$project_guard, base_project = path.expand(cfg$base_project),
       protected_paths = cfg$protected_paths, template = getOption("rcommons.group_template"),
       guard_active = rc_guard_mode(cfg) != "off" && "rcommons.branch" %in% getTaskCallbackNames(),
       personal_cache = path.expand("~/.rcommons/cache"),
       write_cache = cfg$write_cache, library_root = cfg$library_root,
       runtime = cfg$runtime, startup_error = getOption("rcommons.startup_error"))
}
