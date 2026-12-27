test_that("configuration is explicit, side-effect free, and preserves defaults", {
  root <- tempfile("rc-config-")
  config <- commons_config(cache = file.path(root, "cache"),
                           library_root = file.path(root, "state"), user = "tester")
  expect_s3_class(config, "rcommons_config")
  expect_false(dir.exists(root))
  expect_identical(config$write_cache, config$cache[[1L]])
  expect_match(config$runtime, "^R-[0-9]+[.][0-9]+-")
  expect_match(config$runtime, R.version$platform, fixed = TRUE)
  expect_length(commons_config(write_cache = FALSE)$write_cache, 0L)
  expect_error(commons_config(lock_timeout = -1), "lock_timeout")
  expect_error(commons_config(strict = NA), "strict")
  expect_error(commons_config(runtime_tag = "../foreign"), "runtime_tag")
  expect_error(commons_config(cache = file.path(root, "read"),
                              write_cache = file.path(root, "write")), "included")
  args <- rc_test_ns("rc_profile_arguments")(commons_config())
  expect_null(args$cache)
  expect_null(args$library_root)
  expect_null(args$repos)
  expect_null(args$user)
  expect_null(args$runtime_tag)
  expect_identical(basename(commons_config()$library_root), "user_project")
  expect_identical(basename(config$library_root), "state")

  config$repos <- c(TEST = "file:///a-local-test-repository")
  revised <- rc_test_ns("rc_config")(config)
  expect_identical(revised$repos, config$repos)
  expect_null(rc_test_ns("rc_profile_arguments")(revised)$runtime_tag)
  config$runtime <- "some-other-runtime"
  expect_error(rc_test_ns("rc_config")(config), "derived runtime")
})

test_that("project identity includes the canonical path and discovery walks parents", {
  root <- tempfile("rc-roots-")
  first <- file.path(root, "a", "analysis")
  second <- file.path(root, "b", "analysis")
  child <- file.path(first, "R", "nested")
  dir.create(child, recursive = TRUE)
  dir.create(second, recursive = TRUE)
  writeLines("Version: 1.0", file.path(first, "analysis.Rproj"))
  writeLines("Format: rcommons-1", file.path(second, ".rcommons"))
  key <- rc_test_ns("rc_project_key")
  discover <- rc_test_ns("rc_project_root")
  normalize <- rc_test_ns("rc_normalize")
  expect_false(identical(key(first), key(second)))
  expect_identical(key(first), key(file.path(first, ".")))
  expect_identical(discover(child), normalize(first))
  expect_identical(discover(file.path(second, ".rcommons")), normalize(second))
  expect_null(discover(root))
  false_marker <- file.path(root, "false-marker")
  dir.create(false_marker)
  writeLines("not a project", file.path(false_marker, "example.Rproj.backup"))
  expect_null(discover(false_marker))
  expect_identical(normalize(file.path(root, "new", "..", "newer")),
                   file.path(normalize(root), "newer"))
  expect_false(dir.exists(file.path(root, "new")))
})

test_that("profile updates preserve unrelated code and require an explicit overwrite", {
  root <- tempfile("rc-profile-")
  dir.create(root)
  path <- file.path(root, "user-profile.R")
  original <- "# user's setting\r\noptions(width = 91)\r\n"
  writeBin(charToRaw(original), path)
  config <- commons_config(cache = file.path(root, "cache"),
                           library_root = file.path(root, "state"), user = "tester")
  expect_error(write_profile(path, config), "overwrite = TRUE")
  expect_identical(rc_test_ns("rc_profile_read")(path), original)
  written <- write_profile(path, config, overwrite = TRUE)
  expect_true(file.exists(attr(written, "backup")))
  expect_identical(rc_test_ns("rc_profile_read")(attr(written, "backup")), original)
  first <- rc_test_ns("rc_profile_read")(path)
  expect_true(startsWith(first, original))
  writeBin(charToRaw(paste0(first, "# after the managed block\r\noptions(digits = 8)\r\n")), path)
  config$repos <- c(TEST = "file:///new-local-repository")
  write_profile(path, config, overwrite = TRUE)
  second <- rc_test_ns("rc_profile_read")(path)
  expect_true(startsWith(second, original))
  expect_true(endsWith(second, "# after the managed block\r\noptions(digits = 8)\r\n"))
  expect_equal(sum(grepl("# >>> rcommons managed startup >>>", readLines(path), fixed = TRUE)), 1L)
  expect_match(second, "file:///new-local-repository", fixed = TRUE)
  expect_silent(parse(path))
  expect_false(dir.exists(config$cache))
  expect_false(dir.exists(config$library_root))
})

test_that("profile writing fails safely on malformed input", {
  root <- tempfile("rc-profile-bad-")
  dir.create(root)
  path <- file.path(root, "profile.R")
  writeLines(c("options(width=90)", "# >>> rcommons managed startup >>>"), path)
  before <- readBin(path, "raw", n = file.info(path)$size)
  expect_error(write_profile(path, overwrite = TRUE), "managed markers")
  expect_identical(readBin(path, "raw", n = file.info(path)$size), before)
  writeLines("not valid R ! ! !", path)
  before <- readBin(path, "raw", n = file.info(path)$size)
  expect_error(write_profile(path, overwrite = TRUE), "does not parse")
  expect_identical(readBin(path, "raw", n = file.info(path)$size), before)
})

test_that("serialized user defaults do not contain the creator's home or identity", {
  path <- tempfile("rc-default-profile-", fileext = ".R")
  defaults <- commons_config()
  write_profile(path, defaults)
  text <- paste(readLines(path), collapse = "\n")
  expect_match(text, "cache = NULL", fixed = TRUE)
  expect_match(text, "library_root = NULL", fixed = TRUE)
  expect_match(text, "repos = NULL", fixed = TRUE)
  expect_match(text, "user = NULL", fixed = TRUE)
  expect_false(grepl(defaults$library_root, text, fixed = TRUE))
  expect_false(grepl(defaults$cache[[1L]], text, fixed = TRUE))
  expect_false(grepl(".Renviron", text, fixed = TRUE))
  expect_false(grepl("install.packages", text, fixed = TRUE))
})

test_that("startup outside a project changes policy without changing libraries or files", {
  root <- tempfile("rc-outside-")
  dir.create(root)
  config <- commons_config(cache = file.path(root, "cache"),
                           library_root = file.path(root, "state"),
                           repos = c(TEST = "file:///missing-offline-repo"))
  old_libs <- .libPaths()
  old_options <- options("repos", "rcommons.config", "rcommons.active")
  on.exit({ .libPaths(old_libs); options(old_options) }, add = TRUE)
  before <- list.files(root, all.files = TRUE, recursive = TRUE)
  expect_null(startup(config, project = root))
  expect_identical(.libPaths(), old_libs)
  expect_identical(getOption("repos"), config$repos)
  expect_identical(list.files(root, all.files = TRUE, recursive = TRUE), before)
  expect_identical(rc_test_ns("rc_config")()$cache, config$cache)
})

# These tests execute the installed package through Rscript's real startup
# mechanism. They intentionally do not use pkgload as a substitute for a build.
rc_startup_candidate <- function() {
  path <- getNamespaceInfo(asNamespace("rcommons"), "path")
  if (!file.exists(file.path(path, "Meta", "package.rds"))) {
    skip("Fresh-process startup tests require an installed candidate package")
  }
  normalizePath(path, winslash = "/", mustWork = TRUE)
}

rc_profile_test_env <- function(profile, run_dir, scope = "user", extra_env = character()) {
  candidate <- rc_startup_candidate()
  empty <- file.path(run_dir, "empty")
  file.create(empty)
  env <- Sys.getenv()
  overrides <- c(R_ENVIRON = empty, R_ENVIRON_USER = empty,
                  R_PROFILE = if (scope == "site") profile else empty,
                  R_PROFILE_USER = if (scope == "user") profile else if (scope == "discovery") NA_character_ else empty,
                  R_CHECK_ENVIRON = empty, R_BUILD_ENVIRON = empty,
                  RCOMMONS_BOOTSTRAP_LIBRARY = dirname(candidate),
                  R_LIBS = paste(unique(c(dirname(candidate), .libPaths())),
                                  collapse = .Platform$path.sep),
                  R_USER_DATA_DIR = file.path(run_dir, "user-data"),
                  R_USER_CACHE_DIR = file.path(run_dir, "user-cache"))
  env[names(overrides)] <- overrides
  if (length(extra_env)) env[names(extra_env)] <- extra_env
  # This is the complete child environment. Removing a name genuinely unsets
  # it; an empty string would suppress normal profile discovery on Unix.
  env[!is.na(env)]
}

rc_run_profile <- function(profile, wd, scope = c("user", "site", "discovery"), extra_env = character(),
                           probe_package = NULL, probe_lines = character(),
                           mode = c("script", "interactive")) {
  skip_if_not_installed("processx")
  scope <- match.arg(scope)
  mode <- match.arg(mode)
  candidate <- rc_startup_candidate()
  run_dir <- tempfile("rc-child-")
  dir.create(run_dir)
  on.exit(unlink(run_dir, recursive = TRUE), add = TRUE)
  output <- file.path(run_dir, "result.rds")
  script <- file.path(run_dir, "probe.R")
  writeLines(c(
    "before <- loadedNamespaces()",
    "ns <- asNamespace('rcommons')",
    "answer <- list(library = .libPaths(), working_directory = getwd(),",
    "  namespace = normalizePath(getNamespaceInfo(ns, 'path'), winslash='/'),",
    "  version = as.character(getNamespaceVersion(ns)),",
    "  repos = getOption('repos'), active = getOption('rcommons.active'),",
    "  config = getOption('rcommons.config'), loaded_before_probe = before,",
    "  interactive = interactive(), diagnostic = rcommons::startup_status())",
    if (!is.null(probe_package)) paste0("answer$build <- getExportedValue(",
      paste(deparse(probe_package), collapse = ""), ", 'build_id')()") else "",
    probe_lines,
    paste0("saveRDS(answer, ", paste(deparse(output), collapse = ""), ")"),
    "quit(save = 'no', status = 0L, runLast = FALSE)"
  ), script)
  env <- rc_profile_test_env(profile, run_dir, scope, extra_env)
  if (mode == "interactive") {
    executable <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rterm.exe" else "R")
    interactive_flag <- if (.Platform$OS.type == "windows") "--ess" else "--interactive"
    run <- processx::run(executable, c("--no-save", "--no-restore", interactive_flag),
                         stdin = script, wd = wd, env = env,
                         error_on_status = FALSE, timeout = 60)
  } else {
    executable <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
    run <- processx::run(executable, c("--no-restore", script), wd = wd, env = env,
                         error_on_status = FALSE, timeout = 60)
  }
  expect_identical(run$status, 0L, info = paste(run$stdout, run$stderr))
  if (run$status != 0L || !file.exists(output)) return(NULL)
  answer <- readRDS(output)
  answer$stderr <- run$stderr
  expect_identical(answer$namespace, candidate)
  expect_identical(answer$version, as.character(getNamespaceVersion(asNamespace("rcommons"))))
  answer
}

# Force interactive input through stdin without using -e/-f, which would make R
# non-interactive. Rterm uses --ess for this; Unix R uses --interactive.
rc_run_failed_startup <- function(config, mode = c("script", "interactive"),
                                  scope = c("user", "site"), extra_env = character()) {
  skip_if_not_installed("processx")
  rc_startup_candidate()
  mode <- match.arg(mode)
  scope <- match.arg(scope)
  run_dir <- tempfile("rc-failed-startup-")
  dir.create(run_dir)
  on.exit(unlink(run_dir, recursive = TRUE), add = TRUE)
  project <- file.path(run_dir, "project")
  dir.create(project)
  writeLines("Version: 1.0", file.path(project, "failure.Rproj"))
  profile <- file.path(run_dir, "profile.R")
  mode_file <- file.path(run_dir, "interactive.rds")
  probe_file <- file.path(run_dir, "probe.rds")
  script <- file.path(run_dir, "probe.R")
  quote <- function(x) paste(deparse(x), collapse = "")
  writeLines(c(paste0("saveRDS(interactive(), ", quote(mode_file), ")"),
               "options(rcommons.active = list(project = 'unrelated-old-state'))"), profile)
  write_profile(profile, config, overwrite = TRUE)
  writeLines(c(
    paste0("saveRDS(list(library = .libPaths(), base_library = .Library,",
            " active = getOption('rcommons.active'),",
            " error = getOption('rcommons.startup_error')), ", quote(probe_file), ")"),
    "quit(save = 'no', status = 0L, runLast = FALSE)"
  ), script)
  env <- rc_profile_test_env(profile, run_dir, scope, extra_env)
  if (mode == "interactive") {
    executable <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rterm.exe" else "R")
    interactive_flag <- if (.Platform$OS.type == "windows") "--ess" else "--interactive"
    run <- processx::run(executable, c("--no-save", "--no-restore", interactive_flag),
                         stdin = script, wd = project, env = env,
                         error_on_status = FALSE, timeout = 60)
  } else {
    executable <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
    run <- processx::run(executable, c("--no-restore", script), wd = project, env = env,
                         error_on_status = FALSE, timeout = 60)
  }
  list(run = run, interactive = if (file.exists(mode_file)) readRDS(mode_file) else NULL,
       probe = if (file.exists(probe_file)) readRDS(probe_file) else NULL,
       initialized = file.exists(file.path(project, ".rcommons")),
       project_profile = file.exists(file.path(project, ".Rprofile")))
}

test_that("strict generated profiles stop both interactive and script execution on errors", {
  config <- rc_test_config(auto_init = FALSE)
  for (mode in c("script", "interactive")) {
    for (scope in c("user", "site")) {
      answer <- rc_run_failed_startup(config, mode, scope)
      expect_identical(answer$interactive, identical(mode, "interactive"))
      expect_identical(answer$run$status, 1L)
      expect_match(answer$run$stderr, "rcommons startup failed:", fixed = TRUE)
      expect_match(answer$run$stderr, "Start R --vanilla", fixed = TRUE)
      expect_match(answer$run$stderr, "no rcommons library", fixed = TRUE)
      expect_null(answer$probe)
      expect_false(answer$initialized)
      expect_false(answer$project_profile)
    }
  }
  expect_false(dir.exists(config$library_root))
  expect_false(dir.exists(config$cache[[1L]]))
})

test_that("bootstrap loading failures also terminate strict profile startup", {
  config <- rc_test_config(auto_init = FALSE)
  answer <- rc_run_failed_startup(config, extra_env =
    c(RCOMMONS_BOOTSTRAP_LIBRARY = tempfile("missing-bootstrap-library-")))
  expect_identical(answer$run$status, 1L)
  expect_match(answer$run$stderr, "Cannot load the rcommons startup package", fixed = TRUE)
  expect_match(answer$run$stderr, "Start R --vanilla", fixed = TRUE)
  expect_null(answer$probe)
})

test_that("non-strict startup reports the error and restricts fallback to the base library", {
  config <- rc_test_config(auto_init = FALSE, strict = FALSE)
  answer <- rc_run_failed_startup(config, mode = "interactive")
  expect_identical(answer$interactive, TRUE)
  expect_identical(answer$run$status, 0L, info = paste(answer$run$stdout, answer$run$stderr))
  expect_false(is.null(answer$probe))
  if (is.null(answer$probe)) return(invisible(NULL))
  expect_identical(answer$probe$library, normalizePath(answer$probe$base_library, winslash = "/"))
  expect_null(answer$probe$active)
  expect_match(answer$probe$error, "no rcommons library", fixed = TRUE)
  expect_match(answer$run$stderr, "rcommons startup failed:", fixed = TRUE)
  expect_match(answer$run$stderr, "Start R --vanilla", fixed = TRUE)
  expect_false(answer$initialized)
})

test_that("calling startup explicitly raises an ordinary catchable error", {
  config <- rc_test_config(auto_init = FALSE)
  project <- tempfile("rc-explicit-error-")
  dir.create(project)
  on.exit(unlink(project, recursive = TRUE), add = TRUE)
  writeLines("Version: 1.0", file.path(project, "explicit.Rproj"))
  old_options <- options("repos", "rcommons.config", "rcommons.active", "rcommons.startup_error")
  on.exit(options(old_options), add = TRUE)
  old_libs <- .libPaths()
  expect_error(startup(config, project), "no rcommons library")
  expect_identical(.libPaths(), old_libs)
  expect_false(file.exists(file.path(project, ".rcommons")))
})

test_that("the identical profile activates the same installed build at user and site scope", {
  rc_startup_candidate()
  config <- rc_test_config(repos = c(TEST = "file:///missing-offline-repository"))
  fixture <- rc_test_package("rcProbe", marker = "from-the-candidate-cache")
  cache_import(dirname(fixture), packages = "rcProbe", config = config)
  project <- rc_test_project(config, packages = "rcProbe")
  child <- file.path(project, "R", "nested")
  dir.create(child, recursive = TRUE)
  path <- tempfile("rc-same-profile-", fileext = ".R")
  write_profile(path, config)
  original <- readBin(path, "raw", n = file.info(path)$size)
  user <- rc_run_profile(path, child, "user", probe_package = "rcProbe")
  site <- rc_run_profile(path, child, "site", probe_package = "rcProbe")
  expect_false(is.null(user))
  expect_false(is.null(site))
  if (is.null(user) || is.null(site)) return(invisible(NULL))
  expect_identical(user$library, site$library)
  expect_identical(user$build, "from-the-candidate-cache")
  expect_identical(site$build, user$build)
  expect_identical(user$working_directory, normalizePath(child, winslash = "/"))
  expect_identical(user$repos, config$repos)
  expect_identical(user$active$project, project)
  expect_false(any(c("fs", "filelock", "digest", "pak", "dplyr", "readr") %in% user$loaded_before_probe))
  expect_false(any(c("fs", "filelock", "digest", "pak", "dplyr", "readr") %in% site$loaded_before_probe))
  expect_false(file.exists(file.path(project, ".Rprofile")))
  expect_identical(readBin(path, "raw", n = file.info(path)$size), original)
})

test_that("the installed bootstrap package matches its immutable cached copy", {
  candidate <- rc_startup_candidate()
  config <- rc_test_config()
  records <- cache_import(dirname(candidate), packages = "rcommons", config = config)
  expect_equal(nrow(records), 1L)
  expect_true(rc_test_ns("rc_bootstrap_match")("rcommons",candidate, records$path[[1L]]))
})

test_that("startup accepts a preloaded namespace through a second alias", {
  rc_startup_candidate()
  config <- rc_test_config()
  fixture <- rc_test_package("rcSame", marker = "same-installed-content")
  r <- cache_import(dirname(fixture), packages = "rcSame", config = config)
  alias <- tempfile()
  dir.create(alias)
  rc_test_ns("rc_link_package")(r$path, file.path(alias,"rcSame"))
  project <- rc_test_project(config, packages = "rcSame")
  profile <- tempfile("rc-same-content-", fileext = ".R")
  writeLines(paste0("loadNamespace('rcSame', lib.loc = ",
                   paste(deparse(alias), collapse = ""), ")"), profile)
  write_profile(profile, config, overwrite = TRUE)
  answer <- rc_run_profile(profile, project, probe_package = "rcSame")
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_identical(answer$build, "same-installed-content")
  expect_true("rcSame" %in% answer$loaded_before_probe)
  expect_false(any(c("fs", "filelock", "digest", "pak") %in% answer$loaded_before_probe))
})

test_that("switching projects cannot hide a package still loaded from the previous project", {
  rc_startup_candidate()
  config <- rc_test_config()
  fixture <- rc_test_package("rcPrevious", marker = "previous-project-build")
  cache_import(dirname(fixture), packages = "rcPrevious", config = config)
  previous <- rc_test_project(config, packages = "rcPrevious")
  next_project <- rc_test_project(config, packages = character())
  profile <- tempfile("rc-project-switch-", fileext = ".R")
  write_profile(profile, config)
  answer <- rc_run_profile(profile, previous, probe_package = "rcPrevious",
    probe_lines = c(
      paste0("answer$switch_error <- tryCatch({utils::getFromNamespace('rc_activate', 'rcommons')(",
             paste(deparse(next_project), collapse = ""),
             "); NULL}, error = function(e) conditionMessage(e))"),
      "answer$library_after <- .libPaths()",
      "answer$active_after <- getOption('rcommons.active')"
    ))
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_match(answer$switch_error, "Restart R", fixed = TRUE)
  expect_match(answer$switch_error, "rcPrevious", fixed = TRUE)
  expect_identical(answer$library_after, answer$library)
  expect_identical(answer$active_after, answer$active)
  expect_identical(answer$build, "previous-project-build")
})

test_that("first startup initializes from cache in a child without preloading management namespaces", {
  rc_startup_candidate()
  config <- rc_test_config(repos = c(TEST = "file:///missing-offline-repository"))
  fixture <- rc_test_package("rcFirst", marker = "cache-only-first-start")
  cache_import(dirname(fixture), packages = "rcFirst", config = config)
  project <- tempfile("rc-new-")
  dir.create(file.path(project, "scripts"), recursive = TRUE)
  writeLines("Version: 1.0", file.path(project, "study.Rproj"))
  path <- tempfile("rc-first-profile-", fileext = ".R")
  write_profile(path, config)
  answer <- rc_run_profile(path, file.path(project, "scripts"), probe_package = "rcFirst")
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_identical(answer$build, "cache-only-first-start")
  expect_true(file.exists(file.path(project, ".rcommons")))
  expect_false(file.exists(file.path(project, ".Rprofile")))
  expect_false(any(c("fs", "filelock", "digest", "pak") %in% answer$loaded_before_probe))
})

test_that("default paths are resolved in the running session when the same profile is copied", {
  rc_startup_candidate()
  root <- tempfile("rc-dynamic-")
  dir.create(root)
  profile <- file.path(root, "portable-profile.R")
  write_profile(profile, commons_config())
  first_home <- file.path(root, "first-home")
  second_home <- file.path(root, "second-home")
  dir.create(first_home)
  dir.create(second_home)
  first <- rc_run_profile(profile, root, "user", extra_env = c(HOME = first_home, R_USER = first_home))
  second <- rc_run_profile(profile, root, "site", extra_env = c(HOME = second_home, R_USER = second_home))
  expect_false(is.null(first))
  expect_false(is.null(second))
  if (is.null(first) || is.null(second)) return(invisible(NULL))
  normalize <- rc_test_ns("rc_normalize")
  expect_identical(first$config$library_root, normalize(file.path(first_home, ".rcommons", "user_project")))
  expect_identical(second$config$library_root, normalize(file.path(second_home, ".rcommons", "user_project")))
  expect_false(identical(first$config$library_root, second$config$library_root))
  expect_identical(first$config$cache, normalize(file.path(first_home, ".rcommons", "cache")))
  expect_false(dir.exists(file.path(first_home, ".rcommons")))
  expect_identical(second$config$cache, normalize(file.path(second_home, ".rcommons", "cache")))
  expect_false(dir.exists(file.path(second_home, ".rcommons")))
})

test_that("startup diagnostics are read-only and do not infer execution from file existence", {
  root <- tempfile("rc-diagnostic-")
  dir.create(root)
  withr::local_dir(root)
  withr::local_options(list(rcommons.config = NULL, rcommons.active = NULL,
                            rcommons.startup_error = NULL, rcommons.profile_loaded = NULL,
                            rcommons.profile_state = NULL))
  withr::local_envvar(c(R_PROFILE_USER = NA_character_,
                        RCOMMONS_DIAGNOSTIC_SECRET = "not-for-output"))
  writeLines("# This file exists, but this test did not execute it.", ".Rprofile")
  before_options <- options()
  before_libraries <- .libPaths()
  before_files <- list.files(root, all.files = TRUE, recursive = TRUE)
  answer <- startup_status()
  user <- answer$selection[answer$selection$role == "user_profile", , drop = FALSE]
  expect_identical(user$source, "working directory")
  expect_true(user$exists)
  expect_false(answer$profile_observed)
  expect_false(answer$configured)
  expect_null(answer$active_project)
  expect_match(answer$inference_note, "not proof", fixed = TRUE)
  expect_false(grepl("not-for-output", paste(capture.output(str(answer)), collapse = ""), fixed = TRUE))
  expect_identical(options(), before_options)
  expect_identical(.libPaths(), before_libraries)
  expect_identical(list.files(root, all.files = TRUE, recursive = TRUE), before_files)
})

test_that("startup inference distinguishes overrides, missing files, and disabling flags", {
  root <- tempfile("rc-selection-")
  home <- file.path(root, "home")
  project <- file.path(root, "project")
  dir.create(home, recursive = TRUE)
  dir.create(project)
  writeLines("# home", file.path(home, ".Rprofile"))
  select <- rc_test_ns("rc_startup_selection")
  variables <- c("R_PROFILE", "R_PROFILE_USER", "R_ENVIRON", "R_ENVIRON_USER")
  environment <- setNames(rep(NA_character_, length(variables)), variables)
  home_result <- select(project, home, environment, character(), r_etc = root, arch = "")
  user_row <- function(result) result$selection[result$selection$role == "user_profile", , drop = FALSE]
  expect_identical(user_row(home_result)$source, "home directory")
  environment[["R_PROFILE_USER"]] <- file.path(root, "missing.R")
  override <- user_row(select(project, home, environment, character(), r_etc = root, arch = ""))
  expect_identical(override$source, "R_PROFILE_USER")
  expect_false(override$exists)
  expect_identical(override$path, rc_test_ns("rc_normalize")(environment[["R_PROFILE_USER"]]))
  environment[["R_PROFILE_USER"]] <- ""
  empty <- user_row(select(project, home, environment, character(), r_etc = root, arch = ""))
  expect_identical(empty$source, "R_PROFILE_USER is empty")
  expect_true(is.na(empty$path))
  environment[["R_PROFILE_USER"]] <- NA_character_
  disabled <- select(project, home, environment, "--vanilla", r_etc = root, arch = "")
  expect_true(all(disabled$selection$disabled_by_flag))
  writeLines("# project", file.path(project, ".Rprofile"))
  expect_identical(user_row(select(project, home, environment, character(), r_etc = root, arch = ""))$source,
                   "working directory")
})

test_that("the startup banner shows the loaded version, selection and reader's paths", {
  banner <- rc_test_ns("rc_startup_banner")
  home <- rc_test_ns("rc_normalize")("~")
  private <- file.path(home, ".rcommons/cache")
  shared <- paste0(home, "-shared/cache")
  cfg <- list(cache = c(shared, private), write_cache = private,
              site_library = file.path(home, "tools"), repos = c(CRAN = "https://example.org"))
  active <- list(project = file.path(home, "work/study"),
                 project_library = file.path(home, ".rcommons/user_project/study"),
                 records = data.frame(package = c("a", "b")))
  lines <- capture.output(banner(cfg, active), type = "message")
  expect_identical(lines, c(
    paste("rcommons", getNamespaceVersion("rcommons")),
    "study: 2 packages in the active project library.",
    "  Project: ~/work/study",
    "  Project library: ~/.rcommons/user_project/study",
    "  Site library: ~/tools",
    paste0("  System library: ", rc_test_ns("rc_startup_path")(.Library)),
    paste0("  Cache: ", shared, ", ~/.rcommons/cache"),
    "  Repositories: CRAN",
    "  Writable cache: ~/.rcommons/cache"
  ))
  active$records <- active$records[1L, , drop = FALSE]
  expect_identical(capture.output(banner(cfg, active), type = "message")[2L],
                   "study: 1 package in the active project library.")
  expect_identical(rc_test_ns("rc_startup_path")(home), "~")
  expect_identical(cfg$cache, c(shared, private))
})

test_that("real startup finds the home profile without R_PROFILE_USER", {
  rc_startup_candidate()
  config <- rc_test_config(repos = character())
  root <- tempfile("rc-home-discovery-")
  home <- file.path(root, "home")
  outside <- file.path(root, "outside")
  dir.create(home, recursive = TRUE)
  dir.create(outside)
  profile <- file.path(home, ".Rprofile")
  write_profile(profile, config)
  environment <- c(HOME = home, R_USER = home)
  for (mode in c("script", "interactive")) {
    answer <- rc_run_profile(profile, outside, "discovery", extra_env = environment, mode = mode)
    expect_false(is.null(answer))
    if (is.null(answer)) next
    expect_identical(answer$interactive, identical(mode, "interactive"))
    expect_true(answer$diagnostic$configured)
    expect_true(answer$diagnostic$profile_observed)
    expect_true(answer$diagnostic$profile_completed)
    expect_null(answer$active)
    expect_null(answer$diagnostic$project_found)
    user <- answer$diagnostic$selection[answer$diagnostic$selection$role == "user_profile", , drop = FALSE]
    expect_identical(user$source, "home directory")
    expect_true(is.na(answer$diagnostic$environment[["R_PROFILE_USER"]]))
    header <- paste("rcommons", answer$version)
    if (mode == "interactive") {
      lines <- strsplit(answer$stderr, "\r?\n")[[1L]]
      expect_identical(lines[1:2], c(header,
        "Open or create an RStudio project to activate a project library."))
      expect_match(answer$stderr, config$library_root, fixed = TRUE)
      expect_match(answer$stderr, config$cache, fixed = TRUE)
      expect_match(answer$stderr, "System library:", fixed = TRUE)
    } else {
      expect_false(grepl(header, answer$stderr, fixed = TRUE))
    }
  }
  expect_false(dir.exists(config$library_root))
  expect_false(file.exists(file.path(outside, ".Rprofile")))
})

test_that("a discovered home profile initializes a new RStudio project from the cache", {
  rc_startup_candidate()
  config <- rc_test_config(repos = character())
  root <- tempfile("rc-home-project-")
  home <- file.path(root, "home")
  project <- file.path(root, "project")
  dir.create(home, recursive = TRUE)
  dir.create(project)
  writeLines("Version: 1.0", file.path(project, "study.Rproj"))
  profile <- file.path(home, ".Rprofile")
  write_profile(profile, config)
  answer <- rc_run_profile(profile, project, "discovery", extra_env = c(HOME = home, R_USER = home))
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_true(answer$diagnostic$profile_completed)
  expect_identical(answer$active$project, normalizePath(project, winslash = "/"))
  expect_identical(answer$diagnostic$active_project, answer$active$project)
  expect_true(file.exists(file.path(project, ".rcommons")))
  expect_false(file.exists(file.path(project, ".Rprofile")))
  expect_false(any(c("fs", "filelock", "digest", "pak") %in% answer$loaded_before_probe))
})

test_that("the enforced base project leads the interactive site banner", {
  rc_startup_candidate()
  root <- withr::local_tempdir()
  home <- file.path(root, "reader")
  dir.create(home)
  profile <- file.path(root, "Rprofile.site")
  cfg <- commons_config(project_guard = "enforce", repos = character(), verbose = FALSE)
  write_profile(profile, cfg, verbose = FALSE)
  answer <- rc_run_profile(profile, home, "site", extra_env = c(HOME = home, R_USER = home),
                           mode = "interactive")
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  lines <- strsplit(answer$stderr, "\r?\n")[[1L]]
  expect_identical(lines[1:3], c(paste("rcommons", answer$version),
    "baseproject: 0 packages in the active project library.",
    "  Project: ~/.rcommons/baseproject"))
  expect_true("Outside a project. Starting in ~/.rcommons/baseproject" %in% lines)
  expect_false(any(grepl("rcommons WARNING", lines, fixed = TRUE)))

  # Start again with an external installation in the same base project.
  fs::dir_copy(rc_test_package("rcOutside"), file.path(answer$library[1L], "rcOutside"))
  again <- rc_run_profile(profile, home, "site", extra_env = c(HOME = home, R_USER = home),
                          mode = "interactive")
  expect_false(is.null(again))
  if (is.null(again)) return(invisible(NULL))
  lines <- strsplit(again$stderr, "\r?\n")[[1L]]
  header <- grep("rcommons WARNING", lines, fixed = TRUE)
  expect_length(header, 1L)
  expect_gt(header, match("Outside a project. Starting in ~/.rcommons/baseproject", lines))
  expect_identical(lines[header - 1L], "")
  expect_identical(lines[header + 1:6], c("1 package installed outside rcommons",
    "  rcOutside", "", "  Preview    rcommons::adopt(dry_run = TRUE)",
    "  Keep       rcommons::adopt()", "  Discard    rcommons::discard()"))
})

test_that("preexisting R_PROFILE_USER and project profiles can bypass a home profile", {
  rc_startup_candidate()
  config <- rc_test_config(repos = character())
  root <- tempfile("rc-profile-shadow-")
  home <- file.path(root, "home")
  project <- file.path(root, "project")
  dir.create(home, recursive = TRUE)
  dir.create(project)
  writeLines("Version: 1.0", file.path(project, "study.Rproj"))
  profile <- file.path(home, ".Rprofile")
  write_profile(profile, config)
  override <- file.path(root, "legacy-profile.R")
  writeLines("options(rcommons.test.which_profile = 'override')", override)
  environment <- c(HOME = home, R_USER = home, R_PROFILE_USER = override)
  answer <- rc_run_profile(profile, project, "discovery", extra_env = environment,
    probe_lines = "answer$which_profile <- getOption('rcommons.test.which_profile')")
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_identical(answer$which_profile, "override")
  expect_false(answer$diagnostic$configured)
  expect_false(answer$diagnostic$profile_observed)
  user <- answer$diagnostic$selection[answer$diagnostic$selection$role == "user_profile", , drop = FALSE]
  expect_identical(user$source, "R_PROFILE_USER")
  expect_identical(user$path, normalizePath(override, winslash = "/"))
  writeLines("options(rcommons.test.which_profile = 'project')", file.path(project, ".Rprofile"))
  environment[["R_PROFILE_USER"]] <- NA_character_
  answer <- rc_run_profile(profile, project, "discovery", extra_env = environment,
    probe_lines = "answer$which_profile <- getOption('rcommons.test.which_profile')")
  expect_false(is.null(answer))
  if (is.null(answer)) return(invisible(NULL))
  expect_identical(answer$which_profile, "project")
  expect_false(answer$diagnostic$configured)
  expect_false(answer$diagnostic$profile_observed)
  expect_null(answer$active)
  expect_true(any(grepl("takes precedence", answer$diagnostic$notes, fixed = TRUE)))
  expect_false(dir.exists(config$library_root))
  expect_false(file.exists(file.path(project, ".rcommons")))
})

test_that("site startup resolves an administrator's local template for an offline reader", {
  skip_on_os("windows")
  skip_if_not(nzchar(Sys.which("git")))
  rc_startup_candidate()
  root <- withr::local_tempdir()
  withr::local_dir(root)
  for (d in c("cache", "reader", "source/project")) dir.create(d, recursive = TRUE)
  writeLines("Approved layout", "source/project/README.md.tmpl")
  git <- function(...) rc_test_ns("rc_git")("source", ...)
  git("init", "--quiet")
  git("add", ".")
  git("-c", "user.name=Admin", "-c", "user.email=admin@example.org",
      "-c", "commit.gpgsign=false", "commit", "-qm", "layout")
  snap <- template_update("./source", site = root, verbose = FALSE)
  profile <- setup_site("cache", template = "./source", verbose = FALSE)
  expect_true(file.rename("source", "offline"))
  reader <- file.path(root, "reader")
  result <- rc_run_profile(profile, reader, "site",
    extra_env = c(HOME = reader, R_USER = reader, GIT_ALLOW_PROTOCOL = "none"),
    probe_lines = c(
      'author <- utils::person("Test", "Reader", email="reader@example.org", role=c("aut","cre"))',
      'rcommons::init("demo", character(), activate=FALSE, git=FALSE, template_args=list(author=author))',
      'answer$commit <- read.dcf("demo/.rcommons")[1, "Template-Commit"][[1]]',
      'answer$contents <- readLines("demo/README.md")'
    ))
  expect_identical(result$diagnostic$template_root, normalizePath(root))
  expect_identical(result$commit, snap$commit)
  expect_identical(result$contents, "Approved layout")
  expect_false(dir.exists(file.path(reader, ".rcommons", "templates")))
})

test_that("profiles written before publication load shared defaults in fresh R sessions", {
  skip_on_os("windows")
  skip_if_not(nzchar(Sys.which("git")))
  rc_startup_candidate()
  root <- rc_test_ns("rc_group_dir")(tempfile(), TRUE)
  withr::local_dir(root)
  withr::local_options(list(rcommons.group = NULL, rcommons.template = NULL,
    rcommons.site_template = NULL, rcommons.site_template_root = NULL,
    rcommons.site_root = NULL, rcommons.group_template = NULL,
    rcommons.group_template_root = NULL))
  dir.create("reader")
  dir.create("source/project", recursive = TRUE)
  writeLines("Shared", "source/project/README.md.tmpl")
  git <- function(...) rc_test_ns("rc_git")("source", ...)
  git("init", "--quiet")
  git("add", ".")
  git("-c", "user.name=Admin", "-c", "user.email=admin@example.org",
      "-c", "commit.gpgsign=false", "commit", "-qm", "layout")
  git("tag", "lab")
  site <- setup_site("cache", verbose = FALSE)
  # Reproduce the existing group profile's options and startup block.
  cfg <- commons_config(cache = file.path(root, "cache"), write_cache = FALSE, verbose = FALSE)
  group <- file.path(root, "group.R")
  writeLines(c(sprintf('options(rcommons.group = %s, rcommons.group_template = NULL, rcommons.template = NULL)',
                       deparse(root)), rc_test_ns("rc_profile_lines")(cfg)), group)
  template_update("./source", site = root, default = TRUE)
  template_update("./source@lab", group = root, default = TRUE)
  expect_true(file.rename("source", "offline"))
  reader <- file.path(root, "reader")
  probe <- function(path, scope) rc_run_profile(path, reader, scope,
    extra_env = c(HOME = reader, R_USER = reader, GIT_ALLOW_PROTOCOL = "none"))$diagnostic
  expect_identical(probe(site, "site")$template, file.path(root, "source"))
  expect_identical(probe(group, "user")$template, file.path(root, "source@lab"))
})
