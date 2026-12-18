test_that("external providers run once before scanning and git setup", {
  cfg <- rc_test_config()
  dest <- tempfile("study")
  runs <- 0L
  render <- function(path,kind,title) {
    runs <<- runs+1L
    expect_equal(kind,"project")
    expect_equal(basename(path),basename(dest))
    writeLines(title,file.path(path,"README.md"))
    writeLines("library(examplePkg)",file.path(path,"code.R"))
    writeLines("private/",file.path(path,".gitignore"))
    setwd(path)
  }
  old <- getwd()
  init(dest,character(),cfg,FALSE,template=render,template_args=list(title="Study"))
  expect_identical(getwd(),old)
  expect_equal(readLines(file.path(dest,"README.md")),"Study")
  expect_true("private/" %in% readLines(file.path(dest,".gitignore")))
  expect_true("examplePkg" %in% scan_dependencies(dest,cfg)$package)
  init(dest,config=cfg,activate=FALSE)
  expect_error(init(dest,config=cfg,activate=FALSE,template=render),"new destination")
  expect_equal(runs,1L)
})

test_that("package provider controls metadata and layout", {
  cfg <- rc_test_config()
  path <- tempfile("demoPkg")
  provider <- function(path,kind,fields) {
    expect_equal(kind,"package")
    dir.create(file.path(path,"R"))
    writeLines(c(paste("Package:",basename(path)),paste("Version:",fields$version)),file.path(path,"DESCRIPTION"))
    writeLines(character(),file.path(path,"NAMESPACE"))
  }
  init(path,character(),cfg,FALSE,git=FALSE,kind="package",template=provider,
       template_args=list(fields=list(version="1.0.0")))
  expect_true(file.exists(file.path(path,"DESCRIPTION")))
  expect_false(file.exists(file.path(path,".git")))
  expect_true(dir.exists(file.path(path,"R")))
})

test_that("template failures leave no destination", {
  cfg <- rc_test_config()
  dest <- tempfile()
  run <- function(f,...) init(dest,character(),cfg,FALSE,template=f,...)
  expect_error(run(function(...) stop("provider failed")),"provider failed")
  expect_error(run(function(path,...) file.create(file.path(path,".Rprofile"))),"reserved")
  expect_error(run(function(...) NULL,kind="package"),"DESCRIPTION")
  expect_error(run(function(...) NULL,template_args=list(path="override")),"excluding")
  expect_false(file.exists(dest))
})

test_that("all exports have a verbosity switch and link reports its work", {
  ns <- asNamespace("rcommons")
  for (f in getNamespaceExports(ns))
    expect_true("verbose" %in% names(formals(get(f,ns))),info=f)
  cfg <- rc_test_config()
  rc_cache_fixture(cfg,tempfile(),"rcBar","1.0.0")
  p <- rc_test_project(cfg)
  withr::local_options(list(rcommons.verbose=TRUE))
  expect_silent(link("rcBar",p,config=cfg,verbose=FALSE))
  expect_message(link("rcBar",p,config=cfg,verbose=TRUE),"Installation finished")
  expect_silent(status(p,cfg,verbose=FALSE))
  expect_silent(cache_dependencies(cfg,verbose=FALSE))
  expect_silent(doctor(p,cfg,verbose=FALSE))
  expect_error(link("rcBar",p,config=cfg,verbose=NA),"verbose")
})
