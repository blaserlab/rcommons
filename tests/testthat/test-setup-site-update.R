test_that("updating the installed site uses saved defaults and preserves surrounding R", {
  dir <- withr::local_tempdir()
  withr::local_dir(dir)
  cache <- file.path(dir, "cache")
  dir.create(cache)
  login <- unname(Sys.info()[["user"]])
  repos <- c(CRAN = "file:///custom", lab = "file:///our-lab")
  site <- setup_site(cache, path = "Rprofile.site", repos = repos,
                     cache_policy = "hybrid", publishers = c(login, "second"),
                     project_guard = "enforce", base_project = "~/my-base",
                     protected_paths = c("~/data", "~/reference"), verbose = FALSE)
  read <- rc_test_ns("rc_profile_read")
  settings <- rc_test_ns("rc_site_settings")
  before <- 'stop("do not execute the site profile")\r\n'
  after <- 'options(width = 100)\r\n'
  original <- paste0(before, paste(readLines(site), collapse = "\r\n"), "\r\n", after)
  writeBin(charToRaw(original), site)
  withr::local_envvar(c(R_PROFILE = site, R_BIOC_VERSION = "3.23"))
  withr::local_options(list(rcommons.config = list(cache = "wrong", write_cache = cache)))
  proposal <- setup_site(bioc_version = "3.24", verbose = FALSE)
  expect_identical(basename(proposal), "Rprofile.site.proposed")
  expect_identical(read(site), original)
  expect_identical(Sys.getenv("R_BIOC_VERSION"), "3.23")
  expect_identical(rc_test_ns("rc_profile_merge")(read(proposal), NULL), paste0(before, after))
  s <- settings(read(proposal))
  expect_identical(s$cache_policy, "hybrid")
  expect_identical(s$publishers, c(login, "second"))
  expect_identical(s$repos, repos)
  expect_identical(s$project_guard, "enforce")
  expect_identical(s$base_project, "~/my-base")
  expect_identical(s$protected_paths, c("~/data", "~/reference"))
  series <- as.character(getRversion()[1, 1:2])
  expect_identical(s$bioc_version, stats::setNames("3.24", series))
  expect_error(setup_site(bioc_version = "3.24"), "already exists")
})

test_that("a pre-9027 site block can be upgraded without restating settings", {
  dir <- withr::local_tempdir()
  p <- setup_site(dir, path = tempfile(), cache_policy = "shared", verbose = FALSE)
  read <- rc_test_ns("rc_profile_read")
  old <- sub(",[[:space:]]*bioc_version = NULL\\)", ")", read(p))
  expect_false(grepl("bioc_version", old))
  writeBin(charToRaw(old), p)
  out <- setup_site(from = p, path = tempfile(), bioc_version = "3.24", verbose = FALSE)
  s <- rc_test_ns("rc_site_settings")(read(out))
  expect_identical(s$cache_policy, "shared")
  expect_identical(unname(s$bioc_version), "3.24")
  expect_identical(read(p), old)
})

test_that("explicit changes can clear settings and leave other R series intact", {
  dir <- withr::local_tempdir()
  path <- tempfile()
  read <- rc_test_ns("rc_profile_read")
  settings <- rc_test_ns("rc_site_settings")
  setup_site(dir, path = path, publishers = "alice", repos = c(lab = "file:///lab"),
             bioc_version = c("99.8" = "3.22"), verbose = FALSE)
  original <- read(path)
  expect_error(setup_site(from = path, path = path), "already exists")
  new <- setup_site(from = path, path = path, overwrite = TRUE, repos = NULL,
                    publishers = character(), bioc_version = "3.24", verbose = FALSE)
  expect_identical(read(attr(new, "backup")), original)
  s <- settings(read(new))
  expect_null(s$repos)
  expect_identical(s$publishers, character())
  expect_identical(s$bioc_version[["99.8"]], "3.22")
  expect_identical(s$bioc_version[[as.character(getRversion()[1, 1:2])]], "3.24")
  same <- setup_site(from = path, path = path, overwrite = TRUE, verbose = FALSE)
  expect_null(attr(same, "backup"))
  new_cache <- withr::local_tempdir()
  out <- setup_site(from = path, path = tempfile(), cache = new_cache,
                    bioc_version = NULL, verbose = FALSE)
  expect_null(settings(read(out))$bioc_version)
  expect_identical(settings(read(out))$cache, rc_test_ns("rc_normalize")(new_cache))
})

test_that("unrecognized or executable settings fail before any write", {
  dir <- withr::local_tempdir()
  path <- setup_site(dir, path = tempfile(), verbose = FALSE)
  read <- rc_test_ns("rc_profile_read")
  text <- read(path)
  out <- tempfile()
  withr::local_options(list(rc_probe = FALSE))
  for (bad in list("options(width = 80)", paste(text, text, sep = "\n"),
                   sub("local({", "local({ options(rc_probe = TRUE)", text, fixed = TRUE),
                   sub("character(0)", "options(rc_probe = TRUE)", text, fixed = TRUE))) {
    writeBin(charToRaw(bad), path)
    expect_error(setup_site(from = path, path = out))
    expect_false(getOption("rc_probe"))
    expect_false(file.exists(out))
    expect_identical(read(path), bad)
  }
  writeBin(charToRaw(text), path)
  writeLines("options(width = 80)", out)
  expect_error(setup_site(from = path, path = out, overwrite = TRUE), "Unmanaged")
  expect_identical(readLines(out), "options(width = 80)")
})

test_that("the shared template and its root survive a policy-only edit", {
  skip_on_os("windows")
  root <- withr::local_tempdir()
  Sys.chmod(root, "0700")
  cache <- file.path(root, "cache")
  dir.create(cache)
  site <- setup_site(cache, path = tempfile(), template = "example/lab-templates",
                     template_root = root, verbose = FALSE)
  out <- setup_site(from = site, path = tempfile(), project_guard = "warn", verbose = FALSE)
  s <- rc_test_ns("rc_site_settings")(rc_test_ns("rc_profile_read")(out))
  expect_identical(s$template, "example/lab-templates")
  expect_identical(s$template_root, normalizePath(root))
  expect_identical(s$project_guard, "warn")
})
