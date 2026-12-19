# Use the library that actually supplied this namespace, even if another
# installation is now earlier on the search path.
rc_tools_library <- function() dirname(getNamespaceInfo(asNamespace("rcommons"), "path"))

setup_personal <- function(overwrite = FALSE, repos = NULL, cache = NULL,
                           library_root = NULL, verbose = interactive()) {
  path <- rc_group_home()
  selected <- Sys.getenv("R_PROFILE_USER")
  if (nzchar(selected) && rc_normalize(selected) != rc_normalize(path))
    stop("R_PROFILE_USER selects another profile.")
  if (file.exists(path) &&
      any(readLines(path, warn = FALSE) == "# rcommons group membership"))
    stop("Group startup is configured. Use leave_group() and restart before personal setup.")
  cfg <- commons_config(site_library = rc_tools_library(), repos = repos,
                        cache = cache, library_root = library_root, verbose = FALSE)
  write_profile(path, config = cfg, overwrite = overwrite, verbose = verbose)
}

setup_site <- function(cache, path = "Rprofile.site.proposed", repos = NULL,
                       overwrite = FALSE, verbose = interactive()) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  cache <- rc_normalize(rc_scalar_text(cache, "cache"), mustWork = TRUE)
  if (!dir.exists(cache) || file.access(cache, 5L) != 0L)
    stop("Supply a readable shared cache directory.")
  cfg <- commons_config(site_library = rc_tools_library(), cache = cache,
                        write_cache = FALSE, repos = repos, verbose = FALSE)
  result <- write_profile(path, config = cfg, overwrite = overwrite, verbose = FALSE)
  if (verbose)
    message("Review the site startup block in ", result, " before deployment.")
  invisible(result)
}
