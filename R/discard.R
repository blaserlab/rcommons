# Recreate the current selection. External installers never advanced the
# generation, so the previous generation could undo unrelated managed work.
rc_discard_library <- function(paths, config, manifest, packages, dry_run, verbose) {
  if (!length(packages)) {
    if (verbose) message("No external package installations detected.")
    return(data.frame(package = character(), installed = character(),
                      catalog = character(), action = character()))
  }
  # Check identity and stability, but never resolve or publish external builds.
  # In particular, a broken external dependency graph need not be adoptable.
  hashes <- installed <- character(length(packages))
  for (i in seq_along(packages)) {
    name <- packages[i]
    path <- file.path(paths$library, name)
    if (.rc_storage_entry_type(path) != "directory") stop("Unsafe external package: ", name)
    hashes[i] <- rc_hash_package(path)
    installed[i] <- rc_installed_identity(path, name)[["Version"]]
  }
  view <- rc_index_view(config)
  records <- rc_exact_records(rc_project_records(manifest$records), view)
  requirements <- rc_index_deps(records, view)
  rc_validate_set(records, requirements = requirements)
  rc_check_cycles(records, requirements)
  if (verbose) message("Verifying ", nrow(records), " recorded cache builds ...")
  for (i in seq_len(nrow(records))) rc_assert_record(records[i, , drop = FALSE], verify = TRUE)

  index <- match(packages, records$package)
  plan <- data.frame(package = packages, installed = installed,
                     catalog = records$version[index],
                     action = ifelse(is.na(index), "remove", "restore"))
  if (dry_run) return(plan)
  rc_commit(records, paths$project, config, reason = "discard", expected = paths$generation,
            requirements = requirements, verbose = verbose,
            external = list(operation = "discard", hashes = stats::setNames(hashes, packages)))
  plan
}
