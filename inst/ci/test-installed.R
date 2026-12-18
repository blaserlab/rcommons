args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L) stop("Supply the identity.rds from check-installed.R.")
identity <- readRDS(args[[1L]])
.libPaths(identity$libpaths)
namespace <- loadNamespace("rcommons", lib.loc = dirname(identity$package_path))
actual_path <- normalizePath(getNamespaceInfo(namespace, "path"), winslash = "/")
stopifnot(identical(actual_path, identity$package_path))
actual <- unname(tools::md5sum(file.path(actual_path, names(identity$files))))
stopifnot(identical(actual, unname(identity$files)))
stopifnot(identical(unname(tools::md5sum(identity$tarball)), identity$tarball_md5))

Sys.setenv(RCOMMONS_TEST_INSTALLED_PATH = identity$package_path,
           RCOMMONS_TEST_IDENTITY_FILE = normalizePath(args[[1L]], winslash = "/"))
cat("Verified loaded namespace: ", actual_path, "\n", sep = "")
cat("Verified installed file checksums and built-tarball checksum.\n")
results <- testthat::test_package("rcommons", reporter = "summary",
                                  stop_on_failure = FALSE,
                                  stop_on_warning = FALSE)
summary <- as.data.frame(results)
atomic <- vapply(summary, is.atomic, logical(1))
utils::write.csv(summary[, atomic, drop = FALSE],
                 file.path(dirname(normalizePath(args[[1L]], winslash = "/")),
                           "test-summary.csv"), row.names = FALSE)
total <- function(column) {
  if (column %in% names(summary)) sum(summary[[column]], na.rm = TRUE) else 0L
}
cat(sprintf(paste0("Test cases: %d; assertions: %d (passed: %d, failed: %d); ",
                    "skipped cases: %d; warning results: %d; error cases: %d.\n"),
             nrow(summary), total("passed") + total("failed"), total("passed"),
             total("failed"), total("skipped"), total("warning"), total("error")))
if (total("failed") > 0L || total("error") > 0L) {
  stop("Installed-package tests failed; see test-summary.csv and the test log.",
       call. = FALSE)
}
