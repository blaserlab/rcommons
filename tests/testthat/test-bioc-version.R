test_that("release policies are validated and resolved for the reader's R series", {
  series <- as.character(getRversion()[1, 1:2])
  other <- "99.8"
  make <- function(x) commons_config(bioc_version = x, verbose = FALSE)
  args <- rc_test_ns("rc_profile_arguments")
  withr::local_envvar(c(R_BIOC_VERSION = "3.23"))
  base <- make(NULL)
  expect_null(base$bioc_version)
  expect_null(args(base)$bioc_version)
  pinned <- make("3.24")
  expect_identical(pinned$bioc_version, "3.24")
  expect_identical(args(pinned)$bioc_version, stats::setNames("3.24", series))
  expect_identical(pinned$runtime, base$runtime)
  expect_identical(pinned$cache, base$cache)
  expect_identical(pinned$library_root, base$library_root)
  expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.23")

  policy <- stats::setNames(c("3.22", "3.24"), c(other, series))
  cfg <- make(policy)
  expect_identical(cfg$bioc_version, "3.24")
  cfg$repos <- c(Lab = "file:///packages")
  revised <- rc_test_ns("rc_config")(cfg)
  expect_identical(args(revised)$bioc_version, policy)
  expect_identical(revised$repos, cfg$repos)
  expect_null(make(policy[other])$bioc_version)
  cfg$bioc_version <- "invalid"
  expect_error(rc_test_ns("rc_config")(cfg), "bioc_version")
  for (bad in list(3.24, "", NA_character_, "3", "3.24.1", "3.24 ", "devel",
                   character(), c("3.22", "3.24"), c("4.6.1" = "3.24"),
                   c("4.6" = "3.23", "4.6" = "3.24"), c("4.6" = "3.24", "3.22")))
    expect_error(make(bad), "bioc_version")
})

test_that("site startup pins the release without changing custom repositories", {
  dir <- withr::local_tempdir()
  withr::local_dir(dir)
  withr::local_envvar(c(R_BIOC_VERSION = "3.23", RCOMMONS_BOOTSTRAP_LIBRARY = ""))
  withr::local_options(list(rcommons.config = NULL, rcommons.profile_loaded = NULL,
    rcommons.profile_state = NULL, rcommons.startup_error = NULL, rcommons.group = NULL,
    rcommons.template = NULL, rcommons.site_template = NULL, rcommons.site_root = NULL,
    rcommons.site_template_root = NULL, repos = getOption("repos")))
  repos <- c(CRAN = "file:///cran", lab = "file:///lab")
  run <- function(pin) {
    path <- setup_site(dir, path = tempfile(), bioc_version = pin,
                       repos = repos, verbose = FALSE)
    expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.23")
    sys.source(path, envir = new.env(parent = baseenv()))
    expect_true(getOption("rcommons.profile_state")$completed)
    expect_identical(getOption("repos"), repos)
    getOption("rcommons.config")$bioc_version
  }
  expect_null(run(NULL))
  expect_null(run(c("99.8" = "3.24")))
  expect_identical(run("3.24"), "3.24")
  expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.24")
  status <- startup_status(verbose = FALSE)
  expect_identical(status$bioc_version, "3.24")
  expect_identical(status$r_bioc_version, "3.24")
})

test_that("the pak diagnostic checks the worker even if the session has drifted", {
  site <- dirname(rc_test_package("pak", "0.11.3"))
  cfg <- commons_config(site_library = site, bioc_version = "3.24", verbose = FALSE)
  withr::local_options(list(rcommons.config = cfg, rcommons.active = NULL))
  withr::local_envvar(c(R_BIOC_VERSION = "3.23"))
  s <- startup_status(verbose = FALSE)
  expect_identical(s$r_bioc_version, "3.23")
  expect_true(s$pak_worker$ok)
  expect_identical(s$pak_worker$r_bioc_version, "3.24")
  expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.23")
})

test_that("vanilla workers use their own configuration before calling pak", {
  child <- rc_test_ns("rc_subprocess")
  withr::local_envvar(c(R_BIOC_VERSION = "3.23"))
  pinned <- commons_config(bioc_version = "3.24", verbose = FALSE)
  plain <- commons_config(verbose = FALSE)
  # Probe the actual child environment without loading pak or using a mirror.
  query <- list(x = "R_BIOC_VERSION", unset = NA_character_)
  expect_identical(child("Sys.getenv", query, pinned), "3.24")
  expect_identical(child("Sys.getenv", query, plain), "3.23")
  nested <- list(fun = "Sys.getenv", args = query, config = pinned)
  expect_identical(child("rc_subprocess", nested, plain), "3.24")
  expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.23")
  Sys.unsetenv("R_BIOC_VERSION")
  expect_identical(child("Sys.getenv", query, plain), NA_character_)
  expect_identical(child("Sys.getenv", query, pinned), "3.24")
  expect_identical(Sys.getenv("R_BIOC_VERSION", unset = NA_character_), NA_character_)
})
