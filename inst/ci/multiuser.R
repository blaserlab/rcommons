# Companion for multiuser.sh. All state lives in the supplied disposable root.
main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) < 2L) stop("Expected action and disposable test root.")
  action <- args[[1L]]
  root <- normalizePath(args[[2L]], winslash = "/", mustWork = TRUE)
  bootstrap <- file.path(root, "bootstrap-lib")

  assert_build <- function(identity) {
    ns <- loadNamespace("rcommons", lib.loc = bootstrap)
    actual <- normalizePath(getNamespaceInfo(ns, "path"), winslash = "/")
    stopifnot(identical(actual, normalizePath(file.path(bootstrap, "rcommons"),
                                            winslash = "/")))
    stopifnot(identical(unname(tools::md5sum(file.path(actual, names(identity$files)))),
                        unname(identity$files)))
  }

  if (identical(action, "prepare")) {
    if (length(args) != 3L) stop("prepare needs the installed build identity file.")
    identity <- readRDS(args[[3L]])
    .libPaths(identity$libpaths)
    db <- utils::installed.packages(lib.loc = identity$libpaths)
    db <- db[!duplicated(db[, "Package"]), , drop = FALSE]
    rownames(db) <- db[, "Package"]
    deps <- tools::package_dependencies("rcommons", db = db,
                                        which = c("Depends", "Imports", "LinkingTo"),
                                        recursive = TRUE)[[1L]]
    packages <- setdiff(unique(c("rcommons", deps)), "R")
    packages <- packages[!db[packages, "Priority"] %in% c("base", "recommended")]
    dir.create(bootstrap)
    for (package in packages) {
      path <- normalizePath(find.package(package, lib.loc = identity$libpaths),
                            winslash = "/")
      target <- file.path(bootstrap, package)
      dir.create(target)
      entries <- list.files(path, full.names = TRUE, all.files = TRUE, no.. = TRUE)
      ok <- file.copy(entries, target, recursive = TRUE,
                       copy.mode = TRUE, copy.date = TRUE)
      if (!all(ok)) stop("Unable to copy bootstrap package: ", package)
    }
    files <- c(bootstrap, list.files(bootstrap, recursive = TRUE, full.names = TRUE,
                                    all.files = TRUE, include.dirs = TRUE, no.. = TRUE))
    Sys.chmod(files, mode = "0755", use_umask = FALSE)
    .libPaths(c(bootstrap, .Library))
    assert_build(identity)
    saveRDS(identity, file.path(root, "bootstrap-identity.rds"), version = 2L)
    Sys.chmod(file.path(root, "bootstrap-identity.rds"), "0644")
    return(invisible(TRUE))
  }

  .libPaths(c(bootstrap, .Library))
  assert_build(readRDS(file.path(root, "bootstrap-identity.rds")))
  cache <- file.path(root, "shared", "cache")
  project <- file.path(root, "shared", "project")
  consumer <- action %in% c("consume", "unlink", "writer2_publish", "writer2_verify")
  readonly <- action %in% c("consume", "unlink")
  user_project <- file.path(root, if (consumer) "consumer-home" else "publisher-home", "user_project")
  cfg <- utils::getFromNamespace('commons_config', 'rcommons')(cache = cache, library_root = user_project,
                                  write_cache = if (readonly) FALSE else cache)
  evidence <- file.path(root, "shared", "expectations.rds")
  writer2_evidence <- file.path(root, "writer2-evidence.rds")
  writer1_evidence <- file.path(root, "shared", "writer1-evidence.rds")

  bytes <- function(path) {
    files <- sort(list.files(path, recursive = TRUE, full.names = TRUE,
                              all.files = TRUE, no.. = TRUE))
    files <- files[!dir.exists(files)]
    out <- unname(tools::md5sum(files))
    names(out) <- substring(files, nchar(path) + 2L)
    out
  }

  export_paths <- function() {
    get("rc_project_paths", envir = asNamespace("rcommons"))(project, cfg)
  }

  assert_export <- function() {
    paths <- export_paths()
    check <- get("rc_project_catalog_check", envir = asNamespace("rcommons"))(paths)
    stopifnot(isTRUE(check$ok))
    stopifnot(identical(readRDS(paths$manifest), readRDS(paths$project_manifest)))
    invisible(paths$project_export)
  }

  expect_catalog_warning <- function(code) {
    messages <- character()
    value <- withCallingHandlers(force(code), rcommons_catalog_warning = function(w) {
      messages <<- c(messages, conditionMessage(w))
      invokeRestart("muffleWarning")
    })
    stopifnot(length(messages) >= 1L,
      any(grepl("private committed library remains usable", messages, fixed = TRUE)))
    invisible(value)
  }

  assert_export_preserved <- function(expected) {
    stopifnot(identical(bytes(expected$project_export), expected$export_bytes))
  }

  assert_peer_catalog_access <- function(expected) {
    paths <- c(dirname(expected$project_export), expected$project_export,
      file.path(expected$project_export, c("catalog.tsv", "manifest.rds", "dependencies.tsv")))
    stopifnot(all(file.access(paths, mode = 4L) == 0L),
               all(file.access(paths, mode = 2L) != 0L))
  }

  assert_preserved <- function(expected) {
    current <- bytes(cache)
    stopifnot(all(names(expected) %in% names(current)))
    stopifnot(identical(current[names(expected)], expected))
  }

  assert_sealed <- function() {
    records <- rcommons::cache_catalog(config = cfg, verify = TRUE)
    for (artifact in unique(dirname(records$path))) {
      entries <- c(artifact, list.files(artifact, recursive = TRUE,
        full.names = TRUE, all.files = TRUE, include.dirs = TRUE, no.. = TRUE))
      modes <- as.integer(file.info(entries)$mode)
      stopifnot(!anyNA(modes), all(bitwAnd(modes, strtoi("222", 8L)) == 0L))
    }
    invisible(records)
  }

  assert_writer_access <- function() {
    stopifnot(identical(as.integer(Sys.umask()), 2L))
    stopifnot(file.access(cache, mode = 2L) == 0L)
    stopifnot(file.access(file.path(cache, cfg$runtime, ".staging"), mode = 2L) == 0L)
    stopifnot(file.access(file.path(cache, cfg$runtime, ".publish.lock"), mode = 2L) == 0L)
  }

  fixture <- function(version, library, name = "rcmultiuser", marker = version) {
    src <- tempfile("rcommons-permission-source-")
    dir.create(file.path(src, "R"), recursive = TRUE)
    dir.create(library, recursive = TRUE, showWarnings = FALSE)
    d <- data.frame(Package = name, Version = version,
                    Title = "Temporary Multiuser Fixture",
                    Description = "Temporary fixture for cache permissions.",
                    Author = "R Commons Tests",
                    Maintainer = "R Commons Tests <tests@example.org>",
                    License = "MIT", stringsAsFactors = FALSE)
    write.dcf(d, file.path(src, "DESCRIPTION"))
    writeLines("export(build_id)", file.path(src, "NAMESPACE"))
    writeLines(paste0("build_id <- function() ", dQuote(marker, q = FALSE)),
                file.path(src, "R", "fixture.R"))
    log <- system2(file.path(R.home("bin"), "R"),
                     c("CMD", "INSTALL", "--no-test-load", "--no-multiarch",
                       paste0("--library=", shQuote(library)), shQuote(src)),
                     stdout = TRUE, stderr = TRUE)
    if (!is.null(attr(log, "status")) && attr(log, "status") != 0L) {
      stop(paste(log, collapse = "\n"))
    }
  }

  if (identical(action, "publish")) {
    library <- file.path(root, "publisher-home", "fixture-library")
    fixture("1.0.0", library)
    rcommons::cache_import(library, config = cfg)
    fixture("2.0.0", library)
    rcommons::cache_import(library, config = cfg)
    rcommons::init(project, config = cfg, activate = FALSE)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$version[catalog$package == "rcmultiuser"], "2.0.0"))
    exported <- assert_export()
    saveRDS(list(catalog = catalog, cache_bytes = bytes(cache),
                 user_key = cfg$user_key, project_bytes = bytes(project),
                 project_export = exported, export_bytes = bytes(exported)),
             evidence, version = 2L)
    Sys.chmod(evidence, "0644")
    Sys.chmod(file.path(project, ".rcommons"), "0644")
    cat("Publisher created two immutable builds and a shared project.\n")
  } else if (identical(action, "consume")) {
    expected <- readRDS(evidence)
    stopifnot(!identical(cfg$user_key, expected$user_key))
    stopifnot(file.access(cache, mode = 2L) != 0L)
    stopifnot(!suppressWarnings(file.create(file.path(cache, "consumer-must-not-write"))))
    stopifnot(file.access(project, mode = 2L) != 0L)
    expect_catalog_warning(rcommons::init(project, config = cfg, activate = FALSE))
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$hash[catalog$package == "rcmultiuser"],
                        expected$catalog$hash[expected$catalog$package == "rcmultiuser"]))
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "2.0.0"))
    stopifnot(identical(bytes(cache), expected$cache_bytes))
    stopifnot(identical(bytes(project), expected$project_bytes))
    stopifnot(!dir.exists(export_paths()$project_export))
    assert_export_preserved(expected)
    stopifnot(!file.exists(file.path(project, ".Rprofile")))
    cat("Read-only consumer initialized and loaded the publisher's cached build.\n")
  } else if (identical(action, "unlink")) {
    expected <- readRDS(evidence)
    expect_catalog_warning(rcommons::remove("rcmultiuser", project = project, config = cfg))
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(!"rcmultiuser" %in% catalog$package)
    stopifnot(identical(bytes(cache), expected$cache_bytes))
    stopifnot(identical(bytes(project), expected$project_bytes))
    assert_export_preserved(expected)
    cat("Consumer removal preserved every cached file.\n")
  } else if (identical(action, "verify")) {
    expected <- readRDS(evidence)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$hash, expected$catalog$hash))
    stopifnot(identical(bytes(cache), expected$cache_bytes))
    assert_export()
    assert_export_preserved(expected)
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "2.0.0"))
    cat("Publisher's project and cache remain intact.\n")
  } else if (identical(action, "writer2_publish")) {
    assert_writer_access()
    original <- readRDS(evidence)
    stopifnot(nrow(rcommons::catalog(project, config = cfg)) == 0L)
    assert_preserved(original$cache_bytes)
    assert_sealed()

    library <- file.path(root, "consumer-home", "fixture-library")
    fixture("3.0.0", library)
    fixture("1.0.0", library, name = "rcsharedwriter")
    imported <- rcommons::cache_import(library,
      packages = c("rcmultiuser", "rcsharedwriter"), config = cfg)
    rcommons::install(mode = "cache", c("rcmultiuser", "rcsharedwriter"), project = project, config = cfg)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$version[catalog$package == "rcmultiuser"], "3.0.0"))
    stopifnot(identical(catalog$version[catalog$package == "rcsharedwriter"], "1.0.0"))
    exported <- assert_export()
    assert_export_preserved(original)
    assert_peer_catalog_access(original)
    assert_preserved(original$cache_bytes)
    assert_sealed()
    saveRDS(list(catalog = catalog, imported = imported, cache_bytes = bytes(cache),
                 user_key = cfg$user_key, project_export = exported,
                 export_bytes = bytes(exported)), writer2_evidence, version = 2L)
    Sys.chmod(writer2_evidence, "0644")
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "3.0.0"))
    stopifnot(identical(getExportedValue("rcsharedwriter", "build_id")(), "1.0.0"))
    cat("Second writer published a new package and version under umask 0002.\n")
  } else if (identical(action, "writer1_publish")) {
    assert_writer_access()
    original <- readRDS(evidence)
    second <- readRDS(writer2_evidence)
    stopifnot(!identical(cfg$user_key, second$user_key))
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$hash, original$catalog$hash))
    assert_export_preserved(second)
    assert_export_preserved(original)
    assert_peer_catalog_access(second)
    assert_preserved(second$cache_bytes)
    assert_sealed()

    # The second account created this package/version container. Its inherited
    # group/setgid permissions must permit the first account to publish another
    # same-version build without changing the second account's artifact.
    version_parent <- file.path(cache, cfg$runtime, "rcsharedwriter", "1.0.0")
    stopifnot(file.access(version_parent, mode = 2L) == 0L)
    stopifnot(bitwAnd(as.integer(file.info(version_parent)$mode), strtoi("2000", 8L)) != 0L)
    library <- file.path(root, "publisher-home", "fixture-library")
    fixture("4.0.0", library)
    fixture("1.0.0", library, name = "rcsharedwriter", marker = "publisher variant")
    imported <- rcommons::cache_import(library,
      packages = c("rcmultiuser", "rcsharedwriter"), config = cfg)
    other_hash <- second$imported$hash[second$imported$package == "rcsharedwriter"]
    own_hash <- imported$hash[imported$package == "rcsharedwriter"]
    stopifnot(length(other_hash) == 1L, length(own_hash) == 1L,
               !identical(other_hash, own_hash))
    selected <- c(rcmultiuser = imported$hash[imported$package == "rcmultiuser"],
                   rcsharedwriter = other_hash)
    rcommons::install(mode = "cache", names(selected), project = project, hash = selected, config = cfg)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$version[catalog$package == "rcmultiuser"], "4.0.0"))
    stopifnot(identical(catalog$hash[catalog$package == "rcsharedwriter"], other_hash))
    exported <- assert_export()
    assert_export_preserved(second)
    assert_preserved(second$cache_bytes)
    assert_sealed()
    saveRDS(list(catalog = catalog, imported = imported, cache_bytes = bytes(cache),
                 project_export = exported, export_bytes = bytes(exported)),
             writer1_evidence, version = 2L)
    Sys.chmod(writer1_evidence, "0644")
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "4.0.0"))
    stopifnot(identical(getExportedValue("rcsharedwriter", "build_id")(), "1.0.0"))
    cat("First writer published into the second writer's container and loaded its original build.\n")
  } else if (identical(action, "writer2_verify")) {
    assert_writer_access()
    second <- readRDS(writer2_evidence)
    first <- readRDS(writer1_evidence)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$hash, second$catalog$hash))
    stopifnot(identical(bytes(cache), first$cache_bytes))
    assert_export()
    assert_export_preserved(second)
    assert_export_preserved(first)
    assert_peer_catalog_access(first)
    visible <- assert_sealed()
    stopifnot(all(first$imported$hash %in% visible$hash))
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "3.0.0"))
    stopifnot(identical(getExportedValue("rcsharedwriter", "build_id")(), "1.0.0"))
    cat("Second writer sees new artifacts while its own project keeps its selected builds.\n")
  } else if (identical(action, "writer1_verify")) {
    first <- readRDS(writer1_evidence)
    catalog <- rcommons::catalog(project, config = cfg)
    stopifnot(identical(catalog$hash, first$catalog$hash))
    stopifnot(identical(bytes(cache), first$cache_bytes))
    assert_export()
    assert_export_preserved(first)
    assert_export_preserved(readRDS(writer2_evidence))
    assert_peer_catalog_access(readRDS(writer2_evidence))
    assert_preserved(readRDS(evidence)$cache_bytes)
    assert_sealed()
    utils::getFromNamespace('rc_activate', 'rcommons')(project, config = cfg)
    stopifnot(identical(getExportedValue("rcmultiuser", "build_id")(), "4.0.0"))
    stopifnot(identical(getExportedValue("rcsharedwriter", "build_id")(), "1.0.0"))
    cat("Both projects remain independent and every earlier cached file is unchanged.\n")
  } else stop("Unknown action: ", action)
}
main()
