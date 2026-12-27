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
                        source = c("cran::leaf@1.0", "repository:RSPM::leaf@1.0"),
                        published = c("2", "1"),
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
  plan <- data.frame(package = c("blaseRtools", "leaf"), version = "1.0",
                     type = c("github", "standard"))
  attr(plan, "rcommons.requested_packages") <- "blaseRtools"
  hit <- rc_test_ns("rc_pak_reuse")(plan, request$reuse)
  expect_identical(hit$hash, records$hash[2])
  expect_identical(hit$source, records$source[2])
  expect_true(nrow(run(c("owner/repo", "plain"))$reuse) > 0L)
  expect_null(run(upgrade = TRUE)$reuse)
  expect_null(run(dependencies = FALSE)$reuse)
  expect_null(run(type = "source")$reuse)
  expect_null(run(c(ref, "leaf@1.0"))$reuse)
  expect_null(run(c(ref, "leaf"), hash = c(leaf = records$hash[1]))$reuse)
})

test_that("imported builds match repository dependencies without changing provenance", {
  select <- rc_test_ns("rc_pak_reuse")
  p <- withr::local_tempdir()
  packages <- c("BSgenome.Drerio.UCSC.danRer11", "monocle3", "zoo")
  versions <- c("1.4.2", "1.4.27", "1.9-1")
  sources <- c("installed::BSgenome.Drerio.UCSC.danRer11@1.4.2",
               "https://github.com/cole-trapnell-lab/monocle3",
               "repository:RSPM::zoo@1.9-1")
  records <- data.frame(package = packages, version = versions, source = sources,
                        path = p, hash = letters[1:3])
  plan <- data.frame(package = c("blaseRtools", packages),
                     version = c("0.0.0.9212", versions),
                     type = c("github", "bioc", "standard", "cran"))
  attr(plan, "rcommons.requested_packages") <- "blaseRtools"
  expect_identical(select(plan, records), records)
  # The same name appearing as an explicit remote cannot be reused via
  # a second, ordinary repository edge in the dependency graph.
  mixed <- rbind(plan, data.frame(package = "zoo", version = "1.9-1", type = "git"))
  attr(mixed, "rcommons.requested_packages") <- "blaseRtools"
  expect_identical(select(mixed, records)$package, packages[1:2])
  # The same cached URL cannot satisfy an explicit remote in the plan.
  plan$type[3] <- "github"
  expect_identical(select(plan, records)$package, packages[c(1, 3)])
  plan$version[2] <- "1.4.3"
  expect_identical(select(plan, records)$package, "zoo")
})

test_that("staging keeps exact cache versions as dependencies and preserves other refs", {
  p <- withr::local_tempdir()
  req <- rc_test_ns("rc_pak_request")(c("top", "github::org/repo@abcdef"))
  withr::defer(unlink(req$directory, recursive = TRUE))
  root <- read.dcf(file.path(req$directory, "DESCRIPTION"))
  expect_identical(unname(root[1, "Config/Needs/rcommons"]), "top")
  plan <- data.frame(package = c("zoo", "bio", "plain", "top", "other"),
                     type = c("cran", "bioc", "standard", "standard", "standard"),
                     version = c("1.9-1", "1.2", "3.0", "4.0", "5.0"))
  pins <- paste0(plan$type, "::", plan$package, "@", plan$version)
  attr(plan, "rcommons.pak_refs") <- c(req$refs, pins)
  directory <- file.path(p, "constraints")
  refs <- rc_test_ns("rc_pak_reuse_refs")(plan, plan[1:3, ], directory)
  proxy <- paste0("deps::", normalizePath(directory, winslash = "/"))
  expect_identical(refs, c(req$refs, pins[4:5], proxy))
  imports <- read.dcf(file.path(directory, "DESCRIPTION"))[1, "Imports"]
  expect_identical(unname(imports), "zoo (== 1.9-1), bio (== 1.2), plain (== 3.0)")
})

test_that("only usable repository dependencies at the planned versions are offered", {
  select <- rc_test_ns("rc_pak_reuse")
  p <- withr::local_tempdir()
  packages <- c("actualName", "direct", "leaf", "bio", "old", "remote", "archive",
                "localPkg", "rcommons", "missing", "unknown")
  plan <- data.frame(package = packages, version = "1.0", type = "standard")
  plan$type[c(1, 6)] <- "github"
  plan$type[4] <- "bioc"
  plan$type[7:8] <- c("url", "local")
  plan$version[11] <- NA_character_
  builds <- data.frame(package = packages, version = "1.0", path = p,
                       source = paste0("cran::", packages, "@1.0"))
  builds$version[5] <- "0.9"
  builds$source[4] <- "bioc::bio@1.0"
  builds$source[3] <- ""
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
                        source = paste0("repository:RSPM::", deps, "@1.0"), hash = seq_along(deps))
  worker <- function(stage, refs, ..., reuse) {
    expect_identical(refs, ref)
    plan <- data.frame(package = c("blaseRtools", deps), version = "1.0",
                       type = c("github", rep("standard", length(deps))))
    attr(plan, "rcommons.requested_packages") <- "blaseRtools"
    attr(plan, "rcommons.pak_refs") <- c(ref, paste0("standard::", deps, "@1.0"))
    hits <- rc_test_ns("rc_pak_reuse")(plan, reuse)
    directory <- tempfile()
    on.exit(unlink(directory, recursive = TRUE))
    request <- rc_test_ns("rc_pak_reuse_refs")(plan, hits, directory)
    expect_identical(request, c(ref, paste0("deps::", normalizePath(directory, winslash = "/"))))
    desc <- read.dcf(file.path(directory, "DESCRIPTION"))[1, ]
    constraints <- rc_test_ns("rc_parse_dependencies")(desc, "test", strrep("a", 64))
    expect_identical(constraints$package, deps)
    expect_true(all(constraints$op == "==" & constraints$version == "1.0"))
    dir.create(file.path(stage, "blaseRtools"))
    dir.create(file.path(stage, "_cache"))
    list(packages = "blaseRtools", metadata = plan, reused = hits)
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
  attr(plan, "rcommons.pak_refs") <- c(ref, "standard::leaf@1.0", "standard::rebuilt@1.0")
  builds <- data.frame(package = plan$package, version = "1.0",
                       source = paste0("installed::", plan$package, "@1.0"),
                       path = file.path(p, plan$package))
  for (path in builds$path) dir.create(path)
  withr::local_options(list(repos = getOption("repos"), pkg.platforms = NULL, pkg.sysreqs = FALSE,
    pkg.sysreqs_db_update = FALSE, pkg.sysreqs_lookup_system = FALSE,
    pkg.include_linkingto = TRUE))
  secondary <- constraints <- NULL
  local_mocked_bindings(
    rc_load_pak = function(...) NULL,
    rc_pak_plan = function(refs, ...) {
      expect_identical(refs, ref)
      plan
    },
    rc_pak_stage = function(metadata, stage, upgrade, dependencies, type, reference) {
      secondary <<- reference
      refs <- attr(metadata, "rcommons.pak_refs")
      expect_identical(refs[1], ref)
      expect_length(refs, 2L)
      constraints <<- sub("^deps::", "", refs[2])
      expect_true(file.exists(file.path(constraints, "DESCRIPTION")))
      expect_identical(list.files(reference), c("leaf", "rebuilt"))
      expect_identical(Sys.readlink(file.path(reference, "leaf")), builds$path[2])
      for (name in c("actualName", "rebuilt", "_cache")) dir.create(file.path(stage, name))
      list(packages = "actualName", metadata = metadata)
    }, .package = "rcommons")
  expect_message(out <- rc_test_ns("rc_pak_worker")(ref, stage, character(),
    getOption("repos"), TRUE, FALSE, reuse = builds), "available to pak: 2")
  expect_identical(out$reused$package, "leaf")
  expect_false(dir.exists(secondary))
  expect_false(dir.exists(constraints))
  expect_true(all(dir.exists(builds$path)))
})
