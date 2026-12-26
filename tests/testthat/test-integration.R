rc_it_tempfile <- function(pattern) {
  path <- tempfile(pattern)
  withr::defer(try(rc_test_ns("rc_unlink_entry")(path), silent = TRUE),
              envir = testthat::teardown_env())
  path
}

rc_it_identity <- function() {
  path <- normalizePath(getNamespaceInfo(asNamespace("rcommons"), "path"),
                        winslash = "/", mustWork = TRUE)
  files <- c("DESCRIPTION", "NAMESPACE", "R/rcommons.rdb", "R/rcommons.rdx",
             "Meta/package.rds")
  if (!all(file.exists(file.path(path, files)))) {
    testthat::skip(paste("Run these tests against an installed artifact with",
                        "R CMD check or inst/ci/check-installed.R."))
  }
  expected <- Sys.getenv("RCOMMONS_TEST_INSTALLED_PATH")
  if (nzchar(expected)) {
    testthat::expect_identical(path, normalizePath(expected, winslash = "/"))
  }
  checksums <- unname(tools::md5sum(file.path(path, files)))
  names(checksums) <- files
  list(path = path, files = checksums,
       libpaths = unique(c(dirname(path), .libPaths())))
}

rc_it_child <- function(code, state = list(), project = getwd(),
                        profile = NULL, scope = "user") {
  state$identity <- rc_it_identity()
  root <- rc_it_tempfile("rcommons-child-")
  dir.create(root)
  state$result_file <- file.path(root, "result.rds")
  state_file <- file.path(root, "state.rds")
  script <- file.path(root, "child.R")
  logfile <- file.path(root, "child.log")
  empty_profile <- file.path(root, "empty-profile")
  writeLines(character(), empty_profile)
  saveRDS(state, state_file, version = 2L)
  bootstrap <- if (is.null(profile))
    ".libPaths(state$identity$libpaths)" else character()
  writeLines(c(
    "state <- readRDS(commandArgs(trailingOnly = TRUE)[[1L]])",
    bootstrap,
    "ns <- asNamespace('rcommons')",
    "actual_path <- normalizePath(getNamespaceInfo(ns, 'path'), winslash = '/')",
    "stopifnot(identical(actual_path, state$identity$path))",
    "actual_md5 <- unname(tools::md5sum(file.path(actual_path, names(state$identity$files))))",
    "stopifnot(identical(actual_md5, unname(state$identity$files)))",
    code,
    "saveRDS(result, state$result_file, version = 2L)"
  ), script)

  env <- c(R_LIBS = paste(state$identity$libpaths, collapse = .Platform$path.sep),
           R_LIBS_USER = dirname(state$identity$path),
           R_PROFILE_USER = empty_profile, R_PROFILE = empty_profile)
  if (!is.null(profile)) {
    name <- if (identical(scope, "site")) "R_PROFILE" else "R_PROFILE_USER"
    env[[name]] <- normalizePath(profile, winslash = "/")
  }
  previous <- Sys.getenv(names(env), unset = NA_character_)
  on.exit({
    Sys.unsetenv(names(previous)[is.na(previous)])
    keep <- !is.na(previous)
    if (any(keep)) do.call(Sys.setenv, as.list(previous[keep]))
  }, add = TRUE)
  do.call(Sys.setenv, as.list(env))
  oldwd <- setwd(project)
  on.exit(setwd(oldwd), add = TRUE)
  flags <- if (is.null(profile)) "--vanilla" else "--no-environ"
  status <- system2(file.path(R.home("bin"), "Rscript"),
                    c(flags, shQuote(script), shQuote(state_file)),
                    stdout = logfile, stderr = logfile)
  if (status != 0L || !file.exists(state$result_file)) {
    stop("Fresh R process failed:\n", paste(readLines(logfile, warn = FALSE),
                                           collapse = "\n"), call. = FALSE)
  }
  readRDS(state$result_file)
}

test_that("a fresh process uses the installed artifact and its actual code bytes", {
  identity <- rc_it_identity()
  result <- rc_it_child(c(
    "result <- list(path = actual_path, md5 = actual_md5)",
    "names(result$md5) <- names(state$identity$files)"
  ))
  expect_identical(result$path, identity$path)
  expect_identical(result$md5, identity$files)
})

test_that("the same generated profile activates in user and site startup scope", {
  rc_it_identity()
  cfg <- rc_test_config()
  source_library <- rc_it_tempfile("rcommons-integration-source-")
  rc_test_package("rcintprofile", "1.0.0", marker = "profile fixture",
                  library = source_library)
  cache_import(source_library, config = cfg)
  project <- rc_test_project(cfg, packages = "rcintprofile")
  profile <- rc_it_tempfile("rcommons-managed-profile-")
  write_profile(profile, config = cfg)
  expect_false(file.exists(file.path(project, ".Rprofile")))

  results <- lapply(c("user", "site"), function(scope) {
    rc_it_child(c(
      "stopifnot(identical(getExportedValue('rcintprofile', 'build_id')(), 'profile fixture'))",
      "stopifnot(!file.exists(file.path(state$project, '.Rprofile')))",
      "result <- list(library = .libPaths()[[1L]],",
      "               catalog = rcommons::catalog(state$project, config = state$config),",
      "               repos = getOption('repos'))"
    ), state = list(project = project, config = cfg), project = project,
    profile = profile, scope = scope)
  })
  expect_identical(results[[1L]]$library, results[[2L]]$library)
  expect_identical(results[[1L]]$catalog, results[[2L]]$catalog)
  expect_identical(results[[1L]]$repos, cfg$repos)
})

test_that("batch startup finds a parent project without a project profile", {
  rc_it_identity()
  cfg <- rc_test_config()
  source_library <- rc_it_tempfile("rcommons-batch-source-")
  rc_test_package("rcintbatch", marker = "batch fixture", library = source_library)
  cache_import(source_library, config = cfg)
  project <- rc_test_project(cfg, packages = "rcintbatch")
  nested <- file.path(project, "analysis", "nested")
  dir.create(nested, recursive = TRUE)
  profile <- rc_it_tempfile("rcommons-batch-profile-")
  write_profile(profile, config = cfg)
  result <- rc_it_child(c(
    "stopifnot(!interactive())",
    "stopifnot(identical(getExportedValue('rcintbatch', 'build_id')(), 'batch fixture'))",
    "result <- list(wd = normalizePath(getwd(), winslash = '/'),",
    "               library = .libPaths()[[1L]])"
  ), project = nested, profile = profile)
  expect_identical(result$wd, normalizePath(nested, winslash = "/"))
  expect_false(file.exists(file.path(project, ".Rprofile")))
})

test_that("a native compiled fixture loads from a cached project in a fresh process", {
  rc_it_identity()
  cfg <- rc_test_config()
  source_library <- rc_it_tempfile("rcommons-native-source-")
  rc_test_package("rcintnative", marker = "native fixture", compiled = TRUE,
                  library = source_library)
  cache_import(source_library, config = cfg)
  project <- rc_test_project(cfg, packages = "rcintnative")
  result <- rc_it_child(c(
    "utils::getFromNamespace('rc_activate', 'rcommons')(state$project, config = state$config)",
    "stopifnot(identical(getExportedValue('rcintnative', 'build_id')(), 'native fixture'))",
    "answer <- .Call('fixture_answer', PACKAGE = 'rcintnative')",
    "result <- list(answer = answer, dll = getLoadedDLLs()[['rcintnative']][['path']])"
  ), state = list(project = project, config = cfg), project = project)
  expect_identical(result$answer, 42L)
  expect_true(file.exists(result$dll))
})
