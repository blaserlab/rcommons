test_that("a full cache including the management packages activates cleanly", {
  skip_if_not_installed("callr")
  cfg <- rc_test_config()
  packages <- c("rcommons", "digest", "filelock", "fs")
  for (name in packages) {
    path <- find.package(name, quiet = FALSE)
    cache_import(dirname(path), packages = name, config = cfg)
  }
  project <- tempfile("bootstrap-project-")
  libs <- .libPaths()
  package_library <- dirname(getNamespaceInfo(asNamespace("rcommons"), "path"))
  result <- callr::r(function(config, project, libs, package_library) {
    .libPaths(libs)
    ns <- loadNamespace("rcommons", lib.loc = package_library)
    expected <- normalizePath(file.path(package_library, "rcommons"), winslash = "/")
    stopifnot(identical(normalizePath(getNamespaceInfo(ns, "path"), winslash = "/"), expected))
    before <- loadedNamespaces()
    rcommons::init(project, config = config, activate = TRUE)
    after <- loadedNamespaces()
    records <- rcommons::catalog(project, config)
    project_library <- .libPaths()[1L]
    fs <- loadNamespace("fs")
    list(before = before, after = after, packages = records$package,
      project_library = project_library, libraries = .libPaths(),
      fs_path = normalizePath(getNamespaceInfo(fs, "path"), winslash = "/"),
      fs_expected = normalizePath(file.path(project_library, "fs"), winslash = "/"),
      profile = file.exists(file.path(project, ".Rprofile")))
  }, args = list(config = cfg, project = project, libs = libs,
                  package_library = package_library), libpath = libs)
  expect_setequal(result$packages, setdiff(packages, "rcommons"))
  expect_false(any(c("digest", "filelock", "fs") %in% setdiff(result$after, result$before)))
  expect_identical(result$fs_path, result$fs_expected)
  expect_false(result$profile)
  expect_length(result$libraries, 2L)
})

test_that("cache inspection before install does not pin management namespaces", {
  skip_if_not_installed("callr")
  cfg <- rc_test_config(git_prompt = FALSE, scan_dependencies = FALSE)
  libs <- .libPaths()
  bootstrap <- dirname(getNamespaceInfo(asNamespace("rcommons"), "path"))
  passed <- callr::r(function(config, bootstrap) {
    loadNamespace("rcommons", lib.loc = bootstrap)
    deps <- c("digest", "filelock", "fs")
    clean <- function() stopifnot(!any(deps %in% loadedNamespaces()))
    clean()
    options(rcommons.config = config, rcommons.group = dirname(config$cache))
    for (name in deps)
      rcommons::cache_import(dirname(find.package(name)), name, verbose = FALSE)
    clean()

    p <- tempfile("project-")
    rcommons::init(p, packages = character(), git = FALSE, activate = TRUE,
                   open = FALSE, verbose = FALSE)
    previous <- .libPaths()
    rows <- rcommons::cache_catalog(verbose = FALSE)
    stopifnot(setequal(rows$package, deps),
              identical(rows, rcommons::cache_catalog(scope = "shared", verbose = FALSE)),
              is.data.frame(rcommons::cache_dependencies(verbose = FALSE)),
              all(rcommons::cache_verify(verbose = FALSE)$ok),
              all(rcommons::doctor(p, verbose = FALSE)$ok))
    file <- tempfile()
    snap <- rcommons::snapshot(p, file, verbose = FALSE)
    stopifnot(identical(snap, readRDS(file)), identical(previous, .libPaths()))
    clean()

    value <- rcommons::install(deps, project = p, mode = "cache", verbose = FALSE)
    stopifnot(!isTRUE(attr(value, "restart_required")), !identical(previous, .libPaths()))
    clean()
    for (name in deps) {
      ns <- loadNamespace(name)
      stopifnot(identical(normalizePath(getNamespaceInfo(ns, "path")),
                          normalizePath(file.path(.libPaths()[1L], name))))
    }
    state <- rcommons::status(p, verbose = FALSE)
    stopifnot(setequal(state$package, deps), all(state$present),
              all(state$active_generation), all(state$loaded))

    active <- getOption("rcommons.active")
    active$generation <- "previous"
    options(rcommons.active = active)
    checks <- rcommons::doctor(p, verbose = FALSE)
    stopifnot("active-generation" %in% checks$check[!checks$ok],
              inherits(try(rcommons::snapshot(p, verbose = FALSE), silent = TRUE), "try-error"))
    TRUE
  }, args = list(config = cfg, bootstrap = bootstrap), libpath = libs)
  expect_true(passed)
})

test_that("diagnostics see a conflicting package loaded only by the caller", {
  cfg <- rc_test_config()
  lib <- tempfile()
  name <- "rcCallerOnly"
  rc_cache_fixture(cfg, lib, name, "1.0.0")
  p <- rc_test_project(cfg, name)
  loadNamespace(name, lib.loc = lib)
  withr::defer(unloadNamespace(name))
  checks <- doctor(p, cfg, verbose = FALSE)
  failed <- checks$check == "loaded-namespaces" & !checks$ok
  expect_true(any(failed))
  expect_match(checks$message[failed], name)
  expect_error(snapshot(p, config = cfg, verbose = FALSE), name)
})
