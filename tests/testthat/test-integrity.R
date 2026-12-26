integrity_child <- function(fun, args = list()) {
  testthat::skip_if_not_installed("callr")
  path <- normalizePath(getNamespaceInfo(asNamespace("rcommons"), "path"),
                         winslash = "/")
  identity_files <- c("DESCRIPTION", "NAMESPACE", "R/rcommons.rdb", "R/rcommons.rdx")
  identity <- unname(tools::md5sum(file.path(path, identity_files)))
  if (anyNA(identity)) stop("Integrity tests require an installed rcommons build.")
  # The test function receives all its inputs explicitly and carries no parent
  # test environment or accidentally preloaded application namespaces.
  environment(fun) <- baseenv()
  callr::r(function(input) {
    ns <- loadNamespace("rcommons", lib.loc = dirname(input$path))
    actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    stopifnot(identical(actual, input$path))
    stopifnot(identical(unname(tools::md5sum(file.path(actual, input$files))),
                         input$identity))
    do.call(input$fun, input$args)
  }, args = list(input = list(path = path, files = identity_files,
                              identity = identity, fun = fun, args = args)),
  libpath = unique(c(dirname(path), .libPaths())),
  user_profile = FALSE, system_profile = FALSE)
}

test_that("a committed generation missing its manifest cannot be reinitialized", {
  config <- rc_test_config()
  project <- rc_test_project(config)
  paths <- rc_test_ns("rc_project_paths")(project, config)
  before <- .libPaths()
  expect_true(file.exists(file.path(paths$generation, "COMPLETE")))
  expect_true(file.remove(paths$manifest))
  expect_error(catalog(project, config), "Committed project generation is missing its manifest")
  expect_error(snapshot(project, config = config), "missing its manifest")
  expect_error(rc_activate(project, config), "missing its manifest")
  expect_error(init(project, packages = character(), config = config, activate = FALSE),
                "missing its manifest")
  expect_identical(.libPaths(), before)
  expect_identical(rc_test_ns("rc_project_paths")(project, config)$generation,
                    paths$generation)
  generations <- list.dirs(paths$generations, recursive = FALSE, full.names = FALSE)
  expect_equal(sum(grepl("^[0-9]{12}$", generations)), 1L)
})

test_that("untracked installed packages prevent an exact snapshot", {
  config <- rc_test_config()
  project <- rc_test_project(config)
  paths <- rc_test_ns("rc_project_paths")(project, config)
  extra <- rc_test_package("rcintegrityuntracked", library = paths$library)
  destination <- file.path(project, "must-not-be-created.rds")
  expect_error(snapshot(project, file = destination, config = config),
                "Untracked entries.*rcintegrityuntracked")
  expect_false(file.exists(destination))
  expect_false(file.exists(paste0(destination, ".lock")))
  checks <- doctor(project, config)
  untracked <- checks[checks$check == "untracked-library-entries", , drop = FALSE]
  expect_equal(nrow(untracked), 1L)
  expect_false(untracked$ok)
  expect_match(untracked$message, "rcintegrityuntracked")
  expect_true(file.exists(file.path(extra, "DESCRIPTION")))
  expect_equal(nrow(cache_catalog(config)), 0L)
  expect_identical(rc_test_ns("rc_project_paths")(project, config)$generation,
                    paths$generation)
})

test_that("a falsely consistent active record cannot conceal a wrong loaded build", {
  config <- rc_test_config()
  wanted <- rc_test_package("rcintegritynamespace", "1.0.0", marker = "wanted-build")
  wrong <- rc_test_package("rcintegritynamespace", "1.0.0", marker = "wrong-build")
  record <- cache_import(dirname(wanted), config = config)
  expect_false(identical(record$hash, rc_test_ns("rc_hash_package")(wrong)))
  project <- rc_test_project(config, packages = "rcintegritynamespace")
  result <- integrity_child(function(project, config, wrong_library) {
    loadNamespace("rcintegritynamespace", lib.loc = wrong_library)
    ns <- asNamespace("rcommons")
    paths <- get("rc_project_paths", ns)(project, config)
    manifest <- get("rc_manifest", ns)(project, config)
    # Deliberately report the correct catalog while the actual namespace is
    # loaded from different same-version bytes in another library.
    options(rcommons.active = list(project = project, generation = paths$generation,
                                     records = manifest$records))
    before <- .libPaths()
    activation_error <- tryCatch({
      utils::getFromNamespace('rc_activate', 'rcommons')(project, config)
      "UNEXPECTED_SUCCESS"
    }, error = conditionMessage)
    snapshot_error <- tryCatch({
      rcommons::snapshot(project, config = config)
      "UNEXPECTED_SUCCESS"
    }, error = conditionMessage)
    list(activation_error = activation_error, snapshot_error = snapshot_error,
          unchanged = identical(.libPaths(), before),
          loaded_build = getExportedValue("rcintegritynamespace", "build_id")())
  }, list(project = project, config = config, wrong_library = dirname(wrong)))
  expect_match(result$activation_error, "Restart R to activate this project")
  expect_match(result$activation_error, "rcintegritynamespace")
  expect_match(result$snapshot_error, "Loaded and on-disk package builds disagree")
  expect_true(result$unchanged)
  expect_identical(result$loaded_build, "wrong-build")
})

test_that("live updates and removals commit but preserve the running library until restart", {
  for (operation in c("update", "remove")) {
    config <- rc_test_config()
    old_package <- rc_test_package("rcintegritylive", "1.0.0", marker = "old-build")
    old_record <- cache_import(dirname(old_package), config = config)
    project <- rc_test_project(config, packages = "rcintegritylive")
    if (operation == "update") {
      new_package <- rc_test_package("rcintegritylive", "2.0.0", marker = "new-build")
      cache_import(dirname(new_package), config = config)
    }
    result <- integrity_child(function(project, config, operation) {
      utils::getFromNamespace('rc_activate', 'rcommons')(project, config)
      loadNamespace("rcintegritylive")
      old_library <- .libPaths()[[1L]]
      old_generation <- getOption("rcommons.active")$generation
      old_build <- getExportedValue("rcintegritylive", "build_id")()
      warnings <- character()
      value <- withCallingHandlers({
        if (operation == "update")
          rcommons::install(mode="cache", "rcintegritylive", project, version = "2.0.0", config = config)
        else rcommons::remove("rcintegritylive", project, config = config)
      }, warning = function(w) {
        warnings <<- c(warnings, conditionMessage(w))
        invokeRestart("muffleWarning")
      })
      current <- rcommons::catalog(project, config)
      paths <- get("rc_project_paths", asNamespace("rcommons"))(project, config)
      destination <- file.path(project, "stale-session-snapshot.rds")
      snapshot_error <- tryCatch({
        rcommons::snapshot(project, file = destination, config = config)
        "UNEXPECTED_SUCCESS"
      }, error = conditionMessage)
      checks <- rcommons::doctor(project, config)
      list(warnings = warnings, restart_required = isTRUE(attr(value, "restart_required")),
            previous_generation = old_generation, committed_generation = paths$generation,
            active_generation = getOption("rcommons.active")$generation,
            same_library = identical(.libPaths()[[1L]], old_library),
            old_entry_present = file.exists(file.path(old_library, "rcintegritylive", "DESCRIPTION")),
            original_build = old_build,
            running_build = getExportedValue("rcintegritylive", "build_id")(),
            catalog = current, snapshot_error = snapshot_error,
            snapshot_created = file.exists(destination),
            stale_reported = any(checks$check == "active-generation" & !checks$ok))
    }, list(project = project, config = config, operation = operation))
    expect_equal(length(result$warnings), 1L, info = operation)
    expect_match(result$warnings[[1L]], "new project generation was committed", info = operation)
    expect_match(result$warnings[[1L]], "Restart R", info = operation)
    expect_true(result$restart_required, info = operation)
    expect_false(identical(result$committed_generation, result$previous_generation), info = operation)
    expect_identical(result$active_generation, result$previous_generation, info = operation)
    expect_true(result$same_library, info = operation)
    expect_true(result$old_entry_present, info = operation)
    expect_identical(result$original_build, "old-build", info = operation)
    expect_identical(result$running_build, "old-build", info = operation)
    expect_match(result$snapshot_error, "older project generation", info = operation)
    expect_false(result$snapshot_created, info = operation)
    expect_true(result$stale_reported, info = operation)
    if (operation == "update") expect_identical(result$catalog$version, "2.0.0")
    else expect_equal(nrow(result$catalog), 0L)
    expect_identical(rc_test_ns("rc_hash_package")(old_record$path), old_record$hash)

    # The retained session was safe, and a genuinely fresh session now sees the
    # committed update/removal without requiring another mutation.
    fresh <- integrity_child(function(project, config, operation) {
      utils::getFromNamespace('rc_activate', 'rcommons')(project, config)
      if (operation == "update")
        getExportedValue("rcintegritylive", "build_id")()
      else requireNamespace("rcintegritylive", quietly = TRUE)
    }, list(project = project, config = config, operation = operation))
    if (operation == "update") expect_identical(fresh, "new-build")
    else expect_false(fresh)
  }
})

test_that("public mutations bootstrap the correct build when rcommons itself is cached", {
  skip_if_not_installed("callr")
  config <- rc_test_config()
  root <- dirname(config$cache)
  package_path <- normalizePath(getNamespaceInfo(asNamespace("rcommons"), "path"),
                                 winslash = "/")
  record <- cache_import(dirname(package_path), packages = "rcommons", config = config)
  bootstrap <- file.path(root, "cached-bootstrap")
  dir.create(bootstrap)
  rc_test_ns("rc_link_package")(record$path, file.path(bootstrap, "rcommons"))
  identity <- unname(tools::md5sum(file.path(package_path, "R", "rcommons.rdb")))
  project <- file.path(root, "self-hosted-project")
  result <- callr::r(function(input) {
    ns <- loadNamespace("rcommons", lib.loc = input$bootstrap)
    actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    stopifnot(identical(actual, normalizePath(input$artifact, winslash = "/")))
    stopifnot(identical(unname(tools::md5sum(file.path(actual, "R", "rcommons.rdb"))),
                         input$identity))
    # The cache and bootstrap alias both expose the real package name.
    rcommons::init(input$project, packages = character(), config = input$config,
                    activate = FALSE)
    list(path = actual, rows = nrow(rcommons::catalog(input$project, input$config)),
          marker = file.exists(file.path(input$project, ".rcommons")))
  }, args = list(input = list(bootstrap = bootstrap, artifact = record$path,
                              identity = identity, project = project, config = config)),
  libpath = unique(c(bootstrap, .libPaths())),
  user_profile = FALSE, system_profile = FALSE)
  expect_identical(basename(result$path), "rcommons")
  expect_identical(result$path, normalizePath(record$path, winslash = "/"))
  expect_equal(result$rows, 0L)
  expect_true(result$marker)
  expect_identical(rc_test_ns("rc_hash_package")(record$path), record$hash)
})
