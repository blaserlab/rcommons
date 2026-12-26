# Deliberately separate from the offline regression suite.
main <- function() {
  if (!identical(tolower(Sys.getenv("RCOMMONS_NETWORK_TESTS")), "true")) {
    stop("Set RCOMMONS_NETWORK_TESTS=true to authorize this network test.")
  }
  artifacts <- Sys.getenv("RCOMMONS_CI_ARTIFACTS")
  identity_file <- file.path(artifacts, "identity.rds")
  if (!file.exists(identity_file)) stop("Run inst/ci/check-installed.R first.")
  identity <- readRDS(identity_file)
  .libPaths(identity$libpaths)
  ns <- loadNamespace("rcommons", lib.loc = dirname(identity$package_path))
  actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
  stopifnot(identical(actual, identity$package_path))
  stopifnot(identical(unname(tools::md5sum(file.path(actual, names(identity$files)))),
                      unname(identity$files)))
  if (!requireNamespace("pak", quietly = TRUE)) stop("Install pak before this test.")

  logfile <- file.path(artifacts, "pak-smoke.log")
  connection <- file(logfile, "wt")
  sink(connection, split = TRUE)
  on.exit({ sink(); close(connection) }, add = TRUE)
  root <- tempfile("rcommons-pak-smoke-")
  dir.create(root)
  old_environment <- Sys.getenv(c("R_PKG_CACHE_DIR", "PKG_PACKAGE_CACHE_DIR"), unset = NA_character_)
  Sys.setenv(R_PKG_CACHE_DIR = file.path(root, "pak-download-cache"))
  Sys.unsetenv("PKG_PACKAGE_CACHE_DIR")
  old_options <- options(pkg.package_cache_dir = NULL, pkg.cache_dir = NULL,
    pkg.metadata_cache_dir = NULL, pkg.sysreqs = FALSE,
    pkg.sysreqs_db_update = FALSE, pkg.sysreqs_lookup_system = FALSE,
    pkg.use_bioconductor = FALSE)
  on.exit({
    Sys.unsetenv(names(old_environment)[is.na(old_environment)])
    if (any(!is.na(old_environment)))
      do.call(Sys.setenv, as.list(old_environment[!is.na(old_environment)]))
    options(old_options)
  }, add = TRUE)
  on.exit({
    # Only this disposable, owned tree is made writable for cleanup.
    entries <- c(root, list.files(root, recursive = TRUE, full.names = TRUE,
                                  all.files = TRUE, include.dirs = TRUE,
                                  no.. = TRUE))
    Sys.chmod(entries, mode = "0700", use_umask = FALSE)
    unlink(root, recursive = TRUE)
  }, add = TRUE)
  cfg <- utils::getFromNamespace('commons_config', 'rcommons')(
    cache = file.path(root, "cache"), library_root = file.path(root, "user_project")
  )
  options(repos = cfg$repos)
  project <- file.path(root, "project")
  dir.create(project)
  rcommons::init(project, packages = character(), config = cfg, activate = FALSE)
  rcommons::install(c("cran::crayon", "cran::cli"), project = project, mode = "new", config = cfg)
  first <- rcommons::catalog(project, config = cfg)
  stopifnot(all(c("crayon", "cli") %in% first$package))
  stopifnot(get("rc_project_catalog_check", ns)(get("rc_project_paths", ns)(project, cfg))$ok)
  stopifnot(!file.exists(file.path(project, ".Rprofile")))

  second_project <- file.path(root, "second-project")
  dir.create(second_project)
  rcommons::init(second_project, packages = character(), config = cfg, activate = FALSE)
  rcommons::install(mode = "cache", c("crayon", "cli"), project = second_project, config = cfg)
  second <- rcommons::catalog(second_project, config = cfg)
  stopifnot(identical(first$hash[first$package == "crayon"],
                      second$hash[second$package == "crayon"]))
  stopifnot(identical(first$hash[first$package == "cli"],
                      second$hash[second$package == "cli"]))
  manifest <- file.path(root, "manifest.rds")
  rcommons::snapshot(project, file = manifest, config = cfg)
  rcommons::restore(manifest, project = second_project, config = cfg)
  restored <- rcommons::catalog(second_project, config = cfg)
  stopifnot(identical(first$hash[first$package == "crayon"],
                      restored$hash[restored$package == "crayon"]))
  stopifnot(identical(first$hash[first$package == "cli"],
                      restored$hash[restored$package == "cli"]))
  # Record the actual public-pak plan. cli has compiled code, so examining its
  # downloaded archive below distinguishes a binary from a local source build.
  plan <- get("rc_pak_plan", ns)(c("cran::crayon", "cran::cli"))
  plan <- plan[plan$type != "deps", , drop = FALSE]
  binary_plan <- plan[plan$package == "cli", , drop = FALSE]
  stopifnot(nrow(binary_plan) == 1L, binary_plan$platform != "source",
    binary_plan$version == first$version[first$package == "cli"])
  plan_table <- plan[, c("package", "version", "platform", "type"), drop = FALSE]
  plan_table$urls <- vapply(plan$sources, paste, character(1), collapse = "; ")
  utils::write.table(plan_table, file.path(artifacts, "pak-binary-plan.tsv"),
                       sep = "\t", quote = TRUE, row.names = FALSE)
  print(plan_table)
  # A downloaded archive with a URL and a non-source platform is distinct
  # from pak's archive of a package it compiled locally. Verify the compiled
  # bytes themselves match the selected immutable package.
  downloads <- pak::cache_list(package = "cli")
  stopifnot(all(c("fullpath", "url", "platform", "version") %in% names(downloads)))
  cli_record <- first[first$package == "cli", , drop = FALSE]
  downloads <- downloads[!is.na(downloads$url) & nzchar(downloads$url) &
    !is.na(downloads$platform) & downloads$platform != "source" &
    downloads$version == cli_record$version, , drop = FALSE]
  stopifnot(nrow(downloads) >= 1L)
  archive <- downloads$fullpath[[1L]]
  unpacked <- file.path(root, "downloaded-binary")
  dir.create(unpacked)
  header <- readBin(archive, "raw", n = 4L)
  if (identical(header[1:2], as.raw(c(0x50, 0x4b)))) {
    utils::unzip(archive, exdir = unpacked)
  } else {
    utils::untar(archive, exdir = unpacked)
  }
  binary_root <- file.path(unpacked, "cli")
  description <- read.dcf(file.path(binary_root, "DESCRIPTION"))
  stopifnot("Built" %in% colnames(description),
    identical(unname(description[1L, "NeedsCompilation"]), "yes"))
  dlls <- list.files(file.path(binary_root, "libs"), recursive = TRUE,
    pattern = "[.](so|dll|dylib)$")
  stopifnot(length(dlls) >= 1L)
  archived_hashes <- unname(tools::md5sum(file.path(binary_root, "libs", dlls)))
  installed_hashes <- unname(tools::md5sum(file.path(cli_record$path, "libs", dlls)))
  stopifnot(!anyNA(archived_hashes), identical(archived_hashes, installed_hashes))
  cat("Downloaded binary archive DLLs match the installed immutable cache.\n")
  print(pak::cache_summary())
  print(downloads[, c("url", "platform", "version"), drop = FALSE])

  # pak's progress/metadata display can itself load a bootstrap version of
  # cli. A fresh process proves that the committed project activates and its
  # native binary loads without weakening the loaded-package guardrail.
  probe_input <- file.path(root, "load-probe.rds")
  probe_script <- file.path(root, "load-probe.R")
  saveRDS(list(identity = identity, project = second_project, config = cfg,
    records = restored), probe_input)
  writeLines(c(
    "input <- readRDS(commandArgs(trailingOnly = TRUE)[[1L]])",
    ".libPaths(input$identity$libpaths)",
    "ns <- loadNamespace('rcommons', lib.loc = dirname(input$identity$package_path))",
    "actual <- normalizePath(getNamespaceInfo(ns, 'path'), winslash = '/')",
    "stopifnot(identical(actual, input$identity$package_path))",
    "stopifnot(identical(unname(tools::md5sum(file.path(actual, names(input$identity$files)))), unname(input$identity$files)))",
    "utils::getFromNamespace('rc_activate', 'rcommons')(input$project, config = input$config)",
    "for (name in c('crayon', 'cli')) {",
    "  package <- loadNamespace(name)",
    "  loaded <- normalizePath(getNamespaceInfo(package, 'path'), winslash = '/')",
    "  selected <- normalizePath(input$records$path[input$records$package == name], winslash = '/')",
    "  stopifnot(identical(loaded, selected))",
    "}",
    "stopifnot(identical(crayon::strip_style(crayon::red('ok')), 'ok'))",
    "stopifnot(identical(cli::ansi_strip(cli::col_red('ok')), 'ok'))",
    "cat('Fresh process loaded the selected crayon and compiled cli builds.\\n')"
  ), probe_script)
  output <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
    c("--vanilla", shQuote(probe_script), shQuote(probe_input)), stdout = TRUE, stderr = TRUE))
  cat(paste(output, collapse = "\n"), "\n")
  stopifnot(is.null(attr(output, "status")) || identical(attr(output, "status"), 0L))
  cat("Real pak binary installation, cache reuse, and exact restore passed.\n")
  print(utils::sessionInfo())
}
main()
