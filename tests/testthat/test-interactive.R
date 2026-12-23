test_that("the IDE receives the existing project filename exactly once", {
  cfg <- rc_test_config()
  project <- tempfile("rc ide ")
  dir.create(project)
  file <- file.path(project, "Custom name.Rproj")
  writeLines("Version: 1.0", file)
  init(project, config = cfg, activate = FALSE)
  project <- normalizePath(project, winslash = "/")
  previous <- NULL
  opened <- character()
  api <- list(current = function() previous,
              open = function(path, newSession) {
                expect_false(newSession)
                opened <<- c(opened, path)
              })
  launch <- rc_test_ns("rc_open_project")
  expect_message(launch(project, api), "Opening")
  expect_identical(opened, normalizePath(file, winslash = "/"))
  previous <- project
  expect_false(launch(project, api))
  previous <- NULL
  file.create(file.path(project, "Other.Rproj"))
  expect_warning(launch(project, api), "Found 2")
  expect_length(opened, 1L)
  expect_error(init(project, config = cfg, activate = FALSE, open = TRUE), "activate")
})

test_that("verbose installation confirms the committed mode and suppresses false success", {
  cfg <- rc_test_config()
  lib <- tempfile()
  dir.create(lib)
  rc_cache_fixture(cfg, lib, "rcReceipt", "1.2.3")
  p <- rc_test_project(cfg)
  withr::local_options(list(rcommons.verbose = FALSE))
  expect_message(a <- install("rcReceipt", p, config = cfg), "rcReceipt 1.2.3 - reused from cache and linked")
  expect_null(attr(a, "rcommons.receipt"))
  cfg$link_method <- "copy"
  expect_message(install("rcReceipt", p, config = cfg), "reused from cache and copied")
  expect_silent(install("rcReceipt", p, config = cfg, verbose = FALSE))
  expect_error(install("rcReceipt", p, config = cfg, verbose = NA), "verbose")
  withr::local_options(list(rcommons.test.fault = function(point) {
    if (point == "project_before_commit") stop("injected failure")
  }))
  expect_no_message(expect_error(install("rcReceipt", p, config = cfg), "injected failure"))
})
