test_that("two named binary download failures receive one selective retry", {
  skip_if_not_installed("pak")
  withr::local_options(list(repos=c(CRAN="https://example.org")))
  plan <- data.frame(package=c("usethis","purrr","rprojroot","fs"),
    version=c("3.2.2","1.2.2","2.1.1","2.1.0"), type="standard",
    platform="x86_64-pc-linux-gnu-manylinux-2.28")
  refs <- paste0("standard::", plan$package, "@", plan$version)
  attr(plan,"rcommons.pak_refs") <- refs
  attr(plan,"rcommons.requested_packages") <- "usethis"
  error <- paste("! error in pak subprocess", "Caused by error:",
    "! Failed to download purrr from `https://example.org/purrr_1.2.2.tar.gz`.",
    "Failed to download rprojroot from `https://example.org/rprojroot_2.1.1.tar.gz`.",sep="\n")
  calls <- list()
  next_plan <- plan
  next_plan$platform[2:3] <- "source"
  local_mocked_bindings(
    pkg_deps=function(...) next_plan,
    pkg_install=function(refs,...) {
      calls[[length(calls)+1L]] <<- refs
      if (length(calls)==1L) stop(error,call.=FALSE)
    }, .package="pak")
  stage <- rc_test_ns("rc_pak_stage")
  expect_message(out <- stage(plan,tempdir(),FALSE,NA,"auto"),"purrr 1.2.2, rprojroot 2.1.1")
  expect_null(out$failure)
  expect_equal(out$packages,"usethis")
  expect_identical(calls,list(refs,c(refs,"purrr=?source","rprojroot=?source")))
  expect_equal(out$metadata$platform,next_plan$platform)
  calls <- list()
  expect_identical(stage(plan,tempdir(),FALSE,NA,"source")$failure,error)
  expect_length(calls,1L)
  calls <- list()
  next_plan$version[2] <- "9.9.9"
  expect_message(out <- stage(plan,tempdir(),FALSE,NA,"auto"),"Retrying")

  expect_match(out$failure,"exact source")
  expect_length(calls,1L)
  failed <- rc_test_ns("rc_failed_binaries")
  expect_length(failed(error,next_plan),0L)
  expect_length(failed("Failed to download other from here",plan),0L)
  expect_length(failed("Compilation failed for purrr",plan),0L)
})

test_that("Posit Linux retry uses a temporary repository for three pinned sources", {
  skip_if_not_installed("pak")
  ppm <- c(CRAN="https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  withr::local_options(list(repos=ppm))
  pkgs <- c("dbplyr","purrr","rvest")
  versions <- c("2.6.0","1.2.2","1.0.5")
  plan <- data.frame(package=c("tidyverse",pkgs), version=c("2.0.0",versions),
                     type="standard", platform="x86_64-pc-linux-gnu-manylinux-2.28")
  keep <- c("deps::/tmp/request","tidyverse=?reinstall","standard::tidyverse@2.0.0")
  refs <- c(keep,paste0("standard::",pkgs,"@",versions))
  attr(plan,"rcommons.pak_refs") <- refs
  attr(plan,"rcommons.requested_packages") <- "tidyverse"
  retry <- c(refs,paste0(pkgs,"=?source"))
  local_mocked_bindings(rc_source_repo=function(root,packages,v) {
    stopifnot(identical(packages,pkgs),identical(v,versions))
    "file:///tmp/test-source"
  },.package="rcommons")
  installed <- list()
  solved <- plan
  solved$platform[2:4] <- "source"

  local_mocked_bindings(
    pkg_deps=function(x,...) {
      if (!identical(x,retry) || getOption("repos")[[1]] != "file:///tmp/test-source") stop("dependency conflict")
      solved
    },
    pkg_install=function(x,...) {
      installed[[length(installed)+1L]] <<- x
      if (identical(x,refs)) stop(paste("Failed to download",pkgs,"from example",collapse="\n"))
    }, .package="pak")
  expect_message(out <- rc_test_ns("rc_pak_stage")(plan,tempdir(),FALSE,NA,"auto"),"Retrying")
  expect_null(out$failure)
  expect_identical(installed,list(refs,retry))
  expect_identical(out$packages,"tidyverse")
  expect_identical(getOption("repos"),ppm)
  expect_false(rc_test_ns("rc_public_linux")(c(ppm,extra="https://example.org")))
})

test_that("source retry rejects a wrong version and can use an archived copy", {
  skip_on_os("windows")
  tmp <- withr::local_tempdir()
  withr::local_dir(tmp)
  dir.create("rcFallback")
  make <- function(version) {
    writeLines(c("Package: rcFallback",paste("Version:",version),
                 "Title: Test Package","License: MIT","Description: Simple fixture."),
               "rcFallback/DESCRIPTION")
    path <- file.path(tmp,paste0("rcFallback_",version,".tar.gz"))
    utils::tar(path,"rcFallback",compression="gzip",tar="internal")
    paste0("file://", path)
  }
  wrong <- make("2.0.0")
  exact <- make("1.0.0")
  build <- rc_test_ns("rc_source_repo")
  expect_error(suppressMessages(build("bad","rcFallback","1.0.0",
    function(...) wrong)), "Cannot obtain exact source")
  suppressMessages(build("good","rcFallback","1.0.0",function(...) c(wrong,exact)))
  index <- read.dcf("good/src/contrib/PACKAGES")
  expect_equal(unname(index[,"Version"]),"1.0.0")
})
