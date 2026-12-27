# Exercise the real install path offline. Replace only the pak worker boundary
# with installed R packages and a matching plan. Resume in a fresh worker.
pending_fixture <- function(method = "auto", packages = c("rcPendA", "rcPendZ"),
                            failure = NULL, env = parent.frame()) {
  cfg <- rc_test_config(link_method = method)
  project <- tempfile("p")
  init(project, packages = character(), config = cfg, activate = FALSE,
       open = FALSE, git = FALSE, verbose = FALSE)
  project <- normalizePath(project, winslash = "/")
  paths <- rc_test_ns("rc_project_paths")(project, cfg)
  root <- file.path(paths$generations, ".pending")
  lib <- file.path(root, "next", "library")
  worker <- function(stage, ...) {
    stopifnot(identical(stage, lib))
    # pkgdepends leaves extraction and lock files in the destination library.
    dir.create(file.path(stage, "_cache"))
    file.create(file.path(stage, "_cache", "rcPendA.lock"))
    for (name in packages) rc_test_package(name, library = stage)
    list(packages = packages, failure = failure, metadata = data.frame(
      package = packages, ref = paste0("cran::", packages), version = "1.0.0",
      type = "standard", platform = "source"))
  }
  local_mocked_bindings(rc_stage_packages = worker, .package = "rcommons", .env = env)
  start <- function(at = NULL) {
    withr::local_options(list(rcommons.worker = TRUE, rcommons.test.fault = function(point) {
      if (identical(point, at)) stop("simulated interruption")
    }))
    install(packages, project, mode = "new", config = cfg, verbose = FALSE)
  }
  resume <- function(...) cache_resume(project, cfg, verbose = FALSE, ...)
  list(start = start, resume = resume, cfg = cfg, project = project,
       root = root, lib = lib, paths = paths)
}

test_that("resume skips links, preserves exact builds and commits the pending library", {
  x <- pending_fixture()
  expect_error(x$start("install_cached"), "simulated interruption")
  kind <- rc_test_ns(".rc_storage_entry_type")
  expect_identical(kind(file.path(x$lib, "rcPendA")), "link")
  expect_identical(kind(file.path(x$lib, "rcPendZ")), "directory")
  expect_equal(nrow(catalog(x$project, x$cfg, verbose = FALSE)), 0L)
  expect_error(x$start(), "pending")
  first <- cache_catalog(x$cfg, verbose = FALSE)
  expect_identical(first$package, "rcPendA")
  # A newer build arriving during downtime must not replace the staged build.
  newer <- rc_test_package("rcPendA", "2.0.0")
  cache_import(dirname(newer), config = x$cfg, verbose = FALSE)
  out <- x$resume()
  expect_setequal(out$package, c("rcPendA", "rcPendZ"))
  expect_identical(out$hash[out$package == "rcPendA"], first$hash)
  expect_true(all(startsWith(out$source, "cran::")))
  expect_false(dir.exists(x$root))
  expect_true(dir.exists(x$paths$library))
  current <- rc_test_ns("rc_project_paths")(x$project, x$cfg)
  expect_false(file.exists(file.path(current$library, "_cache")))
  expect_identical(nrow(catalog(x$project, x$cfg, verbose = FALSE)), 2L)
  expect_error(x$resume(), "No pending")
})

test_that("both sides of the link swap and final commit can be interrupted", {
  x <- pending_fixture(packages = "rcPendA")
  expect_error(x$start("install_before_link"), "simulated interruption")
  expect_false(file.exists(file.path(x$lib, "rcPendA")))
  interrupt <- function(at) {
    withr::local_options(list(rcommons.worker = TRUE, rcommons.test.fault = function(point) {
      if (identical(point, at)) stop("simulated interruption")
    }))
    x$resume()
  }
  expect_error(interrupt("install_after_link"), "simulated interruption")
  local_mocked_bindings(rc_hash_package = function(...) stop("unexpected rehash"),
                        .package = "rcommons")
  expect_error(interrupt("project_before_commit"), "simulated interruption")
  expect_identical(rc_test_ns("rc_project_paths")(x$project, x$cfg)$generation,
                   x$paths$generation)
  expect_identical(interrupt(NULL)$package, "rcPendA")
  expect_equal(nrow(cache_catalog(x$cfg, verbose = FALSE)), 1L)
})

test_that("copy mode distinguishes completed imports from outstanding directories", {
  x <- pending_fixture("copy")
  expect_error(x$start("install_cached"), "simulated interruption")
  expect_true(file.exists(file.path(x$root, "rcPendA.copy.rds")))
  expect_true(dir.exists(file.path(x$lib, "rcPendA")))
  out <- x$resume()
  expect_equal(nrow(out), 2L)
  paths <- rc_test_ns("rc_project_paths")(x$project, x$cfg)
  expect_true(all(readRDS(paths$manifest)$links$mode == "copy"))
  expect_false(dir.exists(x$root))
})

test_that("unready, modified and stale installations never overwrite a generation", {
  x <- pending_fixture(packages = "rcPendA")
  expect_error(x$start("install_ready"), "simulated interruption")
  lock <- file.path(x$lib, "00LOCK-rcPendA")
  dir.create(lock)
  expect_error(x$resume(), "Unexpected pending")
  unlink(lock, recursive = TRUE)
  changed <- x$cfg
  changed$write_cache <- FALSE
  expect_error(cache_resume(x$project, changed, FALSE), "configuration changed")
  rc_test_ns("rc_commit")(rc_test_ns("rc_empty_records")(), x$project, x$cfg)
  expect_error(x$resume(), "project changed")
  expect_true(x$resume(discard = TRUE))
  expect_false(dir.exists(x$root))
  dir.create(x$root)
  expect_error(x$resume(), "No completed pak plan")
  expect_true(x$resume(discard = TRUE))
})

test_that("pak failure only salvages packages and never permits a project commit", {
  x <- pending_fixture(packages = "rcPendA", failure = "pak failed")
  expect_error(x$start(), "pak failed")
  expect_false(dir.exists(x$root))
  expect_error(x$resume(), "No pending")
  expect_identical(rc_test_ns("rc_project_paths")(x$project, x$cfg)$generation,
                   x$paths$generation)
  expect_identical(cache_catalog(x$cfg, verbose = FALSE)$package, "rcPendA")
})
