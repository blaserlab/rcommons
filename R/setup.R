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
                       protected_paths = character(), bioc_version = NULL,
                       from = NULL) {
  path <- rc_normalize(rc_scalar_text(path, "path"))
  overwrite <- rc_scalar_flag(overwrite, "overwrite")
  verbose <- rc_scalar_flag(verbose, "verbose")
  source_text <- NULL
  if (missing(cache) || !is.null(from)) {
    if (is.null(from))
      from <- Sys.getenv("R_PROFILE", unset = file.path(R.home("etc"), "Rprofile.site"))
    from <- rc_normalize(rc_scalar_text(from, "from"), mustWork = TRUE)
    source_text <- rc_profile_read(from)
    saved <- rc_site_settings(source_text)
    if (missing(cache)) cache <- saved$cache
    if (missing(repos)) repos <- saved$repos
    if (missing(cache_policy)) cache_policy <- saved$cache_policy
    if (missing(publishers)) publishers <- saved$publishers
    if (missing(template)) template <- saved$template
    if (missing(template_root) && !is.null(saved$template_root))
      template_root <- saved$template_root
    if (missing(project_guard)) project_guard <- saved$project_guard
    if (missing(base_project)) base_project <- saved$base_project
    if (missing(protected_paths)) protected_paths <- saved$protected_paths
    if (missing(bioc_version)) {
      bioc_version <- saved$bioc_version
    } else if (is.character(bioc_version) && length(bioc_version) == 1L &&
               is.null(names(bioc_version)) && !is.null(saved$bioc_version)) {
      # A scalar updates only the running R series in a shared profile.
      pins <- saved$bioc_version
      pins[as.character(getRversion()[1, 1:2])] <- bioc_version
      bioc_version <- pins
    }
  }
  cache_policy <- match.arg(cache_policy)
  project_guard <- match.arg(project_guard)
  root <- if (!missing(template_root)) template_root
  block <- rc_site_block(cache, repos, cache_policy, publishers, template, root,
                         project_guard, base_project, protected_paths, bioc_version)
  result <- rc_profile_save(path, block, overwrite, verbose = FALSE,
                            source_text = source_text, source_path = from)
  if (verbose)
    message("Review the site startup block in ", result, " before deployment.")
  invisible(result)
}

rc_site_block <- function(cache, repos, cache_policy, publishers, template, template_root,
                          project_guard, base_project, protected_paths, bioc_version,
                          legacy = FALSE) {
  rc_policy(cache_policy, publishers)
  cache <- rc_normalize(rc_scalar_text(cache, "cache"), mustWork = TRUE)
  if (!dir.exists(cache) || file.access(cache, 5L) != 0L)
    stop("Supply a readable shared cache directory.")
  template <- rc_shared_template(template)
  if (is.null(template_root) && !is.null(template)) template_root <- dirname(cache)
  root <- if (!is.null(template_root)) rc_site_template_root(template_root)
  if (length(root)) {
    store <- file.path(root, "templates")
    if (store == cache || startsWith(store, paste0(cache, "/")) ||
        startsWith(cache, paste0(store, "/")))
      stop("Keep the site template directory separate from the package cache.")
  }
  cfg <- commons_config(site_library = rc_tools_library(), cache = cache,
                        write_cache = FALSE, repos = repos, verbose = FALSE,
                        bioc_version = bioc_version,
                        project_guard = project_guard,
                        base_project = base_project, protected_paths = protected_paths)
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
  if (legacy) attr(cfg, "rcommons.arguments")$bioc_version <- NULL
  rc_profile_lines(cfg, policy_lines = policy, after_startup = settings)
}
