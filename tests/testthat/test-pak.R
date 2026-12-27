# Exercise the actual pak adapter and its nested R workers. All package sources,
# repositories, caches, and project state belong to each temporary test sandbox.
rc_pak_context <- function() {
  skip_if_not_installed("pak")
  root <- tempfile("rc-pak-")
  dir.create(root)
  withr::defer(try(rc_test_ns("rc_unlink_entry")(root), silent = TRUE),
              envir = testthat::teardown_env())
  withr::local_envvar(c(
    R_PKG_CACHE_DIR = file.path(root, "pak-cache"),
    PKG_USE_BIOCONDUCTOR = "false",
    PKG_SYSREQS = "false", PKG_SYSREQS_DB_UPDATE = "false",
    PKG_SYSREQS_LOOKUP_SYSTEM = "false"
  ), .local_envir = parent.frame())
  withr::local_options(list(repos = character(), pak.no_extra_messages = TRUE),
                       .local_envir = parent.frame())
  list(root = root, config = commons_config(
    cache = file.path(root, "cache"), library_root = file.path(root, "state"),
    user = "pak-tester", repos = character()))
}

rc_pak_source <- function(path, name, version = "1.0.0", marker = version,
                          imports = NULL, remotes = NULL, code = NULL) {
  dir.create(file.path(path, "R"), recursive = TRUE, showWarnings = FALSE)
  description <- c(Package = name, Version = version,
    Title = "Local Pak Integration Fixture",
    Description = "A deterministic local fixture for real pak installation tests.",
    Author = "R Commons Tests",
    Maintainer = "R Commons Tests <tests@example.org>",
    License = "MIT", Encoding = "UTF-8")
  if (!is.null(imports)) description <- c(description, Imports = paste(imports, collapse = ", "))
  if (!is.null(remotes)) description <- c(description, Remotes = paste(remotes, collapse = ", "))
  write.dcf(as.data.frame(as.list(description), stringsAsFactors = FALSE),
            file.path(path, "DESCRIPTION"))
  writeLines("export(build_id)", file.path(path, "NAMESPACE"))
  if (is.null(code)) code <- paste0("build_id <- function() ", paste(deparse(marker), collapse = "\n"))
  writeLines(code, file.path(path, "R", "fixture.R"))
  normalizePath(path, winslash = "/", mustWork = TRUE)
}

rc_pak_fixture_install <- function(source, library) {
  dir.create(library, recursive = TRUE, showWarnings = FALSE)
  output <- suppressWarnings(system2(file.path(R.home("bin"), "R"),
    c("CMD", "INSTALL", "--no-multiarch", "--no-test-load",
      paste0("--library=", shQuote(library)), shQuote(source)),
    stdout = TRUE, stderr = TRUE))
  status <- attr(output, "status")
  if (!is.null(status) && status != 0L) stop(paste(output, collapse = "\n"))
  invisible(library)
}

rc_pak_project <- function(context, name, packages = character()) {
  project <- file.path(context$root, name)
  init(project, packages = packages, config = context$config, activate = FALSE)
  normalizePath(project, winslash = "/")
}

rc_pak_probe <- function(project, config, packages) {
  root <- tempfile("rc-pak-probe-")
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE), add = TRUE)
  state <- file.path(root, "state.rds")
  result <- file.path(root, "result.rds")
  script <- file.path(root, "probe.R")
  log <- file.path(root, "probe.log")
  saveRDS(list(library = rc_test_ns("rc_project_paths")(project, config)$library,
               packages = packages, output = result), state)
  writeLines(c(
    "state <- readRDS(commandArgs(trailingOnly = TRUE)[[1L]])",
    ".libPaths(c(state$library, .Library), include.site = FALSE)",
    "result <- setNames(lapply(state$packages, function(package)",
    "  getExportedValue(package, 'build_id')()), state$packages)",
    "saveRDS(result, state$output)"
  ), script)
  status <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
    c("--vanilla", shQuote(script), shQuote(state)), stdout = log, stderr = log))
  expect_identical(status, 0L, info = paste(readLines(log, warn = FALSE), collapse = "\n"))
  if (status != 0L || !file.exists(result)) return(NULL)
  readRDS(result)
}

test_that("an explicit local pak source overrides a newer cached package", {
  context <- rc_pak_context()
  config <- context$config
  archive_cache <- file.path(context$root, "option-pak-archive-cache")
  withr::local_options(list(pkg.package_cache_dir = archive_cache))
  cached <- rc_pak_source(file.path(context$root, "cached-source"),
                           "rcPakChoice", "9.0.0", marker = "cached newer build")
  library <- file.path(context$root, "fixture-library")
  rc_pak_fixture_install(cached, library)
  cached_record <- cache_import(library, packages = "rcPakChoice", config = config)
  project <- rc_pak_project(context, "project")
  # Spaces exercise canonical local source handling on Windows as well as Unix.
  requested <- rc_pak_source(file.path(context$root, "requested source"),
                              "rcPakChoice", "1.0.0", marker = "explicit local source")
  selected <- install(paste0("local::", requested), project = project,
                       dependencies = FALSE, config = config)
  expect_identical(selected$package, "rcPakChoice")
  expect_identical(selected$version, "1.0.0")
  expect_false(identical(selected$hash, cached_record$hash))
  expect_identical(selected$source, paste0("rcPakChoice=local::", requested))
  expect_identical(catalog(project, config)$hash, selected$hash)
  expect_true(rc_test_ns("rc_project_catalog_check")(
    rc_test_ns("rc_project_paths")(project, config))$ok)
  expect_identical(rc_pak_probe(project, config, "rcPakChoice")$rcPakChoice,
                   "explicit local source")
  # The option has to pass through both rcommons workers before pak can use it.
  expect_true(length(list.files(archive_cache, recursive = TRUE)) > 0L)
  expect_false(file.exists(file.path(project, ".Rprofile")))
})

test_that("real pak honors dependency opt-out and refreshes a local recursive closure", {
  context <- rc_pak_context()
  config <- context$config
  old_leaf <- rc_pak_source(file.path(context$root, "leaf-old"),
                             "rcPakLeaf", "1.0.0", marker = "leaf one")
  old_dep <- rc_pak_source(file.path(context$root, "dep-old"),
                            "rcPakDep", "1.0.0", marker = "dependency one",
                            imports = "rcPakLeaf (>= 1.0.0)")
  old_library <- file.path(context$root, "old-library")
  rc_pak_fixture_install(old_leaf, old_library)
  rc_pak_fixture_install(old_dep, old_library)
  cache_import(old_library, config = config)
  project <- rc_pak_project(context, "project", packages = "rcPakDep")
  before <- catalog(project, config)

  cached_leaf <- rc_pak_source(file.path(context$root, "leaf-cached-new"),
                                "rcPakLeaf", "2.0.0", marker = "cached leaf two")
  cached_dep <- rc_pak_source(file.path(context$root, "dep-cached-new"),
                               "rcPakDep", "2.0.0", marker = "cached dependency two",
                               imports = "rcPakLeaf (>= 1.0.0)")
  newer_library <- file.path(context$root, "newer-library")
  rc_pak_fixture_install(cached_leaf, newer_library)
  rc_pak_fixture_install(cached_dep, newer_library)
  newer <- cache_import(newer_library, config = config)

  leaf <- rc_pak_source(file.path(context$root, "leaf-requested"),
                         "rcPakLeaf", "2.0.0", marker = "requested leaf two")
  dep <- rc_pak_source(file.path(context$root, "dep-requested"),
                        "rcPakDep", "2.0.0", imports = "rcPakLeaf (>= 1.0.0)",
                        remotes = paste0("rcPakLeaf=local::", leaf),
                        code = "build_id <- function() paste('requested dependency two', rcPakLeaf::build_id())")
  app <- rc_pak_source(file.path(context$root, "app"), "rcPakApp",
                        imports = "rcPakDep (>= 1.0.0)",
                        remotes = paste0("rcPakDep=local::", dep),
                        code = "build_id <- function() rcPakDep::build_id()")

  install(paste0("local::", app), project, dependencies = FALSE, config = config)
  opted_out <- catalog(project, config)
  for (name in c("rcPakDep", "rcPakLeaf")) {
    expect_identical(opted_out$hash[opted_out$package == name], before$hash[before$package == name])
    expect_identical(opted_out$version[opted_out$package == name], "1.0.0")
  }
  expect_identical(rc_pak_probe(project, config, "rcPakApp")$rcPakApp, "dependency one")

  # Omitting dependencies uses the default TRUE and follows both local Remotes.
  install(paste0("local::", app), project, config = config)
  refreshed <- catalog(project, config)
  expect_setequal(refreshed$package, c("rcPakApp", "rcPakDep", "rcPakLeaf"))
  for (name in c("rcPakDep", "rcPakLeaf")) {
    expect_identical(refreshed$version[refreshed$package == name], "2.0.0")
    expect_false(identical(refreshed$hash[refreshed$package == name],
                            before$hash[before$package == name]))
    expect_false(identical(refreshed$hash[refreshed$package == name],
                            newer$hash[newer$package == name]))
  }
  expect_identical(rc_pak_probe(project, config, "rcPakApp")$rcPakApp,
                   "requested dependency two requested leaf two")
  expect_false(file.exists(file.path(project, ".Rprofile")))
})

test_that("a real pak build failure preserves the previous committed generation", {
  context <- rc_pak_context()
  config <- context$config
  project <- rc_pak_project(context, "project")
  stable <- rc_pak_source(file.path(context$root, "stable"),
                           "rcPakStable", marker = "stable installed package")
  install(paste0("local::", stable), project, dependencies = FALSE, config = config)
  before <- catalog(project, config)
  generation <- rc_test_ns("rc_project_paths")(project, config)$generation
  broken <- rc_pak_source(file.path(context$root, "broken"), "rcPakBroken",
                           code = "build_id <- function( {")
  expect_error(install(paste0("local::", broken), project,
                       dependencies = FALSE, config = config))
  expect_identical(rc_test_ns("rc_project_paths")(project, config)$generation, generation)
  expect_identical(catalog(project, config), before)
  expect_false("rcPakBroken" %in% cache_catalog(config)$package)
  expect_identical(rc_pak_probe(project, config, "rcPakStable")$rcPakStable,
                   "stable installed package")
})

test_that("source rebuild enforces the saved version when a local source changes", {
  context <- rc_pak_context()
  config <- context$config
  project <- rc_pak_project(context, "project")
  source <- rc_pak_source(file.path(context$root, "mutable source"),
                           "rcPakRebuild", "1.0.0", marker = "original source")
  install(paste0("local::", source), project, dependencies = FALSE, config = config)
  saved <- snapshot(project, config = config)
  expect_identical(saved$records$source, paste0("rcPakRebuild=local::", source))
  rebuilt <- rc_pak_project(context, "rebuilt-project")
  rebuild(saved, project = rebuilt, config = config)
  expect_identical(catalog(rebuilt, config)$version, "1.0.0")
  expect_true(rc_test_ns("rc_project_catalog_check")(
    rc_test_ns("rc_project_paths")(rebuilt, config))$ok)
  expect_identical(rc_pak_probe(rebuilt, config, "rcPakRebuild")$rcPakRebuild, "original source")
  before <- catalog(rebuilt, config)
  generation <- rc_test_ns("rc_project_paths")(rebuilt, config)$generation

  rc_pak_source(source, "rcPakRebuild", "2.0.0", marker = "changed source")
  expect_error(rebuild(saved, project = rebuilt, config = config),
                "Requested rcPakRebuild 1.0.0 but pak installed 2.0.0", fixed = TRUE)
  expect_identical(rc_test_ns("rc_project_paths")(rebuilt, config)$generation, generation)
  expect_identical(catalog(rebuilt, config), before)
  expect_identical(rc_pak_probe(rebuilt, config, "rcPakRebuild")$rcPakRebuild, "original source")
})

test_that("real pak reuses an imported dependency with no repository metadata", {
  skip_on_os("windows")
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  ctx <- rc_pak_context()
  withr::local_envvar(c(PKG_PLATFORMS = "source"))
  repo <- file.path(ctx$root, "repo")
  contrib <- file.path(repo, "src", "contrib")
  dir.create(contrib, recursive = TRUE)
  cfg <- commons_config(cache = ctx$config$cache, library_root = ctx$config$library_root,
    user = "pak-reuse", repos = c(CRAN = paste0("file://", normalizePath(repo))))

  # Identical versions, different contents. Only the imported copy returns
  # "cached", so a rebuild followed by reimport cannot pass this test.
  lib <- file.path(ctx$root, "import")
  cached <- rc_pak_source(file.path(ctx$root, "cached"), "rcReuseLeaf", marker = "cached")
  rc_pak_fixture_install(cached, lib)
  original <- cache_import(lib, packages = "rcReuseLeaf", config = cfg)
  expect_identical(original$source, "installed::rcReuseLeaf@1.0.0")
  other <- cfg
  other$runtime <- paste0(cfg$runtime, "-other")
  expect_equal(nrow(rc_test_ns("rc_index_view")(other)$records), 0L)

  leaf <- rc_pak_source(file.path(ctx$root, "leaf"), "rcReuseLeaf", marker = "rebuilt")
  app <- rc_pak_source(file.path(ctx$root, "app"), "rcReuseApp",
    imports = "rcReuseLeaf", code = "build_id <- function() rcReuseLeaf::build_id()")
  for (src in c(leaf, app)) {
    output <- withr::with_dir(contrib, suppressWarnings(system2(file.path(R.home("bin"), "R"),
      c("CMD", "build", "--no-build-vignettes", "--no-manual", shQuote(src)),
      stdout = TRUE, stderr = TRUE)))
    if (!is.null(attr(output, "status")) && attr(output, "status") != 0L)
      stop(paste(output, collapse = "\n"))
  }
  tools::write_PACKAGES(contrib, type = "source")
  project <- file.path(ctx$root, "project")
  init(project, packages = character(), config = cfg, activate = FALSE)
  selected <- install("rcReuseApp", project, config = cfg)
  expect_identical(selected$hash[selected$package == "rcReuseLeaf"], original$hash)
  expect_identical(rc_pak_probe(project, cfg, "rcReuseApp")$rcReuseApp, "cached")
  expect_equal(sum(cache_catalog(cfg)$package == "rcReuseLeaf"), 1L)
})

test_that("explicit source type bypasses a newer installed-cache build", {
  context <- rc_pak_context()
  repository <- file.path(context$root, "source-repository")
  contrib <- file.path(repository, "src", "contrib")
  dir.create(contrib, recursive = TRUE)
  uri <- paste0("file://", if (.Platform$OS.type == "windows") "/" else "",
                  normalizePath(repository, winslash = "/"))
  config <- commons_config(cache = context$config$cache,
    library_root = context$config$library_root, user = "pak-source-tester",
    repos = c(CRAN = uri))
  cached <- rc_pak_source(file.path(context$root, "cached-source"),
    "rcSourceChoice", "9.0.0", marker = "cached newer build")
  library <- file.path(context$root, "fixture-library")
  rc_pak_fixture_install(cached, library)
  cache_import(library, packages = "rcSourceChoice", config = config)
  original <- rc_pak_source(file.path(context$root, "repository-source"),
    "rcSourceChoice", "1.0.0", marker = "requested repository source")
  output <- withr::with_dir(contrib, suppressWarnings(system2(file.path(R.home("bin"), "R"),
    c("CMD", "build", "--no-build-vignettes", "--no-manual", shQuote(original)),
    stdout = TRUE, stderr = TRUE)))
  if (!is.null(attr(output, "status")) && attr(output, "status") != 0L)
    stop(paste(output, collapse = "\n"))
  tools::write_PACKAGES(contrib, type = "source")
  project <- file.path(context$root, "project")
  init(project, packages = character(), config = config, activate = FALSE)
  selected <- install("rcSourceChoice", project, dependencies = FALSE,
    config = config, type = "source")
  expect_identical(selected$version, "1.0.0")
  expect_setequal(cache_catalog(config)$version, c("1.0.0", "9.0.0"))
  expect_identical(rc_pak_probe(project, config, "rcSourceChoice")$rcSourceChoice,
    "requested repository source")
  expect_true(rc_test_ns("rc_project_catalog_check")(
    rc_test_ns("rc_project_paths")(project, config))$ok)
})

test_that("requested recommended packages are installed into staging", {
  recommended <- utils::installed.packages(lib.loc = .Library, priority = "recommended")
  skip_if(nrow(recommended) == 0L, "This minimal R runtime contains no recommended package")
  name <- recommended[1L, "Package"]
  version <- recommended[1L, "Version"]
  context <- rc_pak_context()
  repository <- file.path(context$root, "recommended-repository")
  contrib <- file.path(repository, "src", "contrib")
  dir.create(contrib, recursive = TRUE)
  uri <- paste0("file://", if (.Platform$OS.type == "windows") "/" else "",
                  normalizePath(repository, winslash = "/"))
  config <- commons_config(cache = context$config$cache,
    library_root = context$config$library_root, user = "recommended-tester",
    repos = c(CRAN = uri))
  fixture <- rc_pak_source(file.path(context$root, "requested-recommended"),
    name, version, marker = "requested repository build of recommended package")
  output <- withr::with_dir(contrib, suppressWarnings(system2(file.path(R.home("bin"), "R"),
    c("CMD", "build", "--no-build-vignettes", "--no-manual", shQuote(fixture)),
    stdout = TRUE, stderr = TRUE)))
  if (!is.null(attr(output, "status")) && attr(output, "status") != 0L)
    stop(paste(output, collapse = "\n"))
  tools::write_PACKAGES(contrib, type = "source")
  project <- file.path(context$root, "project")
  init(project, packages = character(), config = config, activate = FALSE)
  selected <- install(name, project, dependencies = FALSE, mode = "new", config = config)
  expect_identical(selected$package, unname(name))
  expect_identical(selected$version, unname(version))
  expect_identical(rc_pak_probe(project, config, name)[[name]],
    "requested repository build of recommended package")
  expect_identical(catalog(project, config)$hash, selected$hash)
})

test_that("a curated site supplies pak through both installation workers", {
  ctx <- rc_pak_context()
  site <- file.path(ctx$root, "site")
  dir.create(site)
  expect_true(file.copy(find.package("pak"), site, recursive = TRUE))
  ctx$config$site_library <- site
  project <- rc_pak_project(ctx, "site-project")
  source <- rc_pak_source(file.path(ctx$root, "local"), "rcSiteInstalled")
  before <- list.files(site, recursive = TRUE)
  result <- install(paste0("local::", source), project, config = ctx$config,
                    dependencies = FALSE)
  expect_identical(result$package, "rcSiteInstalled")
  expect_identical(list.files(site, recursive = TRUE), before)
})

test_that("pak build failures retain an installed dependency without switching generations", {
  ctx <- rc_pak_context()
  p <- rc_pak_project(ctx, "partial")
  before <- catalog(p, ctx$config)
  leaf <- rc_pak_source(file.path(ctx$root, "leaf"), "rcValidLeaf")
  broken <- rc_pak_source(file.path(ctx$root, "broken"), "rcBadRoot",
    imports = "rcValidLeaf", remotes = paste0("rcValidLeaf=local::", leaf),
    code = "build_id <- function( {")
  expect_error(install(paste0("local::", broken), p, config = ctx$config),
               "retained in cache: rcValidLeaf")
  expect_identical(cache_catalog(ctx$config, verify = TRUE)$package, "rcValidLeaf")
  expect_identical(catalog(p, ctx$config), before)
})

test_that("a completed local pak installation survives interrupted publication", {
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  ctx <- rc_pak_context()
  project <- rc_pak_project(ctx, "resume")
  pkg <- rc_pak_source(file.path(ctx$root, "source"), "rcPakResume", marker = "resumed")
  before <- rc_test_ns("rc_project_paths")(project, ctx$config)
  withr::with_options(list(rcommons.test.fault = function(point) {
    if (point == "install_cached") stop("pause after publication")
  }), {
    expect_error(install(paste0("local::", pkg), project, config = ctx$config,
                         verbose = FALSE), "pause after publication")
  })
  expect_identical(rc_test_ns("rc_project_paths")(project, ctx$config)$generation,
                   before$generation)
  # A second pak installation would now fail.
  rc_test_ns("rc_unlink_entry")(pkg)
  out <- cache_resume(project, ctx$config, verbose = FALSE)
  expect_match(out$source[out$package == "rcPakResume"], "local::")
  expect_identical(rc_pak_probe(project, ctx$config, "rcPakResume")$rcPakResume, "resumed")
})
