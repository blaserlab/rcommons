# pak 0.11 reports all failed transfers in the nested condition message.
# Never use a URL or unchecked package name from that message as a reference.
rc_failed_binaries <- function(failure, plan) {
  if (!length(failure)) return(character())
  text <- gsub("\033\\[[0-9;]*m", "", failure)
  pattern <- "Failed to download [A-Za-z][A-Za-z0-9.]* from "
  matches <- unlist(regmatches(text, gregexpr(pattern, text)), use.names = FALSE)
  failed <- unique(sub(" from $", "", sub("^Failed to download ", "", matches)))
  if (!length(failed)) return(character())
  rows <- match(failed, plan$package)
  if (anyNA(rows) || !all(c("version","platform","type") %in% names(plan)))
    return(character())
  selected <- plan[rows, , drop = FALSE]
  if (!all(selected$type %in% c("standard","cran","bioc") &
           !is.na(selected$platform) & nzchar(selected$platform) &
           selected$platform != "source" & !is.na(selected$version) &
           nzchar(selected$version))) return(character())
  failed
}

rc_public_linux <- function(repos) {
  identical(unname(sub("/$", "", repos)),
    "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
}

rc_source_candidates <- function(name, version) {
  file <- paste0(name, "_", version, ".tar.gz")
  c(paste0("https://packagemanager.posit.co/cran/latest/src/contrib/", file),
    paste0("https://cloud.r-project.org/src/contrib/", file),
    paste0("https://cloud.r-project.org/src/contrib/Archive/", name, "/", file))
}

# Resolve source archives before asking pak to solve the graph again.
rc_source_repo <- function(root, packages, versions, candidates = rc_source_candidates) {
  contrib <- file.path(root, "src", "contrib")
  dir.create(contrib, recursive = TRUE)
  for (i in seq_along(packages)) {
    name <- packages[i]
    version <- versions[i]
    if (!grepl("^[A-Za-z][A-Za-z0-9.]*$",name) ||
        !grepl("^[0-9]+([.-][0-9]+)*$",version)) stop("Invalid repository pin.")
    path <- file.path(contrib, paste0(name, "_", version, ".tar.gz"))
    problems <- character()
    for (url in candidates(name,version)) {
      message("Fetching source for ", name, " ", version, " from ", url)
      problem <- tryCatch({
        status <- suppressWarnings(utils::download.file(url, path, quiet=TRUE, mode="wb"))
        if (status != 0L) stop("download returned status ",status)
        tools::write_PACKAGES(contrib, type="source", latestOnly=FALSE)
        index <- read.dcf(file.path(contrib,"PACKAGES"))
        if (!any(index[,"Package"] == name & index[,"Version"] == version))
          stop("missing or incorrect package identity")
        NULL
      }, error=conditionMessage)
      if (is.null(problem)) break
      unlink(path)
      problems <- c(problems, paste(url, problem))
    }
    if (!file.exists(path)) stop("Cannot obtain exact source for ", name, " ", version,
                                  ".\n", paste(problems, collapse="\n"), call.=FALSE)
  }
  paste0("file://", normalizePath(root, winslash="/"))
}

rc_pak_stage <- function(metadata, stage, upgrade, dependencies, type, reference = NULL) {
  refs <- attr(metadata, "rcommons.pak_refs")
  roots <- attr(metadata, "rcommons.requested_packages")
  attempt <- function(request) tryCatch({
    pak::pkg_install(request, lib = c(stage, reference), upgrade = upgrade,
                     ask = FALSE, dependencies = dependencies)
    NULL
  }, error = function(e) conditionMessage(e))
  failure <- attempt(refs)
  failed <- if (type == "auto") rc_failed_binaries(failure, metadata)
  if (length(failed)) {
    labels <- paste(failed, metadata$version[match(failed, metadata$package)])
    message("Binary download failed. Retrying from source once for ",
            paste(labels, collapse = ", "), ".")
    retry <- unique(c(refs, paste0(failed, "=?source")))
    repos <- getOption("repos")
    on.exit(options(repos=repos),add=TRUE)
    plan <- tryCatch({
      rows <- match(failed, metadata$package)
      public <- failed[metadata$type[rows] %in% c("standard","cran")]
      if (length(public) && rc_public_linux(repos)) {
        root <- tempfile("rcommons-source-")
        on.exit(unlink(root, recursive=TRUE), add=TRUE)
        local <- rc_source_repo(root, public, metadata$version[match(public,metadata$package)])
        options(repos=c(rcommonsSource=local, repos))
      }
      next_plan <- pak::pkg_deps(retry, upgrade = upgrade, dependencies = dependencies)
      selected <- next_plan[match(failed, next_plan$package), , drop = FALSE]
      if (!isTRUE(all(selected$platform == "source")) ||
          !identical(as.character(selected$version),
                     as.character(metadata$version[match(failed, metadata$package)])))
        stop("pak could not select the exact source versions.")
      next_plan
    }, error = identity)
    if (inherits(plan, "error")) {
      reason <- conditionMessage(plan)
    } else {
      metadata <- plan
      reason <- attempt(retry)
    }
    failure <- if (length(reason)) paste(failure, "Source retry failed:", reason, sep = "\n")
  }
  list(packages = roots, metadata = metadata, failure = failure)
}
