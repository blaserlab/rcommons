# Use the library that actually supplied this namespace, even if another
# installation is now earlier on the search path.
rc_tools_library <- function() dirname(getNamespaceInfo(asNamespace("rcommons"), "path"))

setup_personal <- function(overwrite = FALSE, repos = NULL, cache = NULL,
                           library_root = NULL, verbose = TRUE, bioc_version = NULL) {
  path <- rc_group_home()
  selected <- Sys.getenv("R_PROFILE_USER")
  if (nzchar(selected) && rc_normalize(selected) != rc_normalize(path))
    stop("R_PROFILE_USER selects another profile.")
  if (file.exists(path) &&
      any(readLines(path, warn = FALSE) == "# rcommons group membership"))
    stop("Group startup is configured. Use leave_group() and restart before personal setup.")
  cfg <- commons_config(site_library = rc_tools_library(), repos = repos,
                        cache = cache, library_root = library_root, verbose = FALSE,
                        bioc_version = bioc_version)
  write_profile(path, config = cfg, overwrite = overwrite, verbose = verbose)
}

setup_site <- function(cache, path = "Rprofile.site.proposed", repos = NULL,
                       overwrite = FALSE, verbose = TRUE,
                       cache_policy = c("readonly", "hybrid", "shared"),
                       publishers = character(), template = NULL,
                       template_root = dirname(cache),
                       project_guard = c("off", "warn", "enforce"),
                       base_project = "~/.rcommons/baseproject",
                       protected_paths = character(), bioc_version = NULL) {
  cache_policy <- match.arg(cache_policy)
  rc_policy(cache_policy, publishers)
  verbose <- rc_scalar_flag(verbose, "verbose")
  cache <- rc_normalize(rc_scalar_text(cache, "cache"), mustWork = TRUE)
  if (!dir.exists(cache) || file.access(cache, 5L) != 0L)
    stop("Supply a readable shared cache directory.")
  template <- rc_shared_template(template)
  root <- if (!is.null(template) || !missing(template_root)) rc_site_template_root(template_root)
  if (length(root)) {
    store <- file.path(root, "templates")
    if (store == cache || startsWith(store, paste0(cache, "/")) ||
        startsWith(cache, paste0(store, "/")))
      stop("Keep the site template directory separate from the package cache.")
  }
  cfg <- commons_config(site_library = rc_tools_library(), cache = cache,
                        write_cache = FALSE, repos = repos, verbose = FALSE,
                        bioc_version = bioc_version,
                        project_guard = match.arg(project_guard),
                        base_project = base_project, protected_paths = protected_paths)
  path <- rc_normalize(rc_scalar_text(path, "path"))
  overwrite <- rc_scalar_flag(overwrite, "overwrite")
  policy <- c(
    paste0('    .rcommons_default <- "', cache_policy, '"'),
    paste0("    .rcommons_publishers <- ",
           paste(utils::capture.output(dput(unname(publishers))), collapse = "\n")),
    '    .rcommons_effective <- get("rc_policy", .rcommons_ns)(.rcommons_default, .rcommons_publishers)',
    '    .rcommons_args <- get("rc_apply_cache_policy", .rcommons_ns)(.rcommons_args, .rcommons_effective)'
  )
  literal <- function(x) if (is.null(x)) "NULL" else encodeString(x, quote = '"')
  settings <- paste0('    get("rc_site_template_options", .rcommons_ns)(',
                     literal(template), ", ", literal(root), ")")
  block <- rc_profile_lines(cfg, policy_lines = policy, after_startup = settings)
  result <- rc_profile_save(path, block, overwrite, verbose = FALSE)
  if (verbose)
    message("Review the site startup block in ", result, " before deployment.")
  invisible(result)
}
