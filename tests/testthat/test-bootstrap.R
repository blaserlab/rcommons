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
