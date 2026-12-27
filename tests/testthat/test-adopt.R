# Use real installed fixtures. Copying from a temporary library lets the
# replacement tests control the exact bytes without writing through a link.
rc_adopt_fixture <- function(method = "copy", env = parent.frame()) {
  tmp <- if (.Platform$OS.type == "windows") dirname(tempdir()) else tempdir()
  root <- withr::local_tempdir(pattern = "", tmpdir = tmp, .local_envir = env)
  withr::defer(rc_test_ns("rc_unlink_entry")(root), envir = env)
  cfg <- commons_config(cache = file.path(root, "c"), library_root = file.path(root, "l"),
                        user = "t", link_method = method, verbose = FALSE)
  p <- file.path(root, "p")
  init(p, packages = character(), config = cfg, activate = FALSE, open = FALSE,
       git = FALSE, verbose = FALSE)
  p <- normalizePath(p, winslash = "/")
  paths <- function() rc_test_ns("rc_project_paths")(p, cfg)
  put <- function(name, ...) {
    source <- rc_test_package(name, ...)
    target <- file.path(paths()$library, name)
    if (file.exists(target)) rc_test_ns("rc_unlink_entry")(target)
    fs::dir_copy(source, target)
    target
  }
  list(p = p, cfg = cfg, paths = paths, put = put,
       run = function(dry = FALSE, config = cfg) adopt(p, config, dry_run = dry, verbose = FALSE))
}

test_that("the library warning stays compact and only suggests adoption when safe", {
  banner <- rc_test_ns("rc_external_banner")
  expect_identical(banner(list()), "")
  many <- banner(list(packages = paste0("pkg", 1:200)))
  expect_match(many, "200 packages installed outside rcommons", fixed = TRUE)
  expect_match(many, "and 194 more", fixed = TRUE)
  expect_false(grepl("pkg7", many, fixed = TRUE))
  locked <- banner(list(packages = "pkg", unsafe = "00LOCK-pkg"))
  expect_match(locked, "00LOCK-pkg", fixed = TRUE)
  expect_false(grepl("adopt(", locked, fixed = TRUE))
  expect_false(grepl("discard(", locked, fixed = TRUE))
  expect_match(many, "rcommons::discard()", fixed = TRUE)
})

test_that("activation detects external installs without publishing or changing the selection", {
  x <- rc_adopt_fixture()
  before <- x$paths()
  x$put("rcExt")
  dir.create(file.path(before$library, "_cache"))
  libs <- .libPaths()
  withr::local_libpaths(libs)
  withr::local_options(list(rcommons.active = NULL, rcommons.config = x$cfg,
                            repos = getOption("repos")))
  expect_message(rc_test_ns("startup")(x$cfg, project = x$p, verbose = FALSE), "rcExt")
  .libPaths(c(.libPaths(), libs))
  expect_error(install("rcExt", x$p, config = x$cfg, verbose = FALSE), "adopt")
  expect_error(remove("rcExt", x$p, config = x$cfg, verbose = FALSE), "adopt")
  preview <- x$run(TRUE)
  expect_identical(preview$package, "rcExt")
  expect_identical(preview$action, "publish")
  expect_equal(nrow(cache_catalog(x$cfg, verbose = FALSE)), 0L)
  expect_equal(nrow(catalog(x$p, x$cfg, verbose = FALSE)), 0L)
  expect_identical(x$paths()$generation, before$generation)
  out <- x$run()
  .libPaths(c(.libPaths(), libs))
  expect_identical(out$hash, preview$hash)
  expect_identical(getOption("rcommons.active")$generation, x$paths()$generation)
  expect_true(dir.exists(file.path(before$library, "rcExt")))
  expect_false(file.exists(file.path(x$paths()$library, "_cache")))
  expect_identical(snapshot(x$p, config = x$cfg, verify = TRUE, verbose = FALSE)$records$hash,
                   preview$hash)
  after <- x$paths()$generation
  expect_equal(nrow(x$run()), 0L)
  expect_identical(x$paths()$generation, after)
})

test_that("adoption prefers exact cache hits, preserves unrelated builds and checks replacements", {
  x <- rc_adopt_fixture()
  x$put("rcA")
  fixture <- dirname(rc_test_package("rcA"))
  x$put("rcB", imports = "rcA (>= 1.0.0)", library = fixture)
  cached <- cache_import(x$paths()$library, config = x$cfg, verbose = FALSE)
  reader <- x$cfg
  reader$write_cache <- FALSE
  expect_true(all(x$run(config = reader)$action == "reuse"))
  before <- x$paths()$generation
  x$put("rcA", "0.9.0")
  expect_error(x$run(), "rcB requires rcA")
  expect_identical(x$paths()$generation, before)
  expect_equal(nrow(cache_catalog(x$cfg, verbose = FALSE)), 2L)
  x$put("rcA", marker = "same version, different build")
  expect_error(x$run(config = reader), "No writable cache")
  change <- x$run()
  expect_identical(change$package, "rcA")
  expect_identical(change$change, "replace")
  expect_false(change$hash %in% cached$hash)
  now <- catalog(x$p, x$cfg, verbose = FALSE)
  expect_identical(now$hash[now$package == "rcB"], cached$hash[cached$package == "rcB"])
})

test_that("locks, incomplete installs and missing dependencies block publication", {
  x <- rc_adopt_fixture()
  initial <- x$paths()
  x$put("rcA")
  lock <- file.path(initial$library, "00LOCK-rcB")
  dir.create(lock)
  expect_error(x$run(), "00LOCK-rcB")
  expect_error(discard(x$p, x$cfg), "00LOCK-rcB")
  unlink(lock, recursive = TRUE)
  pkg <- file.path(initial$library, "rcB")
  dir.create(pkg)
  writeLines(c("Package: rcB", "Version: 1.0"), file.path(pkg, "DESCRIPTION"))
  expect_error(x$run(), "missing installed metadata")
  expect_error(discard(x$p, x$cfg), "missing installed metadata")
  file.remove(file.path(pkg, "DESCRIPTION"))
  unlink(pkg, recursive = TRUE)
  fixture <- dirname(rc_test_package("rcMissing"))
  x$put("rcB", imports = "rcMissing", library = fixture)
  expect_error(x$run(), "requires missing rcMissing")
  expect_equal(nrow(cache_catalog(x$cfg, verbose = FALSE)), 0L)
  expect_identical(x$paths()$generation, initial$generation)
  pending <- file.path(initial$generations, ".pending")
  dir.create(pending)
  expect_error(x$run(), "pending")
  expect_error(discard(x$p, x$cfg), "pending")
  expect_equal(nrow(discard(x$p, x$cfg, dry_run = TRUE, verbose = FALSE)), 2L)
  expect_true(dir.exists(pending))
})

test_that("a changed installation cannot be committed under an earlier hash", {
  x <- rc_adopt_fixture()
  initial <- x$paths()
  path <- x$put("rcA")
  withr::local_options(list(rcommons.worker = TRUE, rcommons.test.fault = function(at) {
    if (at == "project_before_commit") writeLines("changed", file.path(path, "extra"))
  }))
  expect_error(x$run(), "changed during adoption")
  expect_identical(x$paths()$generation, initial$generation)
  expect_true(file.exists(file.path(path, "extra")))
})

test_that("a late external installation stops an ordinary commit", {
  x <- rc_adopt_fixture()
  before <- x$paths()
  pkg <- rc_test_package("rcLate")
  withr::local_options(list(rcommons.worker = TRUE, rcommons.test.fault = function(at) {
    if (at == "project_before_commit") fs::dir_copy(pkg, file.path(before$library, "rcLate"))
  }))
  expect_error(rc_test_ns("rc_commit")(rc_test_ns("rc_empty_records")(), x$p, x$cfg,
                                       expected = before$generation), "rcLate")
  expect_identical(x$paths()$generation, before$generation)
  expect_true(dir.exists(file.path(before$library, "rcLate")))
})

test_that("a physical replacement of a Unix link can be adopted but foreign links cannot", {
  skip_on_os("windows")
  x <- rc_adopt_fixture("symlink")
  x$put("rcA")
  x$run()
  before <- file.path(x$paths()$library, "rcA")
  target <- Sys.readlink(before)
  expect_true(nzchar(target))
  x$put("rcA", "2.0.0")
  other <- file.path(x$paths()$library, "rcOther")
  expect_true(file.symlink(target, other))
  expect_error(x$run(), "rcOther")
  expect_error(discard(x$p, x$cfg), "rcOther")
  unlink(other)
  expect_error(install("rcA", x$p, config = x$cfg, verbose = FALSE), "adopt")
  expect_identical(x$run()$change, "replace")
  expect_true(nzchar(Sys.readlink(file.path(x$paths()$library, "rcA"))))
  expect_identical(rc_test_ns("rc_read_description")(target)[["Version"]], "1.0.0")
  expect_equal(nrow(x$run(TRUE)), 0L)
})

test_that("discard restores the current manifest and preserves the old library", {
  x <- rc_adopt_fixture()
  x$put("rcA")
  x$run()
  recorded <- catalog(x$p, x$cfg, verbose = FALSE)
  before <- x$paths()
  replaced <- x$put("rcA", marker = "same version, changed content")
  added <- x$put("rcB")
  dir.create(file.path(before$library, "_cache"))
  reader <- x$cfg
  reader$write_cache <- FALSE
  libs <- .libPaths()
  withr::local_libpaths(libs)
  withr::local_options(list(rcommons.active = NULL, rcommons.config = reader,
                            repos = getOption("repos")))
  expect_message(rc_test_ns("startup")(reader, project = x$p, verbose = FALSE), "discard")
  .libPaths(c(.libPaths(), libs))
  plan <- discard(x$p, reader, dry_run = TRUE, verbose = FALSE)
  expect_identical(plan$action[match(c("rcA", "rcB"), plan$package)], c("restore", "remove"))
  expect_identical(plan$catalog[plan$package == "rcA"], "1.0.0")
  expect_true(is.na(plan$catalog[plan$package == "rcB"]))
  expect_identical(x$paths()$generation, before$generation)
  expect_identical(discard(x$p, reader, verbose = FALSE), plan)
  .libPaths(c(.libPaths(), libs))
  after <- x$paths()
  expect_false(identical(before$generation, after$generation))
  expect_identical(getOption("rcommons.active")$generation, after$generation)
  expect_true(dir.exists(added) && dir.exists(replaced))
  expect_false(dir.exists(file.path(after$library, "rcB")))
  expect_identical(snapshot(x$p, config = reader, verify = TRUE, verbose = FALSE)$records$hash,
                   recorded$hash)
  expect_identical(cache_catalog(reader, verbose = FALSE)$hash, recorded$hash)
  expect_equal(nrow(discard(x$p, reader, verbose = FALSE)), 0L)
  expect_identical(x$paths()$generation, after$generation)
})

test_that("discard can return to an empty selection without adopting dependencies", {
  x <- rc_adopt_fixture()
  fixture <- dirname(rc_test_package("rcMissing"))
  x$put("rcB", imports = "rcMissing", library = fixture)
  expect_error(x$run(TRUE), "missing rcMissing")
  expect_identical(discard(x$p, x$cfg, verbose = FALSE)$action, "remove")
  expect_equal(nrow(cache_catalog(x$cfg, verbose = FALSE)), 0L)
  expect_length(list.files(x$paths()$library), 0L)
})

test_that("discard requests a restart for loaded additions after switching libraries", {
  x <- rc_adopt_fixture()
  x$put("rcLoadedExtra")
  libs <- .libPaths()
  withr::local_libpaths(libs)
  withr::local_options(list(rcommons.active = NULL, rcommons.config = x$cfg,
                            repos = getOption("repos")))
  expect_message(rc_test_ns("startup")(x$cfg, project = x$p, verbose = FALSE), "rcLoadedExtra")
  .libPaths(c(.libPaths(), libs))
  loadNamespace("rcLoadedExtra")
  withr::defer(unloadNamespace("rcLoadedExtra"))
  expect_warning(plan <- discard(x$p, x$cfg, verbose = FALSE), "Restart R")
  .libPaths(c(.libPaths(), libs))
  expect_true(attr(plan, "restart_required"))
  expect_identical(getOption("rcommons.active")$generation, x$paths()$generation)
  expect_false(dir.exists(file.path(x$paths()$library, "rcLoadedExtra")))
})

test_that("discard refuses changed external installs and stale sessions", {
  x <- rc_adopt_fixture()
  before <- x$paths()
  path <- x$put("rcA")
  withr::local_options(list(rcommons.active = list(project = x$p, generation = "stale")))
  expect_error(discard(x$p, x$cfg), "older generation")
  withr::local_options(list(rcommons.active = NULL, rcommons.worker = TRUE,
    rcommons.test.fault = function(at) {
      if (at == "project_before_commit") writeLines("changed", file.path(path, "extra"))
    }))
  expect_error(discard(x$p, x$cfg), "changed during discard")
  expect_identical(x$paths()$generation, before$generation)
  expect_true(file.exists(file.path(path, "extra")))
})

test_that("discard never substitutes a missing exact cache build", {
  x <- rc_adopt_fixture()
  x$put("rcA")
  x$run()
  before <- x$paths()
  x$put("rcA", "2.0.0")
  empty <- x$cfg
  empty$cache <- file.path(dirname(x$p), "empty")
  empty$write_cache <- FALSE
  expect_error(discard(x$p, empty), "Exact cached artifact is missing")
  expect_identical(x$paths()$generation, before$generation)
})

test_that("discard reinstates a replaced Unix symlink from its exact build", {
  skip_on_os("windows")
  x <- rc_adopt_fixture("symlink")
  x$put("rcA")
  x$run()
  target <- Sys.readlink(file.path(x$paths()$library, "rcA"))
  x$put("rcA", "2.0.0")
  plan <- discard(x$p, x$cfg, verbose = FALSE)
  expect_identical(plan$installed, "2.0.0")
  expect_identical(plan$catalog, "1.0.0")
  expect_identical(Sys.readlink(file.path(x$paths()$library, "rcA")), target)
})
