test_that("GitHub roots leave the dependency cache available to pak", {
  eligible <- rc_test_ns("rc_pak_reuse_request")
  ref <- "github::blaserlab/blaseRtools@859a5a2"
  expect_true(eligible(c("plain", ref, "owner/repo", "pkg=github::org/repo/sub@branch")))
  for (other in c("pkg@1.0", "local::pkg", "cran::pkg", "owner/repo?source",
                  "url::https://example.org/pkg.tar.gz"))
    expect_false(eligible(c(ref, other)))

  project <- withr::local_tempdir()
  cfg <- commons_config(cache = file.path(project, "cache"), verbose = FALSE)
  records <- data.frame(package = "leaf", version = "1.0", path = project,
                        source = "cran::leaf@1.0", published = c("2", "1"),
                        hash = c(strrep("a", 64), strrep("b", 64)))
  local_mocked_bindings(
    rc_index_view = function(config) list(records = records),
    rc_current_records = function(project, config) records[2, , drop = FALSE],
    rc_pending_install = function(project, config, verbose, request, refs, reuse)
      list(refs = refs, reuse = reuse), .package = "rcommons")
  run <- function(packages = ref, dependencies = TRUE, upgrade = FALSE,
                  type = "auto", hash = NULL) {
    rc_test_ns("rc_install_set")(packages, project, dependencies, "auto", cfg,
                                  upgrade, type, FALSE, hash = hash)
  }
  request <- run()
  expect_identical(request$refs, ref)
  expect_identical(request$reuse$hash[1], records$hash[2])
  expect_true(nrow(run(c("owner/repo", "plain"))$reuse) > 0L)
  expect_null(run(upgrade = TRUE)$reuse)
  expect_null(run(dependencies = FALSE)$reuse)
  expect_null(run(type = "source")$reuse)
  expect_null(run(c(ref, "leaf@1.0"))$reuse)
  expect_null(run(c(ref, "leaf"), hash = c(leaf = records$hash[1]))$reuse)
})

test_that("only usable repository dependencies at the planned versions are offered", {
  select <- rc_test_ns("rc_pak_reuse")
  p <- withr::local_tempdir()
  packages <- c("actualName", "direct", "leaf", "bio", "old", "remote", "fork",
                "wrongRepo", "rcommons", "missing")
  plan <- data.frame(package = packages, version = "1.0", type = "standard")
  plan$type[c(1, 6)] <- "github"
  plan$type[c(4, 8)] <- "bioc"
  builds <- data.frame(package = packages, version = "1.0", path = p,
                       source = paste0("cran::", packages, "@1.0"))
  builds$version[5] <- "0.9"
  builds$source[4] <- "bioc::bio@1.0"
  builds$source[7] <- "fork=github::org/fork@abcdef"
  builds$path[10] <- file.path(p, "absent")
  builds <- builds[c(3, 3, seq_along(packages)), ]
  builds$path[1] <- file.path(p, "gone")
  builds$hash <- seq_len(nrow(builds))
  expect_equal(nrow(select(plan, builds)), 0L)
  attr(plan, "rcommons.requested_packages") <- c("actualName", "direct")
  hits <- select(plan, builds)
  expect_identical(hits$package, c("leaf", "bio"))
  expect_identical(hits$hash, c(2L, 6L))
})

test_that("a GitHub install preserves reused builds across scratch cleanup and resume", {
  project <- withr::local_tempdir()
  cfg <- commons_config(cache = file.path(project, "cache"), verbose = FALSE)
  root <- file.path(project, ".pending")
  base <- rc_test_ns("rc_project_paths")(project, cfg)$generation
  ref <- "github::blaserlab/blaseRtools@859a5a2"
  deps <- paste0("dep", seq_len(408))
  records <- data.frame(package = deps, version = "1.0", path = project,
                        source = paste0("standard::", deps, "@1.0"), hash = seq_along(deps))
  worker <- function(stage, refs, ..., reuse) {
    expect_identical(refs, ref)
    plan <- data.frame(package = c("blaseRtools", deps), version = "1.0",
                       type = c("github", rep("standard", length(deps))))
    attr(plan, "rcommons.requested_packages") <- "blaseRtools"
    dir.create(file.path(stage, "blaseRtools"))
    dir.create(file.path(stage, "_cache"))
    list(packages = "blaseRtools", metadata = plan,
         reused = rc_test_ns("rc_pak_reuse")(plan, reuse))
  }
  local_mocked_bindings(rc_stage_packages = worker, .package = "rcommons")
  run <- rc_test_ns("rc_pending_run")
  withr::local_options(list(rcommons.test.fault = function(at) stop(at)))
  expect_error(run(root, project, cfg, FALSE, list(base = base), ref, records), "install_staged")
  expect_error(run(root, project, cfg, FALSE, NULL, NULL, NULL), "install_ready")
  ready <- readRDS(file.path(root, "ready.rds"))
  expect_identical(ready$entries, "blaseRtools")
  expect_identical(ready$result$reused, records)
  expect_true(dir.exists(file.path(root, "pak-cache")))
})

test_that("the Unix worker offers links and records only builds pak did not replace", {
  skip_on_os("windows")
  p <- withr::local_tempdir()
  stage <- file.path(p, "stage")
  ref <- "github::owner/repo@abcdef"
  plan <- data.frame(package = c("actualName", "leaf", "rebuilt"),
                     type = c("github", "standard", "standard"), version = "1.0",
                     ref = c(ref, "leaf", "rebuilt"))
  attr(plan, "rcommons.requested_packages") <- "actualName"
  builds <- data.frame(package = plan$package, version = "1.0",
                       source = paste0("standard::", plan$package, "@1.0"),
                       path = file.path(p, plan$package))
  for (path in builds$path) dir.create(path)
  withr::local_options(list(repos = getOption("repos"), pkg.platforms = NULL, pkg.sysreqs = FALSE,
    pkg.sysreqs_db_update = FALSE, pkg.sysreqs_lookup_system = FALSE,
    pkg.include_linkingto = TRUE))
  secondary <- NULL
  local_mocked_bindings(
    rc_load_pak = function(...) NULL,
    rc_pak_plan = function(refs, ...) {
      expect_identical(refs, ref)
      plan
    },
    rc_pak_stage = function(metadata, stage, upgrade, dependencies, type, reference) {
      secondary <<- reference
      expect_identical(list.files(reference), c("leaf", "rebuilt"))
      expect_identical(Sys.readlink(file.path(reference, "leaf")), builds$path[2])
      for (name in c("actualName", "rebuilt", "_cache")) dir.create(file.path(stage, name))
      list(packages = "actualName", metadata = metadata)
    }, .package = "rcommons")
  expect_message(out <- rc_test_ns("rc_pak_worker")(ref, stage, character(),
    getOption("repos"), TRUE, FALSE, reuse = builds), "available to pak: 2")
  expect_identical(out$reused$package, "leaf")
  expect_false(dir.exists(secondary))
  expect_true(all(dir.exists(builds$path)))
})
