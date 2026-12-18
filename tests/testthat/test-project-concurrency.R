test_that("a stale project writer is rejected and its retry preserves the winning update", {
  skip_if_not_installed("callr")
  config <- rc_test_config()
  root <- dirname(config$cache)
  withr::defer(rc_test_ns("rc_unlink_entry")(root))
  first_package <- rc_test_package("rcprojectconcurrentone")
  second_package <- rc_test_package("rcprojectconcurrenttwo")
  original_one <- cache_import(dirname(first_package), config = config)
  original_two <- cache_import(dirname(second_package), config = config)
  project <- rc_test_project(config)
  paths <- rc_test_ns("rc_project_paths")
  before <- paths(project, config)
  release <- file.path(root, "release-first-writer")
  retry <- file.path(root, "retry-second-writer")
  ready_one <- file.path(root, "ready-first-writer")
  ready_two <- file.path(root, "ready-second-writer")
  rejected <- file.path(root, "second-writer-result")

  package_path <- normalizePath(find.package("rcommons"), winslash = "/")
  code_hash <- unname(tools::md5sum(file.path(package_path, "R", "rcommons.rdb")))
  worker <- function(spec) {
    ns <- loadNamespace("rcommons", lib.loc = dirname(spec$package_path))
    actual_path <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    if (!identical(actual_path, spec$package_path) ||
        !identical(unname(tools::md5sum(file.path(actual_path, "R", "rcommons.rdb"))),
                     spec$code_hash))
      stop("Project subprocess loaded an unexpected rcommons build.")
    await <- function(path) {
      deadline <- Sys.time() + 60
      while (!file.exists(path)) {
        if (Sys.time() > deadline) stop("Project subprocess barrier timed out.")
        Sys.sleep(0.02)
      }
    }
    fault <- function(stage) {
      if (first_writer && identical(stage, "project_before_commit")) {
        writeLines("prepared and holding the project lock", ready)
        deadline <- Sys.time() + 60
        while (!file.exists(release)) {
          if (Sys.time() > deadline) stop("Project publication barrier timed out.")
          Sys.sleep(0.02)
        }
      }
      if (!first_writer && identical(stage, "project_before_lock"))
        writeLines("prepared against the old generation", ready)
    }
    # Mutation workers serialize this callback. Capturing a namespace object in
    # its environment could preload a different installed build during readRDS.
    environment(fault) <- list2env(list(first_writer = spec$first,
                                        ready = spec$ready, release = spec$release),
                                    parent = baseenv())
    options(rcommons.test.fault = fault)
    if (spec$first) {
      get("link", ns)(spec$package, spec$project, config = spec$config)
      return(get("catalog", ns)(spec$project, config = spec$config))
    }
    first_attempt <- tryCatch({
      get("link", ns)(spec$package, spec$project, config = spec$config)
      "UNEXPECTED_SUCCESS"
    }, error = conditionMessage)
    writeLines(first_attempt, spec$rejected)
    options(rcommons.test.fault = NULL)
    await(spec$retry)
    get("link", ns)(spec$package, spec$project, config = spec$config)
    list(rejected = first_attempt,
          catalog = get("catalog", ns)(spec$project, config = spec$config))
  }
  start <- function(first, name, ready) {
    spec <- list(first = first, package = name, project = project,
                  config = config, ready = ready, release = release,
                  retry = retry, rejected = rejected,
                  package_path = package_path, code_hash = code_hash)
    callr::r_bg(worker, args = list(spec = spec),
                  libpath = unique(c(dirname(package_path), .libPaths())),
                  user_profile = FALSE, system_profile = FALSE, supervise = TRUE)
  }
  await_parent <- function(path, process) {
    deadline <- Sys.time() + 30
    while (!file.exists(path)) {
      if (identical(path, ready_two) && file.exists(rejected))
        stop("Contender failed before reaching the lock barrier: ",
             paste(readLines(rejected), collapse = "\n"))
      if (!process$is_alive()) {
        result <- tryCatch(process$get_result(), error = conditionMessage)
        stop("Project subprocess exited before its barrier: ", paste(result, collapse = "\n"))
      }
      if (Sys.time() > deadline) stop("Timed out waiting for project subprocess.")
      Sys.sleep(0.02)
    }
  }
  finish <- function(process) {
    process$wait(timeout = 20000)
    if (process$is_alive()) stop("Project subprocess did not finish.")
    process$get_result()
  }

  first <- start(TRUE, "rcprojectconcurrentone", ready_one)
  withr::defer({if (first$is_alive()) first$kill_tree(); first$wait(timeout = 5000)})
  await_parent(ready_one, first)
  second <- start(FALSE, "rcprojectconcurrenttwo", ready_two)
  withr::defer({if (second$is_alive()) second$kill_tree(); second$wait(timeout = 5000)})
  await_parent(ready_two, second)
  # Both operations were prepared while the old generation remained current;
  # the first is paused with the lock and the second must wait for that lock.
  expect_identical(paths(project, config)$generation, before$generation)
  expect_equal(nrow(catalog(project, config)), 0L)
  expect_true(first$is_alive())
  expect_true(second$is_alive())
  writeLines("commit", release)
  winning <- finish(first)
  expect_identical(winning$package, "rcprojectconcurrentone")
  await_parent(rejected, second)
  expect_match(paste(readLines(rejected), collapse = "\n"),
                "project changed in another R session")
  expect_identical(catalog(project, config)$package, "rcprojectconcurrentone")
  writeLines("retry with current catalog", retry)
  retried <- finish(second)
  expect_match(retried$rejected, "project changed in another R session")
  expect_setequal(retried$catalog$package,
                    c("rcprojectconcurrentone", "rcprojectconcurrenttwo"))
  expect_setequal(retried$catalog$hash, c(original_one$hash, original_two$hash))
  generations <- list.dirs(before$generations, recursive = FALSE, full.names = FALSE)
  expect_equal(sum(grepl("^[0-9]{12}$", generations)), 3L)
  expect_false(any(startsWith(generations, ".staging-")))
  expect_true(all(cache_verify(config)$ok))
})

test_that("a delayed initialization cannot overwrite a newer initialized project", {
  skip_if_not_installed("callr")
  config <- rc_test_config()
  root <- dirname(config$cache)
  first_package <- rc_test_package("rcinitdelayed")
  second_package <- rc_test_package("rcinitwinner")
  cache_import(dirname(first_package), config = config)
  cache_import(dirname(second_package), config = config)
  project <- file.path(root, "new-project")
  ready <- file.path(root, "delayed-init-ready")
  release <- file.path(root, "release-delayed-init")
  package_path <- normalizePath(getNamespaceInfo(asNamespace("rcommons"), "path"),
                                 winslash = "/")
  code_hash <- unname(tools::md5sum(file.path(package_path, "R", "rcommons.rdb")))
  worker <- callr::r_bg(function(input) {
    ns <- loadNamespace("rcommons", lib.loc = dirname(input$package_path))
    actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    stopifnot(identical(actual, input$package_path))
    stopifnot(identical(unname(tools::md5sum(file.path(actual, "R", "rcommons.rdb"))),
                         input$code_hash))
    fault <- function(stage) {
      if (identical(stage, "project_before_lock")) {
        writeLines("selected initial packages against no committed generation", ready)
        deadline <- Sys.time() + 60
        while (!file.exists(release)) {
          if (Sys.time() > deadline) stop("Delayed initialization barrier timed out.")
          Sys.sleep(0.02)
        }
      }
    }
    environment(fault) <- list2env(list(ready = input$ready, release = input$release),
                                    parent = baseenv())
    options(rcommons.test.fault = fault)
    tryCatch({
      rcommons::init(input$project, packages = "rcinitdelayed", config = input$config,
                      activate = FALSE)
      "UNEXPECTED_SUCCESS"
    }, error = conditionMessage)
  }, args = list(input = list(package_path = package_path, code_hash = code_hash,
                              project = project, config = config, ready = ready,
                              release = release)),
  libpath = unique(c(dirname(package_path), .libPaths())),
  user_profile = FALSE, system_profile = FALSE, supervise = TRUE)
  withr::defer({if (worker$is_alive()) worker$kill_tree(); worker$wait(timeout = 5000)})
  deadline <- Sys.time() + 30
  while (!file.exists(ready)) {
    if (!worker$is_alive()) stop("Delayed initialization exited early: ", worker$get_result())
    if (Sys.time() > deadline) stop("Timed out waiting for delayed initialization.")
    Sys.sleep(0.02)
  }
  # A second session initializes and then changes the project before the first
  # session is allowed to acquire the lock. Its changes must not be discarded.
  init(project, packages = "rcinitwinner", config = config, activate = FALSE)
  link("rcinitdelayed", project, config = config)
  winning <- catalog(project, config)
  expect_setequal(winning$package, c("rcinitwinner", "rcinitdelayed"))
  winning_paths <- rc_test_ns("rc_project_paths")(project, config)
  writeLines("resume stale initialization", release)
  worker$wait(timeout = 20000)
  expect_false(worker$is_alive())
  expect_match(worker$get_result(), "project changed in another R session")
  expect_identical(catalog(project, config), winning)
  expect_identical(rc_test_ns("rc_project_paths")(project, config)$generation,
                    winning_paths$generation)
  generations <- list.dirs(winning_paths$generations, recursive = FALSE, full.names = FALSE)
  expect_equal(sum(grepl("^[0-9]{12}$", generations)), 2L)
  expect_false(any(startsWith(generations, ".staging-")))
  expect_true(all(cache_verify(config)$ok))
})
