rc_ce_paths <- function(project, config) rc_test_ns("rc_project_paths")(project, config)

rc_ce_fingerprint <- function(paths, exported = TRUE) {
  files <- if (exported) c(paths$project_catalog, paths$project_manifest,
                           paths$project_dependencies) else
    c(paths$catalog, paths$manifest, paths$dependencies)
  unname(tools::md5sum(files))
}

rc_ce_expect_current <- function(project, config) {
  paths <- rc_ce_paths(project, config)
  expect_true(rc_test_ns("rc_project_catalog_check")(paths)$ok)
  expect_identical(rc_ce_fingerprint(paths), rc_ce_fingerprint(paths, FALSE))
  expect_identical(readRDS(paths$project_manifest), readRDS(paths$manifest))
  invisible(paths)
}

rc_ce_warnings <- function(code) {
  messages <- list()
  value <- withCallingHandlers(force(code), rcommons_catalog_warning = function(w) {
    messages[[length(messages) + 1L]] <<- w
    invokeRestart("muffleWarning")
  })
  list(value = value, warnings = messages)
}

test_that("public project mutations refresh all three reproducibility files", {
  cfg <- rc_test_config()
  lib <- tempfile("catalog-fixtures-")
  rc_cache_fixture(cfg, lib, "rcExportOne", "1.0.0", imports = "stats")
  rc_cache_fixture(cfg, lib, "rcExportTwo", "1.0.0")
  project <- rc_test_project(cfg, packages = "rcExportOne")
  initial <- rc_ce_expect_current(project, cfg)
  saved <- readRDS(initial$project_manifest)
  expect_identical(saved$reason, "initialize")
  expect_identical(saved$dependencies$package, "stats")
  expect_identical(attr(catalog(project, cfg), "project_catalog"), initial$project_catalog)
  expect_identical(attr(catalog(project, cfg), "project_manifest"), initial$project_manifest)

  link("rcExportTwo", project, config = cfg)
  linked <- rc_ce_expect_current(project, cfg)
  expect_identical(readRDS(linked$project_manifest)$reason, "cache-link")
  expect_false(identical(linked$generation, initial$generation))
  rcommons::remove("rcExportTwo", project, config = cfg)
  expect_identical(readRDS(rc_ce_expect_current(project, cfg)$project_manifest)$reason, "remove")
  install("rcExportTwo", project, config = cfg)
  expect_identical(readRDS(rc_ce_expect_current(project, cfg)$project_manifest)$reason, "cache-install")
  restore(saved, project, config = cfg)
  expect_identical(readRDS(rc_ce_expect_current(project, cfg)$project_manifest)$reason, "exact-restore")
  rollback(project, config = cfg)
  expect_match(readRDS(rc_ce_expect_current(project, cfg)$project_manifest)$reason, "^rollback-to-")

  destination <- tempfile("catalog-restored-project-")
  init(destination, packages = character(), config = cfg, activate = FALSE)
  # The project-local manifest is directly consumable by exact restore().
  restore(rc_ce_paths(project, cfg)$project_manifest, destination, config = cfg)
  rc_ce_expect_current(destination, cfg)
  expect_identical(catalog(destination, cfg)$hash, catalog(project, cfg)$hash)
  migrated <- tempfile("catalog-migrated-project-")
  migrate_library(lib, migrated, config = cfg)
  expect_identical(readRDS(rc_ce_expect_current(migrated, cfg)$project_manifest)$reason,
                   "import-existing-library")
  expect_false(file.exists(file.path(project, ".Rprofile")))
})

test_that("users have separate project catalogs and synchronization is idempotent", {
  cfg <- rc_test_config()
  project <- rc_test_project(cfg)
  first <- rc_ce_expect_current(project, cfg)
  original <- rc_ce_fingerprint(first)
  other <- commons_config(cache = cfg$cache, library_root = cfg$library_root,
                           user = "another-user")
  init(project, packages = character(), config = other, activate = FALSE)
  second <- rc_ce_expect_current(project, other)
  expect_false(identical(first$project_export, second$project_export))
  expect_identical(rc_ce_fingerprint(first), original)

  files <- c(first$project_catalog, first$project_manifest, first$project_dependencies)
  for (file in files) Sys.setFileTime(file, as.POSIXct("2001-01-01", tz = "UTC"))
  times <- file.info(files)$mtime
  result <- sync_catalog(project, config = cfg)
  expect_identical(result$manifest, first$project_manifest)
  expect_identical(file.info(files)$mtime, times)
  expect_identical(rc_ce_paths(project, cfg)$generation, first$generation)
  expect_identical(rc_ce_fingerprint(first), original)
})

test_that("new catalog namespaces prevent peer writes while preserving stricter umasks and existing modes", {
  previous_umask <- Sys.umask("0002")
  withr::defer(Sys.umask(previous_umask))
  cfg <- rc_test_config()
  project <- rc_test_project(cfg)
  paths <- rc_ce_expect_current(project, cfg)
  directories <- c(dirname(paths$project_export), paths$project_export)
  files <- c(paths$project_catalog, paths$project_manifest, paths$project_dependencies)
  expect_true(all(file.access(c(directories, files), 2L) == 0L))
  if (.Platform$OS.type != "windows") {
    expect_true(all(bitwAnd(as.integer(file.info(c(directories, files))$mode),
                            strtoi("022", 8L)) == 0L))
    expect_true(all(bitwAnd(as.integer(file.info(directories)$mode),
                            strtoi("777", 8L)) == strtoi("755", 8L)))
    expect_true(all(bitwAnd(as.integer(file.info(files)$mode),
                            strtoi("777", 8L)) == strtoi("644", 8L)))
    # An administrator's deliberate mode on an existing namespace is retained.
    expect_true(Sys.chmod(dirname(paths$project_export), "0770", use_umask = FALSE))
  }
  restore(snapshot(project, config = cfg), project, config = cfg)
  updated <- rc_ce_expect_current(project, cfg)
  expect_false(identical(updated$generation, paths$generation))
  if (.Platform$OS.type != "windows")
    expect_identical(bitwAnd(as.integer(file.info(dirname(paths$project_export))$mode),
                             strtoi("777", 8L)), strtoi("770", 8L))

  Sys.umask("0077")
  other <- commons_config(cache = cfg$cache, library_root = cfg$library_root,
                           user = "private-catalog-user")
  init(project, packages = character(), config = other, activate = FALSE)
  private <- rc_ce_expect_current(project, other)
  private_dirs <- c(dirname(private$project_export), private$project_export)
  private_files <- c(private$project_catalog, private$project_manifest, private$project_dependencies)
  expect_true(all(file.access(c(private_dirs, private_files), 2L) == 0L))
  if (.Platform$OS.type != "windows") {
    expect_true(all(bitwAnd(as.integer(file.info(private_dirs)$mode),
                            strtoi("777", 8L)) == strtoi("700", 8L)))
    expect_true(all(bitwAnd(as.integer(file.info(private_files)$mode),
                            strtoi("777", 8L)) == strtoi("600", 8L)))
  }
})

test_that("an unwritable export warns publicly without losing the private commit", {
  cfg <- rc_test_config()
  project <- tempfile("blocked-catalog-project-")
  dir.create(project)
  blocked <- file.path(project, "library_catalogs")
  writeLines("A file blocks directory creation on every platform.", blocked)
  result <- rc_ce_warnings(init(project, packages = character(), config = cfg,
                                activate = FALSE))
  expect_length(result$warnings, 1L)
  expect_s3_class(result$warnings[[1L]], "rcommons_catalog_warning")
  expect_match(conditionMessage(result$warnings[[1L]]), "private committed library remains usable")
  paths <- rc_ce_paths(project, cfg)
  expect_true(file.exists(paths$manifest))
  expect_equal(nrow(catalog(project, cfg)), 0L)
  expect_false(rc_test_ns("rc_project_catalog_check")(paths)$ok)
  expect_error(sync_catalog(project, config = cfg), "Project catalog could not be refreshed")
  expect_true(file.exists(blocked))
  unlink(blocked)
  expect_silent(sync_catalog(project, config = cfg, verbose = FALSE))
  repaired <- rc_ce_expect_current(project, cfg)
  expect_identical(repaired$generation, paths$generation)

  # Repair a damaged export without changing the selected library generation.
  writeLines("damaged copy", repaired$project_catalog)
  expect_false(rc_test_ns("rc_project_catalog_check")(repaired)$ok)
  sync_catalog(project, config = cfg)
  rc_ce_expect_current(project, cfg)
  expect_identical(rc_ce_paths(project, cfg)$generation, paths$generation)
})

test_that("export faults restore the previous bundle while retaining new private generations", {
  cfg <- rc_test_config()
  lib <- tempfile("catalog-rollback-fixture-")
  rc_cache_fixture(cfg, lib, "rcExportRollback", "1.0.0")
  project <- rc_test_project(cfg)
  for (point in c("catalog_before_replace", "catalog_after_backup", "catalog_after_replace")) {
    before <- rc_ce_paths(project, cfg)
    previous <- rc_ce_fingerprint(before)
    fault <- function(stage) if (identical(stage, point)) stop("injected catalog failure")
    environment(fault) <- list2env(list(point = point), parent = baseenv())
    withr::local_options(rcommons.test.fault = fault)
    result <- rc_ce_warnings(link("rcExportRollback", project, config = cfg))
    expect_length(result$warnings, 1L)
    expect_match(conditionMessage(result$warnings[[1L]]), "injected catalog failure")
    current <- rc_ce_paths(project, cfg)
    expect_false(identical(current$generation, before$generation), info = point)
    expect_identical(catalog(project, cfg)$package, "rcExportRollback")
    expect_identical(rc_ce_fingerprint(current), previous, info = point)
    expect_false(rc_test_ns("rc_project_catalog_check")(current)$ok)
    leftover <- list.files(dirname(current$project_export), all.files = TRUE)
    expect_false(any(grepl("^\\.rcommons-catalog-(stage|backup)-", leftover)))
    options(rcommons.test.fault = NULL)
    sync_catalog(project, config = cfg)
    rc_ce_expect_current(project, cfg)
  }
})

test_that("catalog destinations cannot redirect writes through symlinks or junctions", {
  cfg <- rc_test_config()
  project <- rc_test_project(cfg)
  paths <- rc_ce_paths(project, cfg)
  target <- tempfile("catalog-link-target-")
  dir.create(target)
  sentinel <- file.path(target, "untouched.txt")
  writeLines("Do not alter the link target.", sentinel)
  rc_test_ns("rc_unlink_entry")(paths$project_export)
  rc_test_ns("rc_link_package")(target, paths$project_export, method = "auto")
  before <- unname(tools::md5sum(sentinel))
  expect_error(sync_catalog(project, config = cfg), "not a real directory")
  expect_identical(unname(tools::md5sum(sentinel)), before)
  expect_identical(list.files(target), "untouched.txt")
  expect_identical(rc_test_ns(".rc_storage_entry_type")(paths$project_export), "link")
  rc_test_ns("rc_unlink_entry")(paths$project_export)
  sync_catalog(project, config = cfg)
  rc_ce_expect_current(project, cfg)
})

test_that("catalog replacement preserves unexpected files and refuses linked metadata entries", {
  cfg <- rc_test_config()
  project <- rc_test_project(cfg)
  paths <- rc_ce_paths(project, cfg)
  saved <- snapshot(project, config = cfg)
  before <- rc_ce_fingerprint(paths)
  note <- file.path(paths$project_export, "human-notes.txt")
  writeLines("Preserve this user-created file.", note)
  note_hash <- unname(tools::md5sum(note))
  result <- rc_ce_warnings(restore(saved, project, config = cfg))
  expect_length(result$warnings, 1L)
  expect_match(conditionMessage(result$warnings[[1L]]), "Unexpected entries")
  expect_false(identical(rc_ce_paths(project, cfg)$generation, paths$generation))
  expect_identical(unname(tools::md5sum(note)), note_hash)
  expect_identical(rc_ce_fingerprint(paths), before)
  expect_error(sync_catalog(project, config = cfg), "Unexpected entries")
  unlink(note)
  sync_catalog(project, config = cfg)

  target <- tempfile("catalog-metadata-link-")
  dir.create(target)
  sentinel <- file.path(target, "untouched.txt")
  writeLines("Preserve the metadata link target.", sentinel)
  target_hash <- unname(tools::md5sum(sentinel))
  unlink(paths$project_catalog)
  rc_test_ns("rc_link_package")(target, paths$project_catalog, method = "auto")
  expect_error(sync_catalog(project, config = cfg), "metadata entries must be ordinary files")
  expect_identical(unname(tools::md5sum(sentinel)), target_hash)
  expect_identical(list.files(target), "untouched.txt")
  rc_test_ns("rc_unlink_entry")(paths$project_catalog)
  sync_catalog(project, config = cfg)
  rc_ce_expect_current(project, cfg)
})

test_that("export recovery finishes before a writer with a different private root publishes", {
  skip_if_not_installed("callr")
  cfg <- rc_test_config()
  root <- dirname(cfg$cache)
  lib <- tempfile("catalog-concurrent-fixtures-")
  rc_cache_fixture(cfg, lib, "rcExportFirst", "1.0.0")
  rc_cache_fixture(cfg, lib, "rcExportSecond", "1.0.0")
  project <- rc_test_project(cfg)
  second_cfg <- commons_config(cache = cfg$cache, user = cfg$user,
    library_root = file.path(root, "another-private-library"))
  init(project, packages = character(), config = second_cfg, activate = FALSE)
  first_paths <- rc_ce_paths(project, cfg)
  second_paths <- rc_ce_paths(project, second_cfg)
  expect_false(identical(first_paths$lock, second_paths$lock))
  expect_identical(first_paths$project_export, second_paths$project_export)
  first_ready <- file.path(root, "first-export-ready")
  second_ready <- file.path(root, "second-private-ready")
  second_export <- file.path(root, "second-entered-export")
  release <- file.path(root, "release-first-export")
  package_path <- normalizePath(find.package("rcommons"), winslash = "/")
  code_hash <- unname(tools::md5sum(file.path(package_path, "R", "rcommons.rdb")))
  worker <- function(spec) {
    ns <- loadNamespace("rcommons", lib.loc = dirname(spec$package_path))
    actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    stopifnot(identical(actual, spec$package_path))
    stopifnot(identical(unname(tools::md5sum(file.path(actual, "R", "rcommons.rdb"))),
                         spec$code_hash))
    fault <- function(stage) {
      if (first && identical(stage, "catalog_after_replace")) {
        writeLines("holding the export lock", ready)
        deadline <- Sys.time() + 60
        while (!file.exists(release)) {
          if (Sys.time() > deadline) stop("Catalog export barrier timed out.")
          Sys.sleep(0.02)
        }
        stop("injected catalog failure after replacement")
      }
      if (!first && identical(stage, "project_before_commit"))
        writeLines("committing the second private library", ready)
      if (!first && identical(stage, "catalog_before_replace"))
        writeLines("holding the shared export lock", entered)
    }
    environment(fault) <- list2env(list(first = spec$first, ready = spec$ready,
      release = spec$release, entered = spec$entered), parent = baseenv())
    options(rcommons.test.fault = fault)
    messages <- character()
    withCallingHandlers(rcommons::install(mode="cache", spec$package, spec$project, config = spec$config),
      rcommons_catalog_warning = function(w) {
        messages <<- c(messages, conditionMessage(w))
        invokeRestart("muffleWarning")
      })
    messages
  }
  start <- function(first, config, name, ready) callr::r_bg(worker,
    args = list(spec = list(first = first, config = config, package = name,
      project = project, ready = ready, release = release, entered = second_export,
      package_path = package_path, code_hash = code_hash)),
    libpath = unique(c(dirname(package_path), .libPaths())),
    user_profile = FALSE, system_profile = FALSE, supervise = TRUE)
  await <- function(condition, processes) {
    deadline <- Sys.time() + 30
    while (!condition()) {
      for (process in processes) if (!process$is_alive())
        stop("Catalog writer exited before reaching the barrier: ",
             paste(process$get_result(), collapse = "\n"))
      if (Sys.time() > deadline) stop("Timed out waiting for catalog writer.")
      Sys.sleep(0.02)
    }
  }
  first <- start(TRUE, cfg, "rcExportFirst", first_ready)
  withr::defer({if (first$is_alive()) first$kill_tree(); first$wait(timeout = 5000)})
  await(function() file.exists(first_ready), list(first))
  second <- start(FALSE, second_cfg, "rcExportSecond", second_ready)
  withr::defer({if (second$is_alive()) second$kill_tree(); second$wait(timeout = 5000)})
  await(function() file.exists(second_ready) &&
    !identical(rc_ce_paths(project, second_cfg)$generation, second_paths$generation),
    list(first, second))
  expect_false(file.exists(second_export))
  expect_true(first$is_alive())
  expect_true(second$is_alive())
  writeLines("allow rollback before releasing the export lock", release)
  first$wait(timeout = 20000)
  second$wait(timeout = 20000)
  expect_false(first$is_alive())
  expect_false(second$is_alive())
  expect_match(first$get_result(), "injected catalog failure")
  expect_length(second$get_result(), 0L)
  expect_true(file.exists(second_export))
  rc_ce_expect_current(project, second_cfg)
  expect_identical(readRDS(rc_ce_paths(project, second_cfg)$project_manifest)$records$package,
                   "rcExportSecond")
  expect_identical(catalog(project, cfg)$package, "rcExportFirst")
  expect_false(rc_test_ns("rc_project_catalog_check")(rc_ce_paths(project, cfg))$ok)
})
