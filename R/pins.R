# Normalize positional or partially named pins once, before any acquisition.
rc_pins <- function(x, packages, label) {
  if (is.null(x)) return(stats::setNames(character(), character()))
  if (!is.character(x) || !length(x) || anyNA(x) || any(!nzchar(x)))
    stop(label, " must contain nonempty character values.")
  if (is.null(names(x))) {
    if (length(x) != length(packages)) stop(label, " must match packages or be named.")
    names(x) <- packages
  }
  if (anyNA(names(x)) || any(!nzchar(names(x))) || anyDuplicated(names(x)) ||
      any(!names(x) %in% packages)) stop("Invalid ", label, " names.")
  if (label == "hash") {
    if (!all(grepl("^[a-fA-F0-9]{6,64}$", x))) stop("Supply a 6 to 64-digit hexadecimal hash.")
    x[] <- tolower(x)
  } else if (!all(grepl("^[0-9]+([.-][0-9]+)*$", x))) stop("Invalid version.")
  x
}

rc_exact_records <- function(wanted, view) {
  r <- view$records
  i <- match(wanted$hash, r$hash)
  bad <- which(is.na(i) | wanted$package != r$package[i] |
    wanted$version != r$version[i] | wanted$runtime != r$runtime[i])
  if (length(bad)) {
    j <- bad[1L]
    stop("Exact cached artifact is missing for ", wanted$package[j], " ", wanted$version[j],
         " (", wanted$hash[j], "). No replacement was selected. Use rebuild = TRUE to reconstruct trusted sources.",
         call. = FALSE)
  }
  r[i, , drop = FALSE]
}

rc_index_deps <- function(records, view) {
  if (any(!records$hash %in% view$records$hash))
    stop("A selected project build is absent from the configured indexes. Check cache roots and reindex.")
  view$deps[view$deps$parent_hash %in% records$hash, , drop = FALSE]
}
