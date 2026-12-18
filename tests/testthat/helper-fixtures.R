rc_test_config <- function(...) {
  root <- tempfile("rcommons-test-")
  dir.create(root, recursive = TRUE)
  args <- list(cache = file.path(root, "cache"),
               library_root = file.path(root, "state"), user = "tester")
  dots <- list(...)
  args[names(dots)] <- dots
  withr::defer(try(rc_test_ns("rc_unlink_entry")(root), silent = TRUE),
              envir = testthat::teardown_env())
  do.call(commons_config, args)
}

rc_test_package <- function(name, version = "1.0.0", depends = NULL,
                            imports = NULL, linkingto = NULL, marker = version,
                            library = NULL, compiled = FALSE) {
  if (is.null(library)) library <- tempfile("fixture-library-")
  dir.create(library, recursive = TRUE, showWarnings = FALSE)
  src <- tempfile(paste0(name, "-source-"))
  dir.create(file.path(src, "R"), recursive = TRUE)
  d <- c(Package = name, Version = version, Title = "R Commons Test Fixture",
         Description = "A small deterministic fixture for integration tests.",
         Author = "R Commons Tests", Maintainer = "R Commons Tests <tests@example.org>",
         License = "MIT", Encoding = "UTF-8")
  if (!is.null(depends)) d <- c(d, Depends = paste(depends, collapse = ", "))
  if (!is.null(imports)) d <- c(d, Imports = paste(imports, collapse = ", "))
  if (!is.null(linkingto)) d <- c(d, LinkingTo = paste(linkingto, collapse = ", "))
  write.dcf(as.data.frame(as.list(d), stringsAsFactors = FALSE), file.path(src, "DESCRIPTION"))
  writeLines("export(build_id)", file.path(src, "NAMESPACE"))
  writeLines(paste0("build_id <- function() ", paste(deparse(marker), collapse = "\n")),
             file.path(src, "R", "fixture.R"))
  if (compiled) {
    dir.create(file.path(src, "src"))
    writeLines(c('#include <R.h>', '#include <Rinternals.h>',
                 'SEXP fixture_answer(void) { return ScalarInteger(42); }'),
               file.path(src, "src", "fixture.c"))
    writeLines(c("export(build_id)", paste0("useDynLib(", name, ")")), file.path(src, "NAMESPACE"))
  }
  log <- system2(file.path(R.home("bin"), "R"),
                 c("CMD", "INSTALL", "--no-test-load", "--no-multiarch",
                   paste0("--library=", shQuote(library)), shQuote(src)),
                 stdout = TRUE, stderr = TRUE)
  if (!is.null(attr(log, "status")) && attr(log, "status") != 0L)
    stop(paste(log, collapse = "\n"))
  file.path(normalizePath(library, winslash = "/"), name)
}

rc_test_project <- function(config = rc_test_config(), packages = character(), path = NULL) {
  if (is.null(path)) path <- tempfile("rcommons-project-")
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
  init(path, packages = packages, config = config, activate = FALSE)
  normalizePath(path, winslash = "/")
}

rc_test_ns <- function(name) get(name, envir = asNamespace("rcommons"), inherits = FALSE)

rc_cache_fixture <- function(config, library, name, version, ...) {
  rc_test_package(name, version, library = library, ...)
  cache_import(library, packages = name, config = config)
}
