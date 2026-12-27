# Build and test an installed artifact. This script is deliberately independent
# of devtools::load_all(), the working tree's namespace, and package version alone.
args <- commandArgs(trailingOnly = TRUE)
source_root <- normalizePath(if (length(args)) args[[1L]] else ".",
                             winslash = "/", mustWork = TRUE)
if (!identical(unname(read.dcf(file.path(source_root, "DESCRIPTION"))[1L, "Package"]),
               "rcommons")) stop("The source directory must contain rcommons.")

output <- if (length(args) > 1L) args[[2L]] else Sys.getenv("RCOMMONS_CI_ARTIFACTS")
if (!nzchar(output)) output <- tempfile("rcommons-ci-", tmpdir = dirname(source_root))
dir.create(output, recursive = TRUE, showWarnings = FALSE)
output <- normalizePath(output, winslash = "/", mustWork = TRUE)
if (identical(output, source_root) || startsWith(output, paste0(source_root, "/"))) {
  stop("Place CI artifacts outside the source directory to avoid recursive builds.")
}

run_command <- function(command, arguments, logfile) {
  status <- system2(command, arguments, stdout = logfile, stderr = logfile)
  if (status != 0L) {
    cat(readLines(logfile, warn = FALSE), sep = "\n")
    stop("Command failed; see ", logfile, call. = FALSE)
  }
}

dependencies <- .libPaths()
rbin <- file.path(R.home("bin"), "R")
rscript <- file.path(R.home("bin"), "Rscript")
oldwd <- setwd(output)
run_command(rbin, c("CMD", "build", "--no-manual",
                    shQuote(source_root)), file.path(output, "build.log"))
setwd(oldwd)

version <- read.dcf(file.path(source_root, "DESCRIPTION"))[1L, "Version"]
tarball <- file.path(output, paste0("rcommons_", version, ".tar.gz"))
if (!file.exists(tarball)) stop("The expected source tarball was not produced.")
library <- file.path(output, "library")
dir.create(library, showWarnings = FALSE)
run_command(rbin, c("CMD", "INSTALL", "--install-tests", "--no-multiarch",
                    paste0("--library=", shQuote(library)), shQuote(tarball)),
            file.path(output, "install.log"))

package_path <- normalizePath(file.path(library, "rcommons"), winslash = "/")
files <- c("DESCRIPTION", "NAMESPACE", "R/rcommons", "R/rcommons.rdb",
           "R/rcommons.rdx", "Meta/package.rds")
if (!all(file.exists(file.path(package_path, files)))) {
  stop("The installed package is incomplete.")
}
topics <- tools::file_path_sans_ext(list.files(file.path(source_root, "vignettes"),
                                               pattern = "[.]Rmd$"))
index <- utils::vignette(package = "rcommons", lib.loc = library)$results
if (!length(topics) || !all(topics %in% index[, "Item"]) ||
    !all(file.exists(file.path(package_path, "doc", paste0(topics, ".html"))))) {
  stop("The installed package is missing vignette entries or rendered HTML.")
}
checksums <- unname(tools::md5sum(file.path(package_path, files)))
names(checksums) <- files
identity <- list(
  package_path = package_path,
  libpaths = unique(c(library, dependencies)),
  files = checksums,
  version = version,
  r_version = as.character(getRversion()),
  platform = R.version$platform,
  tarball = normalizePath(tarball, winslash = "/"),
  tarball_md5 = unname(tools::md5sum(tarball))
)
identity_file <- file.path(output, "identity.rds")
saveRDS(identity, identity_file, version = 2L)
writeLines(c(paste("Installed path:", identity$package_path),
             paste("Source tarball MD5:", identity$tarball_md5),
             paste("R:", identity$r_version, identity$platform),
             paste(names(identity$files), identity$files)),
           file.path(output, "identity.txt"))

run_command(rscript, c("--vanilla",
                       shQuote(file.path(source_root, "inst", "ci", "test-installed.R")),
                       shQuote(identity_file)),
            file.path(output, "installed-tests.log"))
cat(readLines(file.path(output, "identity.txt")), sep = "\n")
cat("\n")
cat(readLines(file.path(output, "installed-tests.log"), warn = FALSE), sep = "\n")
cat("\nInstalled-artifact tests passed.\n")
