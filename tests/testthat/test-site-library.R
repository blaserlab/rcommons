test_that("site configuration survives profiles and does not seed project roots", {
  expect_error(commons_config(site_library = tempfile()), "site_library")
  site <- dirname(rc_test_package("rcSiteOnly"))
  cfg <- rc_test_config(site_library = site)
  expect_identical(rc_test_ns("rc_profile_arguments")(cfg)$site_library, site)
  cache_import(site, config = cfg)
  project <- rc_test_project(cfg, packages = NULL)
  expect_length(rc_test_ns("rc_current_records")(project, cfg)$package, 0L)
  withr::local_options(list(rcommons.active = NULL, rcommons.config = NULL,
                            repos = getOption("repos")))
  before <- .libPaths()
  withr::defer(.libPaths(before, include.site = FALSE))
  profile <- tempfile()
  write_profile(profile, cfg)
  withr::local_dir(project)
  source(profile, local = TRUE)
  expect_identical(.libPaths(), c(getOption("rcommons.active")$project_library, site, .Library))
  expect_identical(dirname(find.package("rcSiteOnly")), site)
  install("rcSiteOnly", project, config = cfg)
  expect_identical(dirname(find.package("rcSiteOnly")), .libPaths()[1L])
  expect_identical(rc_test_ns("rc_current_records")(project, cfg)$package, "rcSiteOnly")
  cfg$site_library <- NULL
  rc_activate(project, cfg)
  expect_identical(.libPaths(), c(.libPaths()[1L], .Library))
})

test_that("worker prefers site pak and can fall back to project-only pak", {
  site <- dirname(rc_test_package("pak", "0.11.3"))
  project_lib <- dirname(rc_test_package("pak", "0.11.2"))
  cfg <- rc_test_config(site_library = site)
  state <- rc_test_ns(".rc_state")
  before <- state$bootstrap
  withr::defer(state$bootstrap <- before)
  state$bootstrap <- c(dirname(find.package("rcommons")), .Library)
  withr::local_options(list(rcommons.config = cfg,
                            rcommons.active = list(project_library = project_lib)))
  expect_identical(startup_status()$pak_worker$version, "0.11.3")
  if (!length(find.package("pak", lib.loc = state$bootstrap, quiet = TRUE))) {
    options(rcommons.config = NULL)
    expect_identical(startup_status()$pak_worker$version, "0.11.2")
    options(rcommons.active = NULL)
    expect_false(startup_status()$pak_worker$ok)
    expect_match(startup_status()$pak_worker$error, "cannot find pak")
  }
})
