test_that("install pins are exact and never substitute an unavailable build", {
  expect_false("link" %in% getNamespaceExports("rcommons"))
  cfg <- rc_test_config(repos = character())
  lib <- tempfile()
  a <- rc_cache_fixture(cfg, lib, "rcPin", "1.0.0", marker = "first")
  b <- rc_cache_fixture(cfg, lib, "rcPin", "1.0.0", marker = "second")
  c <- rc_cache_fixture(cfg, lib, "rcPin", "2.0.0")
  x <- rc_cache_fixture(cfg, lib, "rcAnother", "1.0.0")
  p <- rc_test_project(cfg)
  expect_identical(install("rcPin", p, config = cfg, hash = a$hash)$hash, a$hash)
  expect_identical(install("rcPin", p, config = cfg, version = "2.0.0")$hash, c$hash)
  y <- install(c("rcPin", "rcAnother"), p, mode = "cache", config = cfg,
               version = c("1.0.0","1.0.0"), hash = c(rcPin = b$hash))
  expect_setequal(y$hash, c(b$hash, x$hash))
  before <- catalog(p, cfg)
  expect_error(install("rcPin", p, config = cfg, hash = x$hash), "No cached build")
  expect_error(install("rcPin", p, config = cfg, hash = a$hash, version = "2.0.0"), "No cached build")
  expect_error(install("rcPin", p, mode = "new", config = cfg, hash = a$hash), "hash")
  expect_error(install("rcPin", p, config = cfg, hash = "1234"), "64")
  expect_error(install("rcPin@1.0.0", p, config = cfg, version = "2.0.0"), "Conflicting")
  expect_error(install("rcPin", p, config = cfg, version = c(unknown = "2.0")), "names")
  expect_error(install("cran::rcPin", p, config = cfg, mode = "cache"), "Cache-only")
  expect_error(install("rcPin", p, config = cfg, mode = "cache", type = "source"), "Cache-only")
  expect_error(install("rcPin", p, config = cfg, mode = "cache", version = "3.0"), "No cached build")
  expect_identical(catalog(p, cfg), before)
})

test_that("indexed project operations avoid artifact metadata reads", {
  cfg <- rc_test_config()
  x <- rc_cache_fixture(cfg, tempfile(), "rcQuick", "1.0.0")
  p <- rc_test_project(cfg, packages = NULL)
  saved <- rc_test_ns("rc_manifest")(p, cfg)
  withr::local_options(list(rcommons.worker = TRUE))
  local_mocked_bindings(rc_record_dependencies = function(...) stop("slow"),
    .rc_storage_read_record = function(...) stop("scan"), .package = "rcommons")
  remove("rcQuick", p, cfg)
  rollback(p, config = cfg)
  install("rcQuick", p, config = cfg, hash = x$hash)
  restore(saved, p, config = cfg)
  restore("new", p, config = cfg)
  expect_identical(catalog(p, cfg)$hash, x$hash)
})

test_that("the pak reference library excludes roots and mismatched or local builds", {
  skip_on_os("windows")
  records <- data.frame(package=c("app","dep","local","old"), version="1.0",
    path=tempdir(), source=c("standard::app@1.0","standard::dep@1.0",
                            "local::/tmp/local","standard::old@1.0"))
  plan <- data.frame(package=records$package, version=c("1.0","1.0","1.0","2.0"),
                     type="standard")
  attr(plan, "rcommons.requested_packages") <- "app"
  expect_identical(rc_test_ns("rc_pak_reuse")(plan, records)$package, "dep")
})
