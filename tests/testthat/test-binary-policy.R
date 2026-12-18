# These repositories contain only metadata. The real pak solver resolves
# Windows binary candidates on every CI host; no package is downloaded and
# no platform simulation is used to install incompatible code.
rc_binary_repository <- function() {
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  root <- tempfile("rc-binary-policy-")
  dir.create(root)
  withr::defer(unlink(root, recursive = TRUE), envir = testthat::teardown_env())
  repository <- file.path(root, "repository")
  source <- file.path(repository, "src", "contrib")
  rminor <- paste(R.version$major, strsplit(R.version$minor, ".", fixed = TRUE)[[1L]][1L], sep = ".")
  binary <- file.path(repository, "bin", "windows", "contrib", rminor)
  dir.create(source, recursive = TRUE)
  dir.create(binary, recursive = TRUE)
  entry <- function(package, version, imports = NA_character_, binary = FALSE,
                       depends = "R (>= 4.1.0)") {
    data.frame(Package = package, Version = version, Depends = depends,
      Imports = imports, NeedsCompilation = "yes",
      Built = if (binary) paste0("R ", getRversion(),
        "; x86_64-w64-mingw32; 2026-01-01 00:00:00 UTC; windows") else NA_character_,
      stringsAsFactors = FALSE)
  }
  source_entries <- list(
    entry("rcBinaryChoice", "2.0.0"),
    entry("rcBinaryDep", "2.0.0"),
    entry("rcBinaryApp", "1.0.0", "rcBinaryDep (>= 2.0.0)"),
    entry("rcOnlySource", "1.0.0"),
    entry("rcBinaryRuntime", "1.0.0"),
    entry("rcBinaryHeavy", "2.0.0"), entry("rcBinaryWithSource", "2.0.0"),
    entry("rcBinaryAges", "3.0.0"), entry("rcBinaryHyphen", "2.0.0"))
  binary_entries <- list(
    entry("rcBinaryChoice", "1.0.0", binary = TRUE),
    entry("rcBinaryDep", "1.0.0", binary = TRUE),
    entry("rcBinaryApp", "1.0.0", "rcBinaryDep (>= 2.0.0)", binary = TRUE),
    entry("rcBinaryRuntime", "1.0.0", binary = TRUE, depends = "R (>= 99.0.0)"),
    entry("rcBinaryHeavy", "1.0.0", paste0("rcBinaryLeaf", 1:6, collapse = ", "), binary = TRUE),
    entry("rcBinaryWithSource", "1.0.0", paste(c("rcOnlySource", paste0("rcBinaryLeaf", 1:6)), collapse = ", "), binary = TRUE),
    entry("rcBinaryAges", "2.0.0", "rcBinaryDep (>= 2.0.0)", binary = TRUE),
    entry("rcBinaryHyphen", "1.0-1", paste0("rcBinaryLeaf", 1:6, collapse = ", "), binary = TRUE))
  for (name in paste0("rcBinaryLeaf", 1:6)) {
    source_entries[[length(source_entries) + 1L]] <- entry(name, "1.0.0")
    binary_entries[[length(binary_entries) + 1L]] <- entry(name, "1.0.0", binary = TRUE)
  }
  write.dcf(do.call(rbind, source_entries), file.path(source, "PACKAGES"))
  write.dcf(do.call(rbind, binary_entries), file.path(binary, "PACKAGES"))
  # A second repository supplies the older binary. CRAN-like repositories
  # normally expose one version per package/platform in each index.
  older <- file.path(root, "older-repository")
  older_source <- file.path(older, "src", "contrib")
  older_binary <- file.path(older, "bin", "windows", "contrib", rminor)
  dir.create(older_source, recursive = TRUE)
  dir.create(older_binary, recursive = TRUE)
  old_dependencies <- paste0("rcBinaryLeaf", 1:6, collapse = ", ")
  write.dcf(entry("rcBinaryAges", "1.0.0", old_dependencies), file.path(older_source, "PACKAGES"))
  write.dcf(entry("rcBinaryAges", "1.0.0", old_dependencies, binary = TRUE), file.path(older_binary, "PACKAGES"))
  # A repository actually named CRAN prevents pak from adding its default
  # public CRAN mirror. Disable Bioconductor and OS metadata lookups as well.
  uri <- paste0("file://", if (.Platform$OS.type == "windows") "/" else "",
                  normalizePath(repository, winslash = "/"))
  older_uri <- paste0("file://", if (.Platform$OS.type == "windows") "/" else "",
                        normalizePath(older, winslash = "/"))
  withr::local_envvar(c(R_PKG_CACHE_DIR = file.path(root, "pak-cache"),
    PKG_USE_BIOCONDUCTOR = "false", PKG_SYSREQS = "false",
    PKG_SYSREQS_DB_UPDATE = "false", PKG_SYSREQS_LOOKUP_SYSTEM = "false"),
    .local_envir = parent.frame())
  withr::local_options(list(repos = c(CRAN = uri, Older = older_uri),
    pkg.platforms = c("x86_64-w64-mingw32", "source"),
    pkg.r_versions = as.character(getRversion()),
    pkg.use_bioconductor = FALSE, pkg.sysreqs = FALSE,
    pkg.sysreqs_db_update = FALSE, pkg.sysreqs_lookup_system = FALSE,
    pkg.include_linkingto = TRUE, pak.no_extra_messages = TRUE),
    .local_envir = parent.frame())
  list(root = root, repo = uri)
}

rc_binary_plan <- function(...) {
  plan <- rc_test_ns("rc_pak_plan")(...)
  plan[plan$type != "deps", , drop = FALSE]
}

test_that("default planning selects an older binary over a newer source", {
  rc_binary_repository()
  plan <- rc_binary_plan("rcBinaryChoice")
  expect_identical(plan$package, "rcBinaryChoice")
  expect_identical(plan$version, "1.0.0")
  expect_false(identical(plan$platform, "source"))
  expect_true(any(grepl("/bin/windows/", plan$sources[[1L]], fixed = TRUE)))
  expect_true("standard::rcBinaryChoice@1.0.0" %in% attr(plan, "rcommons.pak_refs"))

  # Repository-qualified references keep their source constraint and binary
  # preference, including pak's public per-package query parameters.
  qualified <- rc_binary_plan("standard::rcBinaryChoice?reinstall")
  expect_identical(qualified$version, "1.0.0")
  expect_false(identical(qualified$platform, "source"))

  newest <- rc_binary_plan("rcBinaryChoice", upgrade = TRUE)
  expect_identical(newest$version, "2.0.0")
  expect_identical(newest$platform, "source")
  forced <- rc_binary_plan("rcBinaryChoice", type = "source")
  expect_identical(forced$version, "2.0.0")
  expect_identical(forced$platform, "source")
  # Restoring the caller's platforms prevents a source request from changing
  # later automatic plans in the same process.
  expect_identical(getOption("pkg.platforms"), c("x86_64-w64-mingw32", "source"))
  per_package <- rc_binary_plan("rcBinaryChoice?source")
  expect_identical(per_package$version, "2.0.0")
  expect_identical(per_package$platform, "source")
})

test_that("source fallback respects exact versions, dependencies, and R compatibility", {
  rc_binary_repository()
  exact <- rc_binary_plan("rcBinaryChoice@2.0.0")
  expect_identical(exact$version, "2.0.0")
  expect_identical(exact$platform, "source")
  binary_exact <- rc_binary_plan("rcBinaryChoice@1.0.0")
  expect_identical(binary_exact$version, "1.0.0")
  expect_false(identical(binary_exact$platform, "source"))

  source_only <- rc_binary_plan("rcOnlySource")
  expect_identical(source_only$package, "rcOnlySource")
  expect_identical(source_only$platform, "source")
  required <- rc_binary_plan("rcBinaryApp")
  expect_setequal(required$package, c("rcBinaryApp", "rcBinaryDep"))
  expect_false(required$platform[required$package == "rcBinaryApp"] == "source")
  expect_identical(required$version[required$package == "rcBinaryDep"], "2.0.0")
  expect_identical(required$platform[required$package == "rcBinaryDep"], "source")
  incompatible <- rc_binary_plan("rcBinaryRuntime")
  expect_identical(incompatible$platform, "source")

  roots_only <- rc_binary_plan("rcBinaryApp", dependencies = FALSE)
  expect_identical(roots_only$package, "rcBinaryApp")
  expect_false(identical(roots_only$platform, "source"))
  expect_error(rc_binary_plan(c("rcBinaryApp", "rcBinaryDep@1.0.0")),
                 "Could not solve package dependencies", fixed = TRUE)
})

test_that("mixed explicit local sources constrain the binary preference plan", {
  context <- rc_binary_repository()
  source <- file.path(context$root, "explicit source")
  dir.create(file.path(source, "R"), recursive = TRUE)
  write.dcf(data.frame(Package = "rcExplicitApp", Version = "3.0.0",
    Title = "Explicit Source Fixture", Description = "Exercises package identity.",
    License = "MIT", Imports = "rcBinaryChoice (>= 2.0.0)"),
    file.path(source, "DESCRIPTION"))
  writeLines("", file.path(source, "NAMESPACE"))
  local_ref <- paste0("local::", normalizePath(source, winslash = "/"))
  plan <- rc_binary_plan(c("rcBinaryChoice", local_ref))
  expect_setequal(plan$package, c("rcExplicitApp", "rcBinaryChoice"))
  expect_identical(plan$type[plan$package == "rcExplicitApp"], "local")
  expect_identical(plan$ref[plan$package == "rcExplicitApp"], local_ref)
  expect_identical(plan$version[plan$package == "rcBinaryChoice"], "2.0.0")
  expect_identical(plan$platform[plan$package == "rcBinaryChoice"], "source")
  roots_only <- rc_binary_plan(c("rcBinaryChoice", local_ref), dependencies = FALSE)
  expect_identical(roots_only$version[roots_only$package == "rcBinaryChoice"], "1.0.0")
  expect_false(roots_only$platform[roots_only$package == "rcBinaryChoice"] == "source")
})

test_that("invalid upgrade and type requests fail before mutation", {
  config <- rc_test_config()
  project <- rc_test_project(config)
  expect_error(install("example", project, config = config, upgrade = NA),
                 "upgrade must be TRUE or FALSE", fixed = TRUE)
  expect_error(install("example", project, config = config, type = "binary-only"),
                 "arg.*should be one of")
  expect_equal(nrow(catalog(project, config)), 0L)
})

test_that("binary preference survives pak's dependency-count cost tradeoff", {
  rc_binary_repository()
  all_binary <- rc_binary_plan("rcBinaryHeavy")
  expect_identical(all_binary$version[all_binary$package == "rcBinaryHeavy"], "1.0.0")
  expect_equal(nrow(all_binary), 7L)
  expect_true(all(all_binary$platform != "source"))

  mixed <- rc_binary_plan(c("rcBinaryHeavy", "rcOnlySource"))
  expect_identical(mixed$version[mixed$package == "rcBinaryHeavy"], "1.0.0")
  expect_identical(mixed$package[mixed$platform == "source"], "rcOnlySource")
  expect_setequal(attr(mixed, "rcommons.requested_packages"), c("rcBinaryHeavy", "rcOnlySource"))
  expect_true(any(grepl("rcBinaryHeavy@1.0.0", attr(mixed, "rcommons.pak_refs"), fixed = TRUE)))

  required_source <- rc_binary_plan("rcBinaryWithSource")
  expect_identical(required_source$version[required_source$package == "rcBinaryWithSource"], "1.0.0")
  expect_false(required_source$platform[required_source$package == "rcBinaryWithSource"] == "source")
  expect_identical(required_source$package[required_source$platform == "source"], "rcOnlySource")

  # The newest binary is incompatible with the exact second root; an older
  # binary remains a feasible alternative to the newest source version.
  older <- rc_binary_plan(c("rcBinaryAges", "rcBinaryDep@1.0.0"))
  expect_identical(older$version[older$package == "rcBinaryAges"], "1.0.0")
  expect_true(all(older$platform != "source"))
  hyphen <- rc_binary_plan("rcBinaryHyphen")
  expect_identical(hyphen$version[hyphen$package == "rcBinaryHyphen"], "1.0-1")
  expect_true("standard::rcBinaryHyphen@1.0-1" %in% attr(hyphen, "rcommons.pak_refs"))
})

test_that("only recognized dependency failures allow a source preference fallback", {
  unavailable <- rc_test_ns("rc_pak_unavailable")
  expect_true(unavailable(simpleError("Could not solve package dependencies:\n* pkg: Can't find package called pkg.")))
  expect_true(unavailable(simpleError("Could not solve package dependencies:\n* pkg: Can't install dependency dep")))
  expect_false(unavailable(simpleError("unexpected worker failure")))
  expect_false(unavailable(simpleError("Could not solve package dependencies:\n* pkg: Can't install dependency dep: HTTP 503")))
  expect_false(unavailable(simpleError("Could not solve package dependencies:\n* pkg: Can't install dependency dep: checksum mismatch")))
  expect_false(unavailable(simpleError("Could not solve package dependencies:\n* pkg: missing value where TRUE/FALSE needed")))
})

test_that("transport failures during binary feasibility are propagated", {
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  withr::local_options(list(pkg.platforms = c("x86_64-w64-mingw32", "source")))
  count <- 0L
  testthat::local_mocked_bindings(
    pkg_deps = function(...) {
      count <<- count + 1L
      if (count > 1L)
        stop("Could not solve package dependencies:\nCan't install dependency rcProbe: HTTP 503")
      data.frame(package = "rcProbe", ref = "rcProbe", version = "2.0.0",
        platform = "source", type = "standard", direct = FALSE)
    },
    meta_list = function(...) data.frame(package = "rcProbe", version = "1.0.0",
      platform = "x86_64-w64-mingw32"), .package = "pak")
  expect_error(rc_test_ns("rc_pak_plan")("rcProbe"), "HTTP 503", fixed = TRUE)
  expect_identical(count, 2L)
})

test_that("explicit source overrides skip binary metadata probes", {
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  withr::local_options(list(pkg.platforms = c("x86_64-w64-mingw32", "source")))
  testthat::local_mocked_bindings(
    pkg_deps = function(...) data.frame(package = "rcProbe", ref = "rcProbe", version = "2.0.0",
      platform = "source", type = "standard", direct = FALSE),
    meta_list = function(...) stop("must not probe an explicit source override"), .package = "pak")
  plan <- rc_test_ns("rc_pak_plan")("rcProbe?source")
  expect_identical(plan$platform, "source")
  plan <- rc_test_ns("rc_pak_plan")("rcProbe", type = "source")
  expect_identical(plan$platform, "source")
})

test_that("exhausting the binary preference bound is an error", {
  skip_if_not_installed("pak", minimum_version = "0.11.2")
  withr::local_options(list(pkg.platforms = c("x86_64-w64-mingw32", "source")))
  count <- 0L
  testthat::local_mocked_bindings(
    pkg_deps = function(...) {
      count <<- count + 1L
      if (count > 1L)
        stop("Could not solve package dependencies:\nCan't install dependency rcProbe")
      data.frame(package = "rcProbe", ref = "rcProbe", version = "2000.0.0",
        platform = "source", type = "standard", direct = FALSE)
    },
    meta_list = function(...) data.frame(package = "rcProbe",
      version = paste0(seq_len(1025L), ".0.0"), platform = "x86_64-w64-mingw32"),
    .package = "pak")
  expect_error(rc_test_ns("rc_pak_plan")("rcProbe"),
    "exceeded 1024 feasibility checks. No packages were installed", fixed = TRUE)
  expect_identical(count, 1024L)
})
