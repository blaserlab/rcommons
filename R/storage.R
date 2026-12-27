# Immutable installed-package storage. All filesystem dependencies are loaded
# inside operations: merely loading rcommons does not load application packages.

.rc_storage_locks <- new.env(parent = emptyenv())

rc_empty_records <- function() {
  fields <- c("package", "version", "hash", "runtime", "path", "cache",
              "source", "built", "published")
  as.data.frame(stats::setNames(rep(list(character()), length(fields)), fields),
                stringsAsFactors = FALSE)
}

.rc_empty_dependencies <- function() {
  fields <- c("parent", "parent_hash", "package", "op", "version", "field")
  as.data.frame(stats::setNames(rep(list(character()), length(fields)), fields),
                stringsAsFactors = FALSE)
}

# Resolve the parent, never the final component. Resolving an existing library
# junction before deleting it would turn deletion of a link into deletion of its
# target. This helper is therefore intentionally distinct from rc_normalize().
.rc_storage_entry_path <- function(path) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
    stop("A single non-empty filesystem path is required.", call. = FALSE)
  path <- path.expand(path)
  file.path(rc_normalize(dirname(path), mustWork = FALSE), basename(path))
}

.rc_storage_same_path <- function(x, y) {
  if (.Platform$OS.type == "windows") {
    x <- gsub("\\\\", "/", x)
    y <- gsub("\\\\", "/", y)
    x <- tolower(x)
    y <- tolower(y)
  }
  identical(unname(x), unname(y))
}

.rc_storage_entry_type <- function(path, retry = TRUE) {
  rc_management()
  info <- tryCatch(fs::file_info(path, fail = TRUE, follow = FALSE),
                   error = function(e) {
                     if (inherits(e, "ENOENT")) return(NULL)
                     stop(e)
                   })
  if (is.null(info)) return("missing")
  kind <- as.character(info$type[[1L]])
  if (is.na(kind)) {
    # fs intentionally returns NA metadata for ENOENT even with fail=TRUE.
    # readlink distinguishes that expected case from permission/access errors,
    # and also recognizes a dangling link if its metadata was unavailable.
    return(tryCatch({ fs::link_path(path); "link" }, error = function(e) {
      if (inherits(e, "ENOENT")) return("missing")
      # Another cache writer may have created the regular lock file
      # between lstat and readlink. Recheck once without following links.
      if (retry && inherits(e, "EINVAL"))
        return(.rc_storage_entry_type(path, retry = FALSE))
      stop(e)
    }))
  }
  if (identical(kind, "symlink")) return("link")
  # libuv normally reports junctions as links. Verify the resolved final
  # component as an additional Windows guard before any recursive deletion.
  if (.Platform$OS.type == "windows" && identical(kind, "directory")) {
    resolved <- normalizePath(path, winslash = "/", mustWork = TRUE)
    if (!.rc_storage_same_path(resolved, .rc_storage_entry_path(path)))
      return("link")
  }
  kind
}

.rc_storage_exists <- function(path) {
  !identical(.rc_storage_entry_type(path), "missing")
}

rc_with_lock <- function(path, code, timeout = 10000) {
  rc_management()
  if (!is.numeric(timeout) || length(timeout) != 1L || is.na(timeout) ||
      !is.finite(timeout) || timeout < 0)
    stop("Lock timeout must be a finite, non-negative number of milliseconds.",
         call. = FALSE)
  path <- .rc_storage_entry_path(path)
  if (!dir.exists(dirname(path))) {
    rc_fault("lock_before_directory_create")
    # Another publisher can win mkdir between the existence check and creation.
    # In that case dir.create() returns FALSE even though the parent is usable.
    if (!dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE) &&
        !dir.exists(dirname(path)))
      stop("Cannot create lock directory: ", dirname(path), call. = FALSE)
  }
  path <- .rc_storage_entry_path(path)
  key <- if (.Platform$OS.type == "windows") tolower(path) else path
  if (exists(key, envir = .rc_storage_locks, inherits = FALSE)) {
    owner <- get(key, envir = .rc_storage_locks, inherits = FALSE)
    if (identical(owner, Sys.getpid()))
      stop("Nested acquisition of the same rcommons lock is not supported: ",
           path, call. = FALSE)
    # A forked child must not mistake its parent's bookkeeping for its own lock.
    rm(list = key, envir = .rc_storage_locks)
  }
  if (identical(.rc_storage_entry_type(path), "link"))
    stop("Lock paths must not be symbolic links or junctions: ", path,
         call. = FALSE)
  lock <- rc_timed(paste("Lock wait", basename(path)), filelock::lock(path, exclusive = TRUE, timeout = timeout))
  if (is.null(lock))
    stop("Timed out waiting for rcommons lock: ", path, call. = FALSE)
  assign(key, Sys.getpid(), envir = .rc_storage_locks)
  on.exit({
    rm(list = key, envir = .rc_storage_locks)
    filelock::unlock(lock)
  }, add = TRUE)
  # Never unlink a lock file: another process may already hold its inode open.
  eval(substitute(code), envir = parent.frame())
}

# Create-only atomic publication. Callers serialize related writes with their
# cache/project lock and publish complete immutable generations. Refusing an
# existing destination avoids Windows' non-portable replacement semantics.
rc_atomic_save_rds <- function(object, path) {
  rc_management()
  path <- .rc_storage_entry_path(path)
  if (.rc_storage_exists(path))
    stop("Refusing to overwrite an immutable file: ", path, call. = FALSE)
  if (!dir.exists(dirname(path)) &&
      !dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE) &&
      !dir.exists(dirname(path)))
    stop("Cannot create output directory: ", dirname(path), call. = FALSE)
  tmp <- tempfile(pattern = ".rcommons-rds-", tmpdir = dirname(path))
  on.exit(if (file.exists(tmp)) unlink(tmp), add = TRUE)
  saveRDS(object, tmp, version = 2L, compress = FALSE)
  # Validate the serialization before it becomes visible under its final name.
  readRDS(tmp)
  if (.rc_storage_exists(path))
    stop("Output appeared during publication; refusing to overwrite: ", path,
         call. = FALSE)
  if (!file.rename(tmp, path))
    stop("Cannot atomically publish file: ", path, call. = FALSE)
  invisible(path)
}

rc_read_description <- function(path) {
  file <- file.path(path, "DESCRIPTION")
  if (!file.exists(file))
    stop("Installed package is missing DESCRIPTION: ", path, call. = FALSE)
  dcf <- read.dcf(file)
  if (nrow(dcf) != 1L || !all(c("Package", "Version") %in% colnames(dcf)))
    stop("Invalid installed package DESCRIPTION: ", file, call. = FALSE)
  desc <- dcf[1L, , drop = TRUE]
  if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", desc[["Package"]]))
    stop("Invalid package name in DESCRIPTION: ", file, call. = FALSE)
  version <- desc[["Version"]]
  if (length(version) != 1L || is.na(version) ||
      !grepl("^[0-9]+([.-][0-9]+)*$", version))
    stop("Invalid package version in DESCRIPTION: ", file, call. = FALSE)
  package_version(version)
  desc
}

.rc_storage_description_field <- function(desc, field) {
  if (field %in% names(desc) && !is.na(desc[[field]])) desc[[field]] else ""
}

# NeedsCompilation describes the source build. R can install a package
# with no shared library and an empty Built platform even when it says yes.
rc_native_payload <- function(path) {
  if (is.null(path)) return(NA)
  files <- .rc_storage_tree(path)
  paths <- files$relative[files$type == "file"]
  if (any(grepl("^libs/|[.](so([.][0-9]+)*|dll|dylib|a|o)$", paths,
                ignore.case = TRUE))) return(TRUE)
  ns <- file.path(path, "Meta", "nsInfo.rds")
  if (!file.exists(ns)) return(NA)
  info <- readRDS(ns)
  if (!is.list(info) || is.null(info$dynlibs)) return(NA)
  length(info$dynlibs) > 0L
}

.rc_storage_check_built <- function(desc, path = NULL) {
  built <- .rc_storage_description_field(desc, "Built")
  if (!nzchar(built))
    stop("Package '", desc[["Package"]],
         "' has no Built metadata; import an installed package, not a source tree.",
         call. = FALSE)
  parts <- trimws(strsplit(built, ";", fixed = TRUE)[[1L]])
  if (!length(parts) || !grepl("^R [0-9]+[.][0-9]+", parts[[1L]]))
    stop("Unrecognized Built metadata for '", desc[["Package"]], "'.",
         call. = FALSE)
  built_r <- sub("^R[[:space:]]+", "", parts[[1L]])
  minor <- function(x) paste(strsplit(x, "[.-]")[[1L]][1:2], collapse = ".")
  if (!identical(minor(built_r), minor(as.character(getRversion()))))
    stop("Incompatible R build for '", desc[["Package"]], "': built with R ",
         built_r, "; this session is R ", as.character(getRversion()), ".",
         call. = FALSE)
  platform <- if (length(parts) >= 2L) parts[[2L]] else ""
  if (nzchar(platform) && !identical(platform, R.version$platform))
    stop("Incompatible platform build for '", desc[["Package"]], "': ",
         platform, "; expected ", R.version$platform, ".", call. = FALSE)
  compiled <- identical(tolower(.rc_storage_description_field(desc,
                                                             "NeedsCompilation")),
                        "yes")
  native <- if (!nzchar(platform) && (compiled ||
      (!is.null(path) && dir.exists(file.path(path, "libs"))))) rc_native_payload(path) else FALSE
  if (!nzchar(platform) && (isTRUE(native) || (compiled && !identical(native, FALSE))))
    stop("Compiled package '", desc[["Package"]],
         "' lacks platform identity in Built metadata.", call. = FALSE)
  os <- if (length(parts) >= 4L) tolower(parts[[4L]]) else ""
  if (os %in% c("windows", "unix") && !identical(os, .Platform$OS.type))
    stop("Incompatible operating-system build for '", desc[["Package"]],
         "': ", os, "; expected ", .Platform$OS.type, ".", call. = FALSE)
  invisible(TRUE)
}

# The installed package itself may be reached through a library link. Internal
# links are rejected: an external mutable target cannot be an immutable cached
# artifact, and preserving absolute internal links would retain the source path.
.rc_storage_tree <- function(path) {
  path <- rc_normalize(path, mustWork = TRUE)
  if (!dir.exists(path)) stop("Package path is not a directory: ", path,
                              call. = FALSE)
  out <- list()
  visit <- function(directory, prefix = "") {
    if (file.access(directory, mode = 4L) != 0L)
      stop("Cannot read package directory: ", directory, call. = FALSE)
    entries <- list.files(directory, all.files = TRUE, full.names = TRUE,
                          no.. = TRUE)
    if (!length(entries)) return(invisible(NULL))
    relative <- paste0(prefix, basename(entries))
    # A single vectorized lstat per directory on Unix. Windows still needs
    # the additional junction check performed by .rc_storage_entry_type.
    if (.Platform$OS.type == "windows") {
      kind <- unname(vapply(entries, .rc_storage_entry_type, character(1)))
    } else {
      kind <- as.character(fs::file_info(entries, fail = TRUE, follow = FALSE)$type)
    }
    links <- which(kind %in% c("link","symlink"))
    if (length(links))
      stop("Package contains an internal symbolic link or junction: ",
           relative[links[1L]], ". Materialize a self-contained installed package first.",
           call. = FALSE)
    bad <- which(!kind %in% c("file", "directory"))
    if (length(bad)) stop("Unsupported or unreadable package entry: ",
                          entries[bad[1L]], call. = FALSE)
    out[[length(out) + 1L]] <<- data.frame(path=entries, relative=relative,
                                          type=kind, stringsAsFactors=FALSE)
    for (i in which(kind == "directory"))
      visit(entries[i], paste0(relative[i], "/"))
  }
  visit(path)
  if (!length(out))
    return(data.frame(path = character(), relative = character(),
                      type = character(), stringsAsFactors = FALSE))
  result <- do.call(rbind, out)
  result[order(enc2utf8(result$relative), method = "radix"), , drop = FALSE]
}

rc_hash_package <- function(path) {
  rc_management()
  rc_read_description(path)
  entries <- rc_timed("Directory traversal", .rc_storage_tree(path))
  # Length-prefix path strings so delimiters in filenames cannot create an
  # ambiguous manifest. Do not hash permissions: publication makes files read-only.
  manifest <- rc_timed("File hashing", vapply(seq_len(nrow(entries)), function(i) {
    relative <- enc2utf8(entries$relative[[i]])
    content <- if (entries$type[[i]] == "file")
      digest::digest(file = entries$path[[i]], algo = "sha256", serialize = FALSE)
    else ""
    paste0(entries$type[[i]], ":", nchar(relative, type = "bytes"), ":",
           relative, ":", content, "\n")
  }, character(1L)))
  digest::digest(paste0("rcommons-installed-v1\n", paste0(manifest, collapse = "")),
                 algo = "sha256", serialize = FALSE)
}

.rc_storage_read_dependencies <- function(artifact) {
  file <- file.path(rc_meta(artifact), "dependencies.tsv")
  if (!file.exists(file)) stop("Artifact is missing its dependency table: ",
                               artifact, call. = FALSE)
  deps <- utils::read.delim(file, sep = "\t", quote = '"', comment.char = "",
                     colClasses = "character", check.names = FALSE,
                     na.strings = character(), stringsAsFactors = FALSE)
  fields <- names(.rc_empty_dependencies())
  if (!identical(names(deps), fields) || anyNA(deps))
    stop("Invalid artifact dependency table: ", artifact, call. = FALSE)
  deps
}

.rc_storage_complete <- function(artifact) {
  file <- file.path(rc_meta(artifact), "COMPLETE")
  if (!file.exists(file))
    stop("Incomplete cache artifact (missing COMPLETE): ", artifact,
         call. = FALSE)
  marker <- read.dcf(file)
  needed <- c("Format", "Record-SHA256", "Dependencies-SHA256", "Package-SHA256")
  if (nrow(marker) != 1L || !all(needed %in% colnames(marker)) ||
      !identical(unname(marker[1L, "Format"]), "rcommons-artifact-v1"))
    stop("Invalid cache completion marker: ", artifact, call. = FALSE)
  marker[1L, , drop = TRUE]
}

.rc_storage_validate <- function(record, artifact, verify = TRUE,
                                  check_location = TRUE) {
  if (.rc_storage_entry_type(artifact) != "directory")
    stop("Cache artifact must be a real directory: ", artifact, call. = FALSE)
  fields <- names(rc_empty_records())
  if (!is.data.frame(record) || nrow(record) != 1L ||
      !all(fields %in% names(record)) || anyNA(record[fields]) ||
      !all(vapply(record[fields], is.character, logical(1L))))
    stop("Invalid cache artifact record.", call. = FALSE)
  if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", record$package) ||
      !grepl("^[0-9]+([.-][0-9]+)*$", record$version) ||
      !grepl("^[a-f0-9]{64}$", record$hash) ||
      !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", record$runtime))
    stop("Invalid cache artifact identity: ", artifact, call. = FALSE)
  if (check_location) {
    id <- basename(artifact)
    if (!grepl("^[0-9a-f]{12,64}$", id) || !startsWith(record$hash, id))
      stop("Artifact path does not match its recorded identity: ", artifact)
    expected <- file.path(record$cache, record$runtime, record$package,
                           record$version, id)
    if (!.rc_storage_same_path(rc_normalize(expected),
                               rc_normalize(artifact)) ||
        !.rc_storage_same_path(record$path, file.path(artifact,record$package)))
      stop("Artifact path does not match its recorded identity: ", artifact,
           call. = FALSE)
  }
  marker <- .rc_storage_complete(artifact)
  for (pair in list(c("record.rds", "Record-SHA256"),
                    c("dependencies.tsv", "Dependencies-SHA256"))) {
    file <- file.path(rc_meta(artifact), pair[[1L]])
    if (.rc_storage_entry_type(file) != "file" ||
        !identical(digest::digest(file = file, algo = "sha256", serialize = FALSE),
                   unname(marker[[pair[[2L]]]])))
      stop("Corrupt cache artifact metadata: ", file, call. = FALSE)
  }
  if (!identical(unname(marker[["Package-SHA256"]]), record$hash))
    stop("Cache completion marker disagrees with artifact hash: ", artifact,
         call. = FALSE)
  stored <- readRDS(file.path(rc_meta(artifact), "record.rds"))
  identity <- c("package", "version", "hash", "runtime", "source", "built",
                "published")
  if (!is.data.frame(stored) || nrow(stored) != 1L ||
      !all(identity %in% names(stored)) ||
      !identical(unname(as.list(stored[identity])),
                 unname(as.list(record[identity]))))
    stop("Requested record disagrees with immutable artifact metadata: ",
         artifact, call. = FALSE)
  package <- rc_payload(artifact, record$package)
  if (!dir.exists(package) || .rc_storage_entry_type(package) != "directory")
    stop("Artifact package directory is missing or is a link: ", artifact,
         call. = FALSE)
  desc <- rc_read_description(package)
  if (!identical(unname(desc[["Package"]]), record$package) ||
      !identical(unname(desc[["Version"]]), record$version) ||
      !identical(.rc_storage_description_field(desc, "Built"), record$built))
    stop("Artifact DESCRIPTION disagrees with its identity: ", artifact,
         call. = FALSE)
  deps <- .rc_storage_read_dependencies(artifact)
  if (any(deps$parent != record$package) || any(deps$parent_hash != record$hash))
    stop("Dependency table is not scoped to this artifact: ", artifact,
         call. = FALSE)
  if (isTRUE(verify) && !identical(rc_hash_package(package), record$hash))
    stop("Corrupt installed package content in cache artifact: ", artifact,
         call. = FALSE)
  invisible(record)
}

.rc_storage_read_record <- function(artifact, cache, runtime, verify = FALSE) {
  .rc_storage_complete(artifact)
  file <- file.path(rc_meta(artifact), "record.rds")
  if (!file.exists(file)) stop("Artifact is missing its record: ", artifact,
                               call. = FALSE)
  record <- readRDS(file)
  if (!is.data.frame(record) || nrow(record) != 1L ||
      !all(names(rc_empty_records()) %in% names(record)))
    stop("Invalid cache artifact record: ", artifact, call. = FALSE)
  # A cache may be mounted at a different absolute path on another machine.
  # Paths are derived from the current container; identities remain immutable.
  record$path <- rc_payload(artifact, record$package)
  record$cache <- cache
  if (!identical(record$runtime, runtime))
    stop("Artifact runtime does not match its cache namespace: ", artifact,
         call. = FALSE)
  .rc_storage_validate(record, artifact, verify = verify)
  record[, names(rc_empty_records()), drop = FALSE]
}

rc_assert_record <- function(record, verify = FALSE) {
  rc_management()
  if (!is.data.frame(record) || nrow(record) != 1L || !"path" %in% names(record))
    stop("Expected exactly one cache record.", call. = FALSE)
  .rc_storage_validate(record, dirname(record$path), verify = verify)
}

.rc_storage_artifacts <- function(config, packages = NULL) {
  rows <- list()
  directories <- function(path) {
    if (file.access(path, mode = 4L) != 0L)
      stop("Cannot read cache directory: ", path, call. = FALSE)
    entries <- list.files(path, all.files = FALSE, full.names = TRUE, no.. = TRUE)
    entries[vapply(entries, function(x) {
      kind <- .rc_storage_entry_type(x)
      if (kind == "link")
        stop("Cache identity directories must not be links: ", x,
             call. = FALSE)
      if (kind != "directory")
        stop("Unexpected non-directory cache identity entry: ", x,
             call. = FALSE)
      TRUE
    }, logical(1L))]
  }
  for (root in config$cache) {
    namespace <- file.path(root, config$runtime)
    kind <- .rc_storage_entry_type(namespace)
    if (kind == "missing") next
    if (kind != "directory")
      stop("Cache runtime namespace must be a real directory: ", namespace,
           call. = FALSE)
    candidates <- if (is.null(packages)) directories(namespace) else {
      paths <- file.path(namespace, unique(packages))
      paths[vapply(paths, function(path) {
        kind <- .rc_storage_entry_type(path)
        if (kind == "missing") return(FALSE)
        if (kind != "directory") stop("Invalid cache package directory: ", path)
        TRUE
      }, logical(1))]
    }
    for (package in candidates) {
      for (version in directories(package)) {
        for (artifact in directories(version)) {
          rows[[length(rows) + 1L]] <- list(path = artifact, cache = root,
                                           runtime = config$runtime)
        }
      }
    }
  }
  rows
}

#' List compatible immutable cache artifacts
#'
#' Reads never create cache directories, lock files, or mutable catalogs.
#' Reads use the runtime index when available. `verify = TRUE` hashes all installed
#' contents and rejects any corrupt or incomplete final artifact.
#' @export
cache_catalog <- function(config = NULL, verify = FALSE,
  verbose = TRUE,
  scope = c("effective", "shared", "personal", "all")) {
  rc_display(rc_manage("rc_cache_catalog", config = rc_config(config),
                       verify = verify, verbose = verbose, scope = match.arg(scope)))
}

rc_cache_catalog <- function(config = NULL, verify = FALSE,
  verbose = FALSE,
  scope = c("effective", "shared", "personal", "all")) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  rc_management()
  config <- rc_config(config)
  scope <- match.arg(scope)
  roots <- rc_scopes(config, scope)
  if (scope == "all") {
    parts <- lapply(roots, function(root) {
      one <- config
      one$cache <- root
      one$write_cache <- character()
      rc_cache_catalog(one, verify, verbose)
    })
    result <- do.call(rbind, parts)
    rownames(result) <- NULL
    return(result)
  }
  config$cache <- roots
  if (!verify) return(rc_index_view(config, verbose)$records)
  artifacts <- .rc_storage_artifacts(config)
  if (verbose) message("Found ",length(artifacts)," cached builds for ",config$runtime)
  if (!length(artifacts)) return(rc_empty_records())
  progress <- rc_progress("Reading cache", vapply(artifacts, function(x)
    basename(dirname(dirname(x$path))), character(1)), verbose)
  records <- lapply(seq_along(artifacts), function(i) {
    progress(i)
    x <- artifacts[[i]]
    .rc_storage_read_record(x$path, x$cache, x$runtime, verify = verify)
  })
  progress()
  result <- do.call(rbind, records)
  key <- paste(result$runtime, result$package, result$version, result$hash, sep = "\r")
  # Enumeration follows configured cache priority. Exact duplicate identities in
  # later roots remain available on disk but are represented once in this view.
  result <- result[!duplicated(key), , drop = FALSE]
  rownames(result) <- NULL
  result
}

rc_record_dependencies <- function(record) {
  rc_assert_record(record, verify = FALSE)
  .rc_storage_read_dependencies(dirname(record$path))
}

#' Read per-artifact dependencies from the cache
#' @export
cache_dependencies <- function(config = NULL,
  verbose = TRUE) {
  rc_display(rc_manage("rc_cache_dependencies", config = rc_config(config),
                       verbose = verbose))
}

rc_cache_dependencies <- function(config, verbose) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  rc_management()
  rc_index_view(config, verbose)$deps
}

#' Verify cache artifacts without modifying them
#'
#' Returns one diagnostic row per final artifact, with `package`, `version`,
#' `hash`, `path`, `ok`, and `message`. Invalid artifacts have `ok = FALSE` and
#' their validation error in `message`; cache scanning/access errors still raise
#' an error. Empty caches return a zero-row diagnostic table.
#' @export
cache_verify <- function(config = NULL, verbose = TRUE,
                         packages = NULL) {
  rc_manage("rc_audit", config = rc_config(config), verbose = verbose,
            packages = packages, full = TRUE)
}

rc_audit <- function(config, verbose, packages = NULL, full = FALSE) {
  rc_management()
  config <- rc_config(config)
  if (!is.null(packages)) rc_package_names(packages)
  artifacts <- .rc_storage_artifacts(config, packages)
  if (!is.null(packages)) {
    names <- vapply(artifacts, function(x) basename(dirname(dirname(x$path))), character(1))
    absent <- setdiff(packages, names)
    if (length(absent)) stop("Missing cache packages: ", paste(absent, collapse = ", "))
  }
  empty <- data.frame(package = character(), version = character(),
                       hash = character(), path = character(), ok = logical(),
                       message = character(), stringsAsFactors = FALSE)
  verbose <- rc_scalar_flag(verbose,"verbose")
  if (verbose) message(if (full) "Auditing content of " else "Checking metadata for ",length(artifacts)," cached builds for ",config$runtime)
  if (!length(artifacts)) return(empty)
  progress <- rc_progress("Verifying cache", vapply(artifacts, function(x)
    basename(dirname(dirname(x$path))), character(1)), rc_scalar_flag(verbose,"verbose"))
  result <- lapply(seq_along(artifacts), function(i) {
    progress(i)
    x <- artifacts[[i]]
    hash <- NA_character_
    message <- tryCatch({
      hash <- unname(.rc_storage_complete(x$path)[["Package-SHA256"]])
      .rc_storage_read_record(x$path, x$cache, x$runtime, verify = full)
      ""
    }, error = function(e) conditionMessage(e))
    data.frame(package = basename(dirname(dirname(x$path))),
                version = basename(dirname(x$path)), hash = hash,
                path = x$path, ok = !nzchar(message), message = message,
                stringsAsFactors = FALSE)
  })
  progress()
  result <- do.call(rbind, result)
  if (verbose) message(sum(result$ok),if (full) " verified, " else " metadata checks passed, ",sum(!result$ok)," failed.")
  rc_display(result)
}

.rc_storage_source <- function(source, name, desc) {
  if (!is.null(source) && !is.null(names(source))) {
    if (anyNA(names(source)) || any(!nzchar(names(source))) || anyDuplicated(names(source)))
      stop("Named source references need unique, non-empty package names.", call. = FALSE)
    source <- if (name %in% names(source)) source[[name]] else NULL
  }
  if (!is.null(source)) {
    if (!is.character(source) || length(source) != 1L || is.na(source))
      stop("source must be one string, or a named string for each package.",
           call. = FALSE)
    return(source)
  }
  field <- function(x) .rc_storage_description_field(desc, x)
  if (identical(tolower(field("RemoteType")), "github") &&
      nzchar(field("RemoteUsername")) && nzchar(field("RemoteRepo"))) {
    ref <- paste0("github::", field("RemoteUsername"), "/", field("RemoteRepo"))
    if (nzchar(field("RemoteSubdir"))) ref <- paste0(ref, "/", field("RemoteSubdir"))
    revision <- if (nzchar(field("RemoteSha"))) field("RemoteSha") else field("RemoteRef")
    if (nzchar(revision)) ref <- paste0(ref, "@", revision)
    return(ref)
  }
  if (nzchar(field("RemoteUrl"))) return(field("RemoteUrl"))
  repo <- field("Repository")
  if (identical(repo, "CRAN")) return(paste0("cran::", name, "@", field("Version")))
  if (grepl("bioconductor", repo, ignore.case = TRUE))
    return(paste0("bioc::", name, "@", field("Version")))
  if (nzchar(repo)) return(paste0("repository:", repo, "::", name, "@", field("Version")))
  paste0("installed::", name, "@", field("Version"))
}

.rc_storage_readonly <- function(path, root_readonly = TRUE) {
  entries <- rc_timed("Directory traversal", .rc_storage_tree(path))
  files <- entries$path[entries$type == "file"]
  if (length(files)) {
    modes <- file.info(files)$mode
    executable <- bitwAnd(as.integer(modes), strtoi("111", base = 8L)) != 0L
    permissions <- ifelse(executable, "0555", "0444")
    if (!all(Sys.chmod(files, permissions, use_umask = FALSE)))
      stop("Cannot make cached package files read-only.", call. = FALSE)
  }
  directories <- entries$path[entries$type == "directory"]
  if (isTRUE(root_readonly)) directories <- c(directories, path)
  if (length(directories) &&
      !all(Sys.chmod(directories, "0555", use_umask = FALSE)))
    stop("Cannot make cache artifact directories read-only.", call. = FALSE)
  invisible(path)
}

.rc_storage_publish <- function(package, desc, hash, config, source) {
  root <- config$write_cache
  if (!length(root))
    stop("No writable cache is configured; the requested artifact is not cached.",
         call. = FALSE)
  namespace <- file.path(root, config$runtime)
  record_name <- desc[["Package"]]
  lock <- file.path(namespace, ".publish.lock")
  rc_with_lock(lock, {
    artifact <- rc_cache_slot(file.path(namespace, record_name, desc[["Version"]]), hash)
    if (.rc_storage_exists(artifact)) {
      return(.rc_storage_read_record(artifact, root, config$runtime, verify = FALSE))
    }
    staging <- file.path(namespace, ".staging")
    if (!dir.exists(staging) && !dir.create(staging, showWarnings = FALSE) &&
        !dir.exists(staging))
      stop("Cannot create cache staging directory: ", staging, call. = FALSE)
    stage <- tempfile(pattern = "artifact-", tmpdir = staging)
    if (!dir.create(stage)) stop("Cannot create cache staging area.", call. = FALSE)
    on.exit(if (.rc_storage_exists(stage)) rc_unlink_entry(stage), add = TRUE)
    metadata <- file.path(stage, ".rcommons")
    if (!dir.create(metadata)) stop("Cannot stage artifact metadata.")
    staged_package <- file.path(stage, desc[["Package"]])
    rc_timed(paste("Copy", record_name), fs::dir_copy(package, staged_package, overwrite = FALSE))
    rc_fault("cache_after_copy")
    if (!identical(rc_hash_package(staged_package), hash))
      stop("Package changed while it was being copied; nothing was published.",
           call. = FALSE)
    record <- data.frame(package = desc[["Package"]], version = desc[["Version"]],
                          hash = hash, runtime = config$runtime,
                          path = file.path(artifact, desc[["Package"]]), cache = root,
                          source = source,
                          built = .rc_storage_description_field(desc, "Built"),
                          published = format(Sys.time(), "%Y-%m-%dT%H:%M:%OS6Z",
                                               tz = "UTC"),
                          stringsAsFactors = FALSE)
    deps <- rc_parse_dependencies(desc, parent = record$package,
                                   parent_hash = hash)
    if (!identical(names(deps), names(.rc_empty_dependencies())))
      stop("Dependency parser returned an invalid table.", call. = FALSE)
    rc_timed("Metadata publication", {
      rc_atomic_save_rds(record, file.path(metadata, "record.rds"))
      utils::write.table(deps, file.path(metadata, "dependencies.tsv"), sep = "\t",
                   quote = TRUE, row.names = FALSE, na = "")
      marker <- matrix(c("rcommons-artifact-v1",
                          digest::digest(file = file.path(metadata, "record.rds"),
                                         algo = "sha256", serialize = FALSE),
                          digest::digest(file = file.path(metadata, "dependencies.tsv"),
                                         algo = "sha256", serialize = FALSE), hash),
                        nrow = 1L,
                        dimnames = list(NULL, c("Format", "Record-SHA256",
                                                "Dependencies-SHA256", "Package-SHA256")))
      write.dcf(marker, file.path(metadata, "COMPLETE"))
      .rc_storage_validate(record, stage, verify = FALSE, check_location = FALSE)
    })
    rc_fault("cache_after_complete")
    # Some filesystems require write permission on a directory moved between
    # parents. Its contents are already read-only; seal the container after the
    # atomic move, without ever exposing an incomplete package.
    rc_timed("Seal permissions including traversal", .rc_storage_readonly(stage, root_readonly = FALSE))
    if (rc_multiwriter(namespace)) {
      rc_shared_dir(dirname(dirname(artifact)))
      rc_shared_dir(dirname(artifact))
    }
    if (!dir.exists(dirname(artifact)) &&
        !dir.create(dirname(artifact), recursive = TRUE, showWarnings = FALSE) &&
        !dir.exists(dirname(artifact)))
      stop("Cannot create cache artifact parent directory.", call. = FALSE)
    if (.rc_storage_exists(artifact))
      stop("Cache destination appeared unexpectedly; refusing to replace it.",
           call. = FALSE)
    rc_fault("cache_before_publish")
    rc_index_pending(namespace, file.path(record$package, record$version, basename(artifact)))
    if (!file.rename(stage, artifact))
      stop("Cannot atomically publish cache artifact: ", artifact, call. = FALSE)
    if (!isTRUE(Sys.chmod(artifact, "0555", use_umask = FALSE)))
      stop("Published cache artifact but could not seal its container: ",
           artifact, call. = FALSE)
    rc_fault("cache_after_publish")
    .rc_storage_read_record(artifact, root, config$runtime, verify = FALSE)
  }, timeout = config$lock_timeout)
}

#' Import installed packages into an immutable shared cache
#'
#' The source library is never modified. Exact existing artifacts are reused,
#' including artifacts in read-only caches. New artifacts require `write_cache`.
#' Packages must be installed for the current R major/minor and platform. Internal
#' links in package contents must be materialized before import.
#' @export
cache_import <- function(library = .libPaths()[1L], packages = NULL,
                           config = NULL, source = NULL,
  verbose = TRUE) {
  # Force the default library before the worker resets its paths.
  rc_manage("rc_cache_import", library = library, packages = packages,
            config = rc_config(config), source = source, verbose = verbose)
}

rc_cache_import <- function(library, packages, config, source, verbose) {
  rc_management()
  library <- rc_normalize(library, mustWork = TRUE)
  if (length(library) != 1L || !dir.exists(library))
    stop("library must identify one installed-package directory.", call. = FALSE)
  verbose <- rc_scalar_flag(verbose,"verbose")
  automatic <- is.null(packages)
  if (automatic) {
    candidates <- list.files(library, full.names = FALSE, all.files = FALSE,
                              no.. = TRUE)
    candidates <- candidates[grepl("^[A-Za-z][A-Za-z0-9.]*$", candidates)]
    kinds <- vapply(file.path(library, candidates), .rc_storage_entry_type,
                     character(1L))
    # A broken library link is an error to diagnose, not a package to silently
    # omit from an import or migration.
    packages <- candidates[kinds %in% c("directory", "link")]
  }
  if (!is.character(packages) || anyNA(packages) ||
      any(!grepl("^[A-Za-z][A-Za-z0-9.]*$", packages)))
    stop("packages must contain installed package names.", call. = FALSE)
  packages <- unique(packages)
  if (verbose) message("Checking ",length(packages)," packages from ",library)
  if (!length(packages)) return(rc_empty_records())
  existing <- rc_cache_catalog(config, verify = FALSE, verbose=FALSE)
  imported <- list()
  progress <- rc_progress("Caching", packages, verbose)
  for (i in seq_along(packages)) {
    name <- packages[i]
    progress(i)
    result <- rc_import_one(library, name, config, source, existing, automatic)
    if (is.null(result)) next
    imported[[length(imported) + 1L]] <- result
  }
  progress()
  rc_index_flush(config)
  if (verbose) message(length(imported)," cached or reused, ",length(packages)-length(imported)," skipped.")
  if (!length(imported)) return(rc_empty_records())
  result <- do.call(rbind, imported)
  rownames(result) <- NULL
  rc_display(result)
}

rc_link_package <- function(target, link, method = "auto") {
  rc_management()
  method <- match.arg(method, c("auto", "symlink", "junction", "copy"))
  target <- rc_normalize(target, mustWork = TRUE)
  if (!dir.exists(target)) stop("Package link target is not a directory.",
                                call. = FALSE)
  link <- .rc_storage_entry_path(link)
  if (.rc_storage_exists(link))
    stop("Refusing to overwrite an existing library entry: ", link, call. = FALSE)
  if (!dir.exists(dirname(link)) &&
      !dir.create(dirname(link), recursive = TRUE, showWarnings = FALSE) &&
      !dir.exists(dirname(link)))
    stop("Cannot create library directory: ", dirname(link), call. = FALSE)
  if (method == "auto") method <- if (.Platform$OS.type == "windows")
    "junction" else "symlink"
  if (method == "junction" && .Platform$OS.type != "windows")
    stop("Junction links are supported only on Windows.", call. = FALSE)
  complete <- FALSE
  on.exit(if (!complete && .rc_storage_exists(link)) rc_unlink_entry(link),
          add = TRUE)
  if (method == "copy") {
    expected <- rc_hash_package(target)
    fs::dir_copy(target, link, overwrite = FALSE)
    if (!identical(rc_hash_package(link), expected))
      stop("Copied package failed content verification.", call. = FALSE)
  } else if (method == "junction") {
    create <- get("Sys.junction", envir = baseenv(), inherits = FALSE)
    if (!isTRUE(create(target, link)))
      stop("Cannot create Windows directory junction. Use link_method = 'copy' ",
           "explicitly if this filesystem cannot support links.", call. = FALSE)
  } else {
    if (!isTRUE(file.symlink(target, link)))
      stop("Cannot create package symlink. Use link_method = 'copy' explicitly ",
           "if this filesystem cannot support links.", call. = FALSE)
  }
  if (method != "copy" &&
      !.rc_storage_same_path(rc_normalize(link, mustWork = TRUE), target))
    stop("Created package link does not resolve to its intended target.",
         call. = FALSE)
  complete <- TRUE
  method
}

# Remove a directory entry without following links at any depth. This also
# removes private staging copies whose permissions were already made read-only.
rc_unlink_entry <- function(path) {
  rc_management()
  path <- .rc_storage_entry_path(path)
  kind <- .rc_storage_entry_type(path)
  if (kind == "missing") return(invisible(FALSE))
  if (kind == "link") {
    fs::link_delete(path)
  } else if (kind == "directory") {
    if (!isTRUE(Sys.chmod(path, "0700", use_umask = FALSE)))
      stop("Cannot make directory removable: ", path, call. = FALSE)
    children <- list.files(path, all.files = TRUE, full.names = TRUE, no.. = TRUE)
    for (child in children) rc_unlink_entry(child)
    fs::dir_delete(path)
  } else if (kind == "file") {
    if (!isTRUE(Sys.chmod(path, "0600", use_umask = FALSE)))
      stop("Cannot make file removable: ", path, call. = FALSE)
    fs::file_delete(path)
  } else {
    stop("Refusing to remove an unsupported filesystem entry: ", path,
         call. = FALSE)
  }
  if (.rc_storage_exists(path))
    stop("Failed to remove filesystem entry: ", path, call. = FALSE)
  invisible(TRUE)
}

rc_import_one <- function(library, name, config, source, existing, automatic = FALSE) {
  path <- rc_normalize(file.path(library, name), mustWork = TRUE)
  desc <- rc_read_description(path)
  if (!identical(unname(desc[["Package"]]), name))
    stop("Library entry name disagrees with DESCRIPTION: ", name, call. = FALSE)
  if (identical(.rc_storage_description_field(desc, "Priority"), "base")) {
    if (automatic) return(NULL)
    stop("Base R packages are supplied by R and cannot be imported: ", name,
         call. = FALSE)
  }
  .rc_storage_check_built(desc, path)
  hash <- rc_hash_package(path)
  hit <- existing[existing$package == name & existing$version == desc[["Version"]] &
                    existing$hash == hash, , drop = FALSE]
  if (nrow(hit)) {
    result <- hit[1L, , drop = FALSE]
    rc_assert_record(result, verify = FALSE)
  } else {
    result <- .rc_storage_publish(path, desc, hash, config,
                                   .rc_storage_source(source, name, desc))
  }
  result
}
