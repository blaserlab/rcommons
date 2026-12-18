concurrency_cleanup <- function(config, envir = parent.frame()) {
  root <- dirname(config$cache[[1L]])
  withr::defer(rc_test_ns("rc_unlink_entry")(root), envir = envir)
  invisible(config)
}

concurrency_child <- function(mode, config, ready, release, lock = NULL,
                                library = NULL, packages = NULL,
                                envir = parent.frame()) {
  testthat::skip_if_not_installed("callr")
  package_path <- normalizePath(find.package("rcommons"), winslash = "/")
  code_hash <- unname(tools::md5sum(file.path(package_path, "R", "rcommons.rdb")))
  if (is.na(code_hash)) stop("Concurrency tests require an installed rcommons build.")
  spec <- list(mode = mode, config = config, ready = ready, release = release,
                lock = lock, library = library, packages = packages,
                package_path = package_path, code_hash = code_hash)
  process <- callr::r_bg(function(spec) {
    ns <- loadNamespace("rcommons", lib.loc = dirname(spec$package_path))
    actual_path <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    if (!identical(actual_path, spec$package_path))
      stop("Subprocess loaded the wrong rcommons installation.")
    actual_hash <- unname(tools::md5sum(file.path(actual_path, "R", "rcommons.rdb")))
    if (!identical(actual_hash, spec$code_hash))
      stop("Subprocess loaded an unexpected rcommons build.")
    wait_for_release <- function() {
      deadline <- Sys.time() + 30
      while (!file.exists(spec$release)) {
        if (Sys.time() > deadline) stop("Subprocess barrier timed out.")
        Sys.sleep(0.02)
      }
    }
    if (identical(spec$mode, "hold_lock")) {
      get("rc_with_lock", envir = ns)(spec$lock, {
        writeLines("ready", spec$ready)
        wait_for_release()
        "released"
      }, timeout = 5000)
    } else if (identical(spec$mode, "import")) {
      writeLines("ready", spec$ready)
      wait_for_release()
      get("cache_import", envir = ns)(spec$library, packages = spec$packages,
                                      config = spec$config)
    } else if (identical(spec$mode, "pause_publication")) {
      options(rcommons.test.fault = function(stage) {
        if (identical(stage, "cache_after_complete")) {
          writeLines("ready", spec$ready)
          wait_for_release()
        }
      })
      get("cache_import", envir = ns)(spec$library, packages = spec$packages,
                                      config = spec$config)
    } else stop("Unknown subprocess operation.")
  }, args = list(spec = spec),
  libpath = unique(c(dirname(package_path), .libPaths())),
  user_profile = FALSE, system_profile = FALSE, supervise = TRUE)
  withr::defer({
    if (process$is_alive()) process$kill()
    process$wait(timeout = 5000)
  }, envir = envir)
  process
}

concurrency_wait_ready <- function(path, process, timeout = 15) {
  deadline <- Sys.time() + timeout
  while (!file.exists(path)) {
    if (!process$is_alive()) {
      result <- tryCatch(process$get_result(), error = function(e) conditionMessage(e))
      stop("Subprocess exited before reaching its barrier: ", paste(result, collapse = "\n"))
    }
    if (Sys.time() > deadline) stop("Timed out waiting for subprocess barrier.")
    Sys.sleep(0.02)
  }
  invisible(TRUE)
}

concurrency_result <- function(process) {
  process$wait(timeout = 20000)
  if (process$is_alive()) stop("Subprocess did not finish within its deadline.")
  process$get_result()
}

test_that("same-process lock nesting is rejected and exceptions release locks", {
  root <- tempfile("rcommons-lock-test-")
  dir.create(root)
  withr::defer(rc_test_ns("rc_unlink_entry")(root))
  path <- file.path(root, "state.lock")
  with_lock <- rc_test_ns("rc_with_lock")
  expect_identical(with_lock(path, {
    expect_error(with_lock(path, TRUE, timeout = 100), "Nested acquisition")
    with_lock(file.path(root, "different.lock"), 17L, timeout = 100)
  }, timeout = 100), 17L)
  expect_error(with_lock(path, stop("body failed"), timeout = 100), "body failed")
  expect_true(with_lock(path, TRUE, timeout = 100))
  expect_true(file.exists(path))
  expect_error(with_lock(path, TRUE, timeout = Inf), "finite")
})

test_that("lock acquisition tolerates another writer creating its parent", {
  root <- tempfile("rcommons-lock-mkdir-")
  dir.create(root)
  withr::defer(rc_test_ns("rc_unlink_entry")(root))
  parent <- file.path(root, "new-runtime")
  path <- file.path(parent, ".publish.lock")
  raced <- FALSE
  withr::local_options(rcommons.test.fault = function(stage) {
    if (identical(stage, "lock_before_directory_create")) {
      # Deterministically reproduce another process winning mkdir after the
      # caller observed a missing parent, before its own dir.create() attempt.
      expect_false(dir.exists(parent))
      expect_true(dir.create(parent))
      raced <<- TRUE
    }
  })
  expect_identical(rc_test_ns("rc_with_lock")(path, "acquired", timeout = 1000),
                   "acquired")
  expect_true(raced)
  expect_true(file.exists(path))
  expect_true(rc_test_ns("rc_with_lock")(path, TRUE, timeout = 1000))
  options(rcommons.test.fault = NULL)
  blocker <- file.path(root, "not-a-directory")
  writeLines("preserve this file", blocker)
  expect_error(rc_test_ns("rc_with_lock")(file.path(blocker, "lock"), TRUE),
               "Cannot create lock directory")
  expect_identical(readLines(blocker), "preserve this file")
})

test_that("a live process owns the lock until release and contenders time out", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  root <- dirname(config$cache)
  lock <- file.path(root, "owned.lock")
  ready <- file.path(root, "ready")
  release <- file.path(root, "release")
  holder <- concurrency_child("hold_lock", config, ready, release, lock = lock)
  concurrency_wait_ready(ready, holder)
  began <- Sys.time()
  expect_error(rc_test_ns("rc_with_lock")(lock, stop("must not acquire"), timeout = 150),
               "Timed out waiting")
  expect_lt(as.numeric(difftime(Sys.time(), began, units = "secs")), 5)
  expect_true(holder$is_alive())
  writeLines("release", release)
  expect_identical(concurrency_result(holder), "released")
  expect_true(rc_test_ns("rc_with_lock")(lock, TRUE, timeout = 1000))
  expect_true(file.exists(lock))
})

test_that("the OS releases a killed owner's lock without deleting its lock file", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  root <- dirname(config$cache)
  lock <- file.path(root, "crash.lock")
  ready <- file.path(root, "ready")
  holder <- concurrency_child("hold_lock", config, ready, file.path(root, "never-release"),
                               lock = lock)
  concurrency_wait_ready(ready, holder)
  expect_true(holder$kill())
  holder$wait(timeout = 5000)
  expect_false(holder$is_alive())
  expect_true(file.exists(lock))
  expect_identical(rc_test_ns("rc_with_lock")(lock, "recovered", timeout = 1000),
                    "recovered")
})

test_that("simultaneous writers publish one complete copy of an identical artifact", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  package <- rc_test_package("rcconcurrentsame")
  root <- dirname(config$cache)
  release <- file.path(root, "release")
  ready1 <- file.path(root, "ready-1")
  ready2 <- file.path(root, "ready-2")
  first <- concurrency_child("import", config, ready1, release,
                              library = dirname(package), packages = "rcconcurrentsame")
  second <- concurrency_child("import", config, ready2, release,
                               library = dirname(package), packages = "rcconcurrentsame")
  concurrency_wait_ready(ready1, first)
  concurrency_wait_ready(ready2, second)
  writeLines("start", release)
  left <- concurrency_result(first)
  right <- concurrency_result(second)
  expect_identical(left, right)
  expect_equal(nrow(cache_catalog(config, verify = TRUE)), 1L)
  expect_true(all(cache_verify(config)$ok))
  expect_length(list.files(file.path(config$write_cache, config$runtime, ".staging"),
                             all.files = TRUE, no.. = TRUE), 0L)
})

test_that("simultaneous different publications both survive catalog discovery", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  first_package <- rc_test_package("rcconcurrentleft")
  second_package <- rc_test_package("rcconcurrentright")
  root <- dirname(config$cache)
  release <- file.path(root, "release")
  ready1 <- file.path(root, "ready-1")
  ready2 <- file.path(root, "ready-2")
  first <- concurrency_child("import", config, ready1, release,
                              library = dirname(first_package), packages = "rcconcurrentleft")
  second <- concurrency_child("import", config, ready2, release,
                               library = dirname(second_package), packages = "rcconcurrentright")
  concurrency_wait_ready(ready1, first)
  concurrency_wait_ready(ready2, second)
  writeLines("start", release)
  left <- concurrency_result(first)
  right <- concurrency_result(second)
  records <- cache_catalog(config, verify = TRUE)
  expect_setequal(records$package, c("rcconcurrentleft", "rcconcurrentright"))
  expect_setequal(records$hash, c(left$hash, right$hash))
  expect_true(all(cache_verify(config)$ok))
})

test_that("readers see no partial artifact while publication is paused", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  package <- rc_test_package("rcconcurrentreader")
  root <- dirname(config$cache)
  ready <- file.path(root, "ready")
  release <- file.path(root, "release")
  writer <- concurrency_child("pause_publication", config, ready, release,
                               library = dirname(package), packages = "rcconcurrentreader")
  concurrency_wait_ready(ready, writer)
  reader <- commons_config(cache = config$cache, write_cache = FALSE,
                            library_root = config$library_root, user = "reader")
  expect_equal(nrow(cache_catalog(reader, verify = TRUE)), 0L)
  expect_equal(nrow(cache_verify(reader)), 0L)
  expect_true(writer$is_alive())
  writeLines("continue", release)
  record <- concurrency_result(writer)
  expect_identical(cache_catalog(reader, verify = TRUE), record)
})

test_that("a killed cache writer leaves only ignored staging and retry succeeds", {
  config <- rc_test_config()
  concurrency_cleanup(config)
  package <- rc_test_package("rcconcurrentcrash")
  root <- dirname(config$cache)
  ready <- file.path(root, "ready")
  writer <- concurrency_child("pause_publication", config, ready,
                               file.path(root, "never-release"),
                               library = dirname(package), packages = "rcconcurrentcrash")
  concurrency_wait_ready(ready, writer)
  expect_true(writer$kill())
  writer$wait(timeout = 5000)
  expect_false(writer$is_alive())
  expect_equal(nrow(cache_catalog(config)), 0L)
  record <- cache_import(dirname(package), config = config)
  expect_equal(nrow(record), 1L)
  expect_identical(cache_catalog(config, verify = TRUE), record)
  expect_true(all(cache_verify(config)$ok))
})
