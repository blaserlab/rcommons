test_that("direct cache operations show item counts and can run quietly", {
  cfg <- rc_test_config()
  lib <- tempfile()
  rc_test_package("rcProgress", library=lib)
  # Live worker progress goes directly to stderr, outside expect_message().
  skip_if_not_installed("callr")
  log <- tempfile()
  callr::r(function(lib, cfg, bootstrap) {
    loadNamespace("rcommons", lib.loc = bootstrap)
    rcommons::cache_import(lib, config = cfg, verbose = TRUE)
    rcommons::cache_verify(cfg, verbose = TRUE)
    NULL
  }, args = list(lib, cfg, dirname(getNamespaceInfo(asNamespace("rcommons"), "path"))),
     libpath = .libPaths(), stderr = log)
  output <- paste(readLines(log, warn = FALSE), collapse = "\n")
  expect_match(output, "0/1.*rcProgress")
  expect_match(output, "Verifying cache.*1/1")
  expect_silent(cache_import(lib, config=cfg, verbose=FALSE))
  expect_silent(cache_verify(cfg,verbose=FALSE))
  expect_error(cache_import(lib, config=cfg, verbose=NA),"verbose")
})

test_that("progress counts completed packages and handles empty work", {
  bar <- rc_test_ns("rc_progress")
  expect_silent(bar("Caching",character(),TRUE)())
  p <- bar("Caching", c("first","second"), TRUE)
  expect_message(p(1), "Caching.*0/2.*first")
  expect_message(p(2), "1/2.*second")
  expect_message(p(), "2/2.*s")
})

test_that("indexed selection needs no artifact lookups", {
  cfg <- rc_test_config()
  lib <- tempfile()
  rc_cache_fixture(cfg,lib,"rcProgressDep","1.0.0")
  rc_cache_fixture(cfg,lib,"rcProgressRoot","1.0.0", imports="rcProgressDep")
  local_mocked_bindings(rc_record_dependencies = function(...) stop("unexpected disk lookup"),
                        .package = "rcommons")
  view <- rc_test_ns("rc_index_view")(cfg)
  result <- rc_test_ns("rc_index_select")(view, "rcProgressRoot", FALSE)
  expect_setequal(result$records$package, c("rcProgressRoot", "rcProgressDep"))
})
