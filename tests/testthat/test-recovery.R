rc_change_built <- function(path, platform = "") {
  file <- file.path(path, "DESCRIPTION")
  d <- as.list(read.dcf(file)[1, ])
  d$NeedsCompilation <- "yes"
  bits <- strsplit(d$Built, ";", fixed = TRUE)[[1L]]
  bits[2L] <- platform
  d$Built <- paste(bits, collapse = ";")
  write.dcf(as.data.frame(d, stringsAsFactors = FALSE), file)
}

rc_fake_plan <- function(names, failure = NULL) {
  list(packages = names, failure = failure, metadata = data.frame(
    package = names, ref = names, version = "1.0.0", type = "standard",
    platform = "test-binary", stringsAsFactors = FALSE))
}

test_that("blank platform depends on installed native content, not the build flag alone", {
  cfg <- rc_test_config()
  path <- rc_test_package("rcNoNative")
  rc_change_built(path)
  expect_identical(cache_import(dirname(path), config = cfg)$package, "rcNoNative")
  dir.create(file.path(path, "libs"))
  writeLines("fixture", file.path(path, "libs", "native.so"))
  expect_error(cache_import(dirname(path), config = cfg), "lacks platform identity")
  rc_change_built(path, "another-platform")
  expect_error(cache_import(dirname(path), config = cfg), "Incompatible platform")
})

test_that("failed imports retain validated entries before and after the rejection", {
  cfg <- rc_test_config()
  p <- rc_test_project(cfg)
  stage <- tempfile()
  packages <- c("rcAValid","rcBadBuild","rcZValid")
  for (name in packages) rc_test_package(name, library = stage)
  rc_change_built(file.path(stage,"rcBadBuild"), "foreign")
  before <- catalog(p, cfg)
  collect <- rc_test_ns("rc_collect_stage")
  fail <- function(...) stop("deliberate source failure")
  expect_error(collect(stage, rc_fake_plan(packages), p, cfg, "auto", FALSE, fetch = fail),
               "deliberate source failure")
  expect_setequal(cache_catalog(cfg, verify = TRUE)$package, packages[c(1,3)])
  expect_identical(catalog(p, cfg), before)
  expect_error(collect(stage, rc_fake_plan(packages), p, cfg, "source", FALSE, fetch = fail),
               "retained in cache: rcAValid, rcZValid")
})

test_that("a pak failure only recovers complete loadable planned packages", {
  cfg <- rc_test_config()
  p <- rc_test_project(cfg)
  stage <- tempfile()
  names <- c("rcGoodPart","rcTruncated","rcLocked","rcAbsent")
  for (name in c(names[1:3],"rcStranger")) rc_test_package(name, library = stage)
  unlink(file.path(stage,"rcTruncated","Meta","package.rds"))
  dir.create(file.path(stage,"00LOCK-rcLocked"))
  collect <- rc_test_ns("rc_collect_stage")
  before <- catalog(p,cfg)
  expect_error(suppressWarnings(collect(stage,rc_fake_plan(names,"pak failed"),p,cfg,"auto",FALSE)),
               "retained in cache: rcGoodPart")
  expect_identical(cache_catalog(cfg, verify = TRUE)$package, "rcGoodPart")
  expect_identical(catalog(p,cfg),before)
})

test_that("an incompatible binary can be replaced from an exact local source and repair a cached root", {
  skip_if_not_installed("pak")
  root <- tempfile("rc-repair-")
  repo <- file.path(root,"repo")
  contrib <- file.path(repo,"src","contrib")
  dir.create(contrib, recursive=TRUE)
  withr::local_envvar(c(R_PKG_CACHE_DIR=file.path(root,"pak-cache"),
                       PKG_USE_BIOCONDUCTOR="false", PKG_SYSREQS="false"))
  cfg <- rc_test_config(repos = c(CRAN=paste0("file://", if (.Platform$OS.type=="windows") "/" else "",
                                          normalizePath(repo,winslash="/"))))
  p <- rc_test_project(cfg)
  name <- "rcSourceRepair"
  src <- file.path(root,name)
  dir.create(file.path(src,"R"),recursive=TRUE)
  writeLines(c(paste("Package:", name),"Version: 1.0.0","Title: Source Retry Test",
    "Description: Local repository source test.","Author: Test User",
    "Maintainer: Test User <user@example.org>","License: MIT"),file.path(src,"DESCRIPTION"))
  writeLines("export(build_id)",file.path(src,"NAMESPACE"))
  writeLines('build_id <- function() "source"',file.path(src,"R","id.R"))
  output <- withr::with_dir(contrib,system2(file.path(R.home("bin"),"R"),
    c("CMD","build","--no-build-vignettes","--no-manual",shQuote(src)),stdout=TRUE,stderr=TRUE))
  expect_null(attr(output,"status"))
  tools::write_PACKAGES(contrib, type="source")
  path <- rc_test_package(name)
  rc_change_built(path, "invalid-platform")
  out <- rc_test_ns("rc_collect_stage")(dirname(path),rc_fake_plan(name),p,cfg,"auto",FALSE)
  expect_identical(out$records$version, "1.0.0")
  expect_false(grepl("invalid-platform",out$records$built))
  other <- rc_test_config(repos=cfg$repos)
  q <- rc_test_project(other)
  app <- rc_test_package("rcCachedRoot", imports=name, library=dirname(path))
  cache_import(dirname(app),"rcCachedRoot",other)
  auto <- rc_test_project(other, packages = NULL)
  expect_equal(nrow(catalog(auto, other)), 0L)
  expect_error(link("rcCachedRoot", auto, config = other), "rcSourceRepair")
  ans <- install("rcCachedRoot",q,config=other)
  expect_setequal(ans$package,c("rcCachedRoot",name))
  expect_setequal(catalog(q,other)$package,ans$package)
})
