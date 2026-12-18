# The directory is a locator. Only a complete digest identifies a build.
rc_cache_slot <- function(parent, hash, reserved = character()) {
  # Look for an existing identity even if a shorter slot has been freed.
  ids <- substring(hash, 1L, seq(12L, 64L, 4L))
  existing <- list.files(parent)
  for (id in intersect(ids, existing)) {
    path <- file.path(parent, id)
    if (.rc_storage_entry_type(path) != "directory") stop("Unsafe cache slot: ", path)
    identity <- unname(.rc_storage_complete(path)[["Package-SHA256"]])
    if (!startsWith(identity, id)) stop("Mismatched cache slot: ", path)
    if (identical(identity, hash)) return(path)
  }
  free <- setdiff(ids, c(existing, reserved))
  if (!length(free)) stop("No unique cache directory for ", hash)
  file.path(parent, free[1L])
}

rc_resolve_hash <- function(hashes, name, available, hits) {
  matches <- unique(available$hash[hits & startsWith(available$hash, hashes[[name]])])
  if (!length(matches)) stop("No cached build satisfies the exact request for ", name, ".")
  if (length(matches) > 1L) stop("Ambiguous hash for ", name, ". Supply more digits.")
  matches
}

rc_project_slot <- function(parent, key, project) {
  ids <- substr(rep(key, 7L), 1L, nchar(key) - 32L + c(10L,14L,18L,22L,26L,30L,32L))
  paths <- file.path(parent, ids)
  used <- file.exists(paths)
  for (path in paths[used]) {
    claim <- file.path(path, "project.rds")
    if (file.exists(claim)) {
      if (identical(readRDS(claim), project)) return(path)
    } else if (identical(basename(path), key)) return(path)
    else if (!length(list.files(file.path(path,"generations"), pattern="^[0-9]{12}$")))
      return(path)
    else stop("Missing project identity in ", path)
  }
  if (all(used)) stop("No unique project identifier for ", project)
  paths[!used][1L]
}

rc_display <- function(x) {
  class(x) <- unique(c("rcommons_table", class(x)))
  x
}

print.rcommons_table <- function(x, ...) {
  shown <- x
  class(shown) <- "data.frame"
  for (field in intersect(c("hash","parent_hash"), names(shown)))
    shown[[field]] <- substr(shown[[field]], 1L, 6L)
  print(shown, ...)
  invisible(x)
}
