# Resolve the library from the running namespace, never from .libPaths()[1].
rc_update_library <- function() {
  lib <- rc_normalize(rc_tools_library(), mustWork = TRUE)
  cfg <- getOption("rcommons.config")
  group <- getOption("rcommons.group")
  expected <- if (length(group)) file.path(group, "tools", rc_group_version()) else cfg$site_library
  if (length(expected) && !identical(lib, rc_normalize(expected, mustWork = TRUE)))
    stop("The loaded rcommons differs from the configured tools library. Restart R.")
  entry <- file.path(lib, "rcommons")
  protected <- c(cfg$library_root, cfg$cache, getOption("rcommons.active")$project_library)
  if (!dir.exists(entry) || isTRUE(nzchar(Sys.readlink(entry), keepNA = TRUE)) ||
      file.exists(file.path(dirname(lib), "manifest.rds")) ||
      any(lib == protected | startsWith(lib, paste0(protected, "/"))))
    stop("Refusing to update a project library, linked package or cache. Load the tools installation.")
  if (file.access(lib, 3L) != 0L)
    stop("Cannot write to ", lib, ". Ask the tools library owner to update rcommons.")
  lib
}

update_rcommons <- function(source = "blaserlab/rcommons", verbose = TRUE) {
  source <- rc_scalar_text(source, "source")
  verbose <- rc_scalar_flag(verbose, "verbose")
  lib <- rc_update_library()
  if (identical(source, "blaserlab/rcommons")) {
    source <- tempfile("rcommons-source-")
    on.exit(unlink(source, recursive = TRUE), add = TRUE)
    if (verbose) message("Fetching blaserlab/rcommons ...")
    rc_command("git", c("clone", "--quiet", "--depth=1",
                        "https://github.com/blaserlab/rcommons.git", source))
  }
  source <- rc_normalize(source, mustWork = TRUE)
  desc <- file.path(source, "DESCRIPTION")
  if (!file.exists(desc) || !identical(unname(read.dcf(desc, fields = "Package")[, 1L]), "rcommons") ||
      !file.exists(file.path(source, "NAMESPACE")) || dir.exists(file.path(source, "Meta")))
    stop("Supply the rcommons source directory containing DESCRIPTION and NAMESPACE.")

  # Install in a fresh process with R's standard lock, staged install and
  # load checks. Keep project libraries out of the dependency search path.
  if (verbose) message("Updating rcommons in ", lib)
  exe <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "R.exe" else "R")
  script <- tempfile(fileext = ".R")
  on.exit(unlink(script), add = TRUE)
  writeLines(c(
    'args <- commandArgs(TRUE)',
    'Sys.setenv(R_LIBS = args[2L], R_LIBS_USER = args[2L], R_PROFILE_USER = "", R_PROFILE = "")',
    'status <- system2(args[1L], c("CMD", "INSTALL", shQuote(paste0("--library=", args[2L])), shQuote(args[3L])))',
    'quit(status = status)'
  ), script)
  output <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
    c("--vanilla", shQuote(c(script, exe, lib, source))), stdout = TRUE, stderr = TRUE))
  if (!is.null(attr(output, "status")))
    stop("rcommons update failed in ", lib, ":\n", paste(output, collapse = "\n"), call. = FALSE)
  if (verbose) message("Updated rcommons. Restart R before continuing.")
  invisible(lib)
}
