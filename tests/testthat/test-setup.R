test_that("personal setup preserves other startup code and respects membership", {
  skip_on_os("windows")
  home <- withr::local_tempdir()
  withr::local_envvar(c(HOME = home, R_PROFILE_USER = ""))
  path <- file.path(home, ".Rprofile")
  writeLines("options(width = 90)", path)
  expect_error(setup_personal(), "already exists")
  result <- setup_personal(overwrite = TRUE, verbose = FALSE)
  expect_equal(readLines(attr(result, "backup")), "options(width = 90)")
  expect_equal(readLines(path)[1], "options(width = 90)")
  expect_null(attr(setup_personal(overwrite = TRUE), "backup"))
  writeLines(c("# >>> rcommons managed startup >>>", "# rcommons group membership",
               "# <<< rcommons managed startup <<<"), path)
  expect_error(setup_personal(overwrite = TRUE), "leave_group")
  withr::local_envvar(c(R_PROFILE_USER = file.path(home, "other")))
  expect_error(setup_personal(), "R_PROFILE_USER")
})

test_that("site setup prepares a read-only proposal and respects existing files", {
  dir <- withr::local_tempdir()
  withr::local_dir(dir)
  cache <- file.path(dir, "cache")
  dir.create(cache)
  result <- setup_site(cache, verbose = FALSE)
  expect_equal(basename(result), "Rprofile.site.proposed")
  expect_false(file.exists("Rprofile.site"))
  expect_match(paste(readLines(result), collapse = " "), "write_cache = FALSE")
  expect_error(setup_site(cache), "already exists")
  expect_error(setup_site(result, path = "other"), "directory")
  expect_error(setup_site(cache, project_guard = "invalid"), "arg")
  expect_error(setup_site(cache, base_project = "relative"), "absolute")
  expect_error(setup_site(cache, protected_paths = "relative"), "absolute")
})

test_that("site profiles choose the cache for the login at startup", {
  skip_on_os("windows")
  home <- withr::local_tempdir()
  withr::local_dir(home)
  withr::local_envvar(c(HOME = home, RCOMMONS_BOOTSTRAP_LIBRARY = ""))
  withr::local_options(list(rcommons.config = NULL, rcommons.profile_loaded = NULL,
                            rcommons.profile_state = NULL, rcommons.startup_error = NULL,
                            repos = getOption("repos")))
  shared <- file.path(home, "shared")
  dir.create(shared)
  login <- unname(Sys.info()[["user"]])
  read_config <- function(...) {
    path <- setup_site(shared, path = tempfile(), verbose = FALSE, ...)
    options(rcommons.config = NULL)
    sys.source(path, envir = new.env(parent = baseenv()))
    expect_true(getOption("rcommons.profile_state")$completed)
    getOption("rcommons.config")
  }
  reader <- read_config(publishers = paste0(login, "-other"))
  expect_identical(reader$project_guard, "off")
  expect_identical(reader$base_project, "~/.rcommons/baseproject")
  expect_identical(reader$protected_paths, character())
  expect_identical(reader$write_cache, character())
  expect_identical(reader$library_root, file.path(home, ".rcommons", "user_project"))
  expect_identical(reader$cache, normalizePath(shared))
  expect_false(dir.exists(file.path(home, ".rcommons", "cache")))
  protected <- c(file.path(home, "raw data"), "~/archive")
  guarded <- read_config(project_guard = "warn", base_project = "~/workspace/base",
                         protected_paths = protected)
  expect_identical(guarded$project_guard, "warn")
  expect_identical(guarded$base_project, "~/workspace/base")
  expect_identical(guarded$protected_paths, protected)
  expect_identical(guarded$write_cache, character())
  expect_true(rc_test_ns("rc_protected")(file.path(home, "archive", "new"), guarded))
  hybrid <- read_config(cache_policy = "hybrid")
  private <- normalizePath(file.path(home, ".rcommons", "cache"), mustWork = TRUE)
  expect_identical(hybrid$cache, c(reader$cache, private))
  expect_identical(hybrid$write_cache, private)
  for (cfg in list(read_config(publishers = login),
                   read_config(cache_policy = "hybrid", publishers = login),
                   read_config(cache_policy = "shared"))) {
    expect_identical(cfg$cache, reader$cache)
    expect_identical(cfg$write_cache, reader$cache)
    expect_equal(cfg$lock_timeout, 120000)
    expect_identical(cfg$library_root, reader$library_root)
  }
  expect_error(setup_site(shared, publishers = NA_character_), "login names")
  expect_error(setup_site(shared, cache_policy = "unknown"), "arg")
})

test_that("shared publication requires filesystem access", {
  apply_policy <- rc_test_ns("rc_apply_cache_policy")
  missing <- tempfile()
  expect_error(apply_policy(list(cache = missing), "shared"),
               "Shared publication unavailable")
})
