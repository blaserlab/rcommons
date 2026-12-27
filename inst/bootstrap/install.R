# Standalone installer for a checkout. Source this file in a clean R for
# first setup. update_rcommons() runs the installed copy with Rscript.
install_rcommons <- function(lib, source = ".", build_vignettes = TRUE) {
  if (!is.logical(build_vignettes) || length(build_vignettes) != 1L || is.na(build_vignettes))
    stop("build_vignettes must be TRUE or FALSE.")
  path <- function(x) normalizePath(x, winslash = "/", mustWork = TRUE)
  lib <- path(lib)
  source <- path(source)
  desc <- read.dcf(file.path(source, "DESCRIPTION"), fields = c("Package", "Version"))
  if (!identical(unname(desc[, "Package"]), "rcommons") ||
      !file.exists(file.path(source, "NAMESPACE")) || dir.exists(file.path(source, "Meta")))
    stop("Supply an rcommons source checkout.")
  version <- unname(desc[, "Version"])
  build <- paste0(lib, "-build")
  libs <- c(if (build_vignettes && dir.exists(build)) build, lib)
  topics <- tools::file_path_sans_ext(list.files(file.path(source, "vignettes"),
                                                 pattern = "[.]Rmd$"))
  if (build_vignettes) {
    if (!length(topics)) stop("No vignette sources in this checkout.")
    missing <- Filter(function(pkg) !length(find.package(pkg, lib.loc = c(libs, .Library),
                                                       quiet = TRUE)), c("knitr", "rmarkdown"))
    if (length(missing))
      stop("Install ", paste(missing, collapse = ", "), " and their dependencies in ",
           build, " or use build_vignettes = FALSE.", call. = FALSE)
  }

  # Keep the checkout, the caller's working directory and old tarballs intact.
  out <- tempfile("rcommons-build-")
  if (!dir.create(out, mode = "0700")) stop("Cannot create build directory.")
  old <- setwd(out)
  env <- Sys.getenv(c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE", "R_PROFILE",
                      "R_PROFILE_USER", "R_ENVIRON", "R_ENVIRON_USER"), unset = NA)
  on.exit({
    setwd(old)
    unlink(out, recursive = TRUE)
    Sys.unsetenv(names(env)[is.na(env)])
    do.call(Sys.setenv, as.list(env[!is.na(env)]))
  })
  Sys.setenv(R_LIBS = paste(libs, collapse = .Platform$path.sep),
             R_LIBS_USER = lib, R_LIBS_SITE = lib, R_PROFILE = "", R_PROFILE_USER = "",
             R_ENVIRON = "", R_ENVIRON_USER = "")
  exe <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "R.exe" else "R")
  run <- function(command, args, hint = "") {
    status <- system2(exe, c("CMD", command, shQuote(args)))
    if (status != 0L) stop("R CMD ", command, " failed. ", hint, call. = FALSE)
  }
  run("build", c("--no-manual", if (!build_vignettes) "--no-build-vignettes", source),
      if (build_vignettes) paste("Check knitr, rmarkdown and Pandoc,",
                                 "or use build_vignettes = FALSE.") else "")
  archive <- paste0("rcommons_", version, ".tar.gz")
  if (!file.exists(archive)) stop("Build did not produce ", archive)
  if (build_vignettes) {
    files <- utils::untar(archive, list = TRUE)
    required <- c("rcommons/build/vignette.rds", paste0("rcommons/inst/doc/", topics, ".html"))
    if (!all(required %in% files)) stop("Incomplete vignette build. Installation cancelled.")
  }

  # The final install must work without the rendering dependencies.
  Sys.setenv(R_LIBS = lib)
  run("INSTALL", c(paste0("--library=", lib), archive))
  installed <- read.dcf(file.path(lib, "rcommons", "DESCRIPTION"), fields = "Version")
  if (!identical(unname(installed[1L, 1L]), version))
    stop("Unexpected rcommons version after installation in ", lib)
  if (build_vignettes) {
    index <- utils::vignette(package = "rcommons", lib.loc = lib)$results
    html <- file.path(lib, "rcommons", "doc", paste0(topics, ".html"))
    if (!all(topics %in% index[, "Item"]) || !all(file.exists(html)))
      stop("Installed rcommons but could not verify all vignettes in ", lib)
  }
  invisible(lib)
}

if (sys.nframe() == 0L) {
  args <- commandArgs(TRUE)
  if (length(args) != 3L || !args[3L] %in% c("TRUE", "FALSE"))
    stop("Expected tools library, source checkout and TRUE or FALSE.")
  install_rcommons(args[1L], args[2L], as.logical(args[3L]))
}
