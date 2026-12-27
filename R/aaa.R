.rc_state <- new.env(parent = emptyenv())

.onLoad <- function(libname, pkgname) {
  .rc_state$bootstrap <- unique(c(libname, .libPaths()))
}

# Load management dependencies only when an explicit management operation needs
# them. Project libraries take precedence; the bootstrap path is a fallback only
# for rcommons' own infrastructure, never appended to the user's .libPaths().
rc_management <- function() {
  paths <- unique(c(.libPaths(), .rc_state$bootstrap))
  for (package in c("digest", "filelock", "fs"))
    loadNamespace(package, lib.loc = paths)
  invisible(NULL)
}

rc_now <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%OS6Z", tz = "UTC")

rc_one_string <- function(x, name) {
  if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(x))
    stop(name, " must be one nonempty character string.", call. = FALSE)
  x
}

rc_package_names <- function(x) {
  if (!is.character(x) || anyNA(x) || any(!grepl("^[A-Za-z][A-Za-z0-9.]*$", x)))
    stop("Package names must contain only letters, digits, and dots, and start with a letter.", call. = FALSE)
  unique(x)
}

rc_fault <- function(stage) {
  # Explicit injectable hook used by failure/recovery tests. No default effect.
  hook <- getOption("rcommons.test.fault")
  if (is.function(hook)) hook(stage)
  invisible(NULL)
}

# Only reconcile the bootstrap namespace across physically different roots.
# Use the same fixed identity files as the worker handshake. No tree walk.
rc_bootstrap_match <- function(name, first, second) {
  if (name != "rcommons") return(FALSE)
  files <- c("DESCRIPTION", "NAMESPACE", "R/rcommons.rdb", "R/rcommons.rdx")
  a <- unname(tools::md5sum(file.path(first,files)))
  b <- unname(tools::md5sum(file.path(second,files)))
  !anyNA(a) && identical(a,b)
}

# Resolve session defaults before this boundary. Management calls do not
# rescan or reactivate projects. Reuse an existing install or migration worker.
rc_manage <- function(fun, ...) {
  args <- list(...)
  if (rc_worker()) return(do.call(get(fun, asNamespace("rcommons")), args))
  rc_subprocess(fun, args, stream = isTRUE(args$verbose), management = TRUE)
}

rc_subprocess <- function(fun, args, config = NULL, stream = FALSE, management = FALSE) {
  if (is.null(config)) config <- args$config
  root <- tempfile("rcommons-child-")
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE), add = TRUE)
  pkgpath <- getNamespaceInfo(asNamespace("rcommons"), "path")
  # R may resolve a library symlink to <hash>/package. That parent is not an R
  # library: locate the actual library entry used to load this exact namespace.
  candidates <- unique(c(.rc_state$bootstrap, .libPaths(), dirname(pkgpath)))
  matches <- vapply(candidates, function(lib) {
    entry <- file.path(lib, "rcommons")
    dir.exists(entry) && identical(rc_normalize(entry, mustWork = TRUE),
                                  rc_normalize(pkgpath, mustWork = TRUE))
  }, logical(1))
  if (!any(matches))
    stop("The bootstrap library no longer contains the loaded rcommons build. Restart R with a stable bootstrap library.", call. = FALSE)
  package_library <- candidates[which(matches)[1L]]
  payload <- list(fun = fun, args = args, libs = unique(c(config$site_library, package_library, .rc_state$bootstrap)),
                  package_library = package_library, management = management,
                  bioc_version = config$bioc_version,
                  group = if (management) getOption("rcommons.group"),
                  http_options = options()[startsWith(names(options()), "async_http_") |
                    names(options()) %in% c("rcommons.timing", "pkg.package_cache_dir", "pkg.cache_dir",
                                           "pkg.metadata_cache_dir")],
                  test_fault = getOption("rcommons.test.fault"))
  identity_files <- c("DESCRIPTION", "NAMESPACE", "R/rcommons.rdb", "R/rcommons.rdx")
  payload$identity_files <- identity_files
  payload$identity <- unname(tools::md5sum(file.path(pkgpath, identity_files)))
  # Establish the exact namespace before deserializing any caller objects.
  # RDS closures can reference a namespace and otherwise load a default-library
  # copy while readRDS() runs, before the requested library is in effect.
  saveRDS(payload[c("libs", "package_library", "identity_files", "identity", "bioc_version")],
           file.path(root, "bootstrap.rds"))
  saveRDS(payload, file.path(root, "input.rds"))
  script <- c(
    "args <- commandArgs(trailingOnly = TRUE)",
    "bootstrap <- readRDS(args[1L])",
    # --vanilla skips managed profiles. Apply the pin before loading any
    # namespaces, even those referenced by objects in the main payload.
    "if (!is.null(bootstrap$bioc_version)) Sys.setenv(R_BIOC_VERSION = bootstrap$bioc_version)",
    ".libPaths(bootstrap$libs, include.site = FALSE)",
    "invisible(loadNamespace('rcommons', lib.loc = bootstrap$package_library))",
    "actual <- normalizePath(getNamespaceInfo(asNamespace('rcommons'), 'path'), winslash='/')",
    "expected <- normalizePath(file.path(bootstrap$package_library,'rcommons'), winslash='/')",
    "if (!identical(actual,expected)) stop('Child process loaded a different rcommons build')",
    "identity <- unname(tools::md5sum(file.path(actual,bootstrap$identity_files)))",
    "if (anyNA(identity) || !identical(identity,bootstrap$identity)) stop('Child process code checksum does not match caller')",
    "input <- readRDS(args[2L])",
    "options(rcommons.worker=TRUE, rcommons.worker.verbose=isTRUE(input$args$verbose), rcommons.test.fault=input$test_fault)",
    "if (length(input$http_options)) options(input$http_options)",
    "warnings <- list()",
    "if (input$management) options(rcommons.group = input$group)",
    "result <- tryCatch(withCallingHandlers(",
    "  list(ok=TRUE, value=do.call(get(input$fun, asNamespace('rcommons')), input$args)),",
    "  warning=function(w) {",
    "    if (inherits(w, 'rcommons_catalog_warning') || input$management) {",
    "      warnings[[length(warnings)+1L]] <<- w",
    "      invokeRestart('muffleWarning')",
    "    }",
    "  }), error=function(e) list(ok=FALSE, error=conditionMessage(e)))",
    "result$warnings <- warnings",
    "saveRDS(result,args[3L])",
    "if (!isTRUE(result$ok)) quit(status=1L)"
  )
  writeLines(script, file.path(root, "child.R"))
  log <- file.path(root, "output.log")
  destination <- if (stream) "" else log
  status <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
    c("--vanilla", shQuote(file.path(root, "child.R")), shQuote(file.path(root, "bootstrap.rds")),
      shQuote(file.path(root, "input.rds")),
      shQuote(file.path(root, "output.rds"))), stdout = destination,
      stderr = destination))
  if (!stream && isTRUE(getOption("rcommons.timing")) && file.exists(log)) {
    lines <- grep("^\\[rcommons\\]", readLines(log, warn = FALSE), value = TRUE)
    if (length(lines)) message(paste(lines, collapse = "\n"))
  }
  if (!file.exists(file.path(root, "output.rds"))) {
    detail <- if (file.exists(log)) paste(readLines(log, warn = FALSE), collapse = "\n") else "See the worker output above."
    stop("R subprocess failed before returning a result:\n", detail, call. = FALSE)
  }
  result <- readRDS(file.path(root, "output.rds"))
  for (item in result$warnings) warning(item)
  if (!identical(status, 0L) || !isTRUE(result$ok)) stop(result$error, call. = FALSE)
  result$value
}

rc_init_subprocess <- function(project, config) {
  rc_subprocess("init", list(project = project, packages = NULL, config = config, activate = FALSE))
  invisible(NULL)
}

rc_worker <- function() isTRUE(getOption("rcommons.worker"))

rc_mutation <- function(fun, args, project, config, activate_after = FALSE) {
  active <- getOption("rcommons.active")
  # Stop before a lengthy pak run or an import. rc_commit also checks the
  # library under the writer lock in case an external installer ran meanwhile.
  if (fun %in% c("install", "restore", "rebuild", "remove", "rollback",
                 "migrate_library", "cache_resume")) {
    paths <- rc_project_paths(project, config)
    if (identical(active$project, project) && !identical(active$generation, paths$generation) &&
        file.exists(file.path(active$generation, "manifest.rds"))) {
      previous <- list(library = active$project_library)
      changes <- rc_external_scan(previous, readRDS(file.path(active$generation, "manifest.rds")))
      if (length(changes$packages) || length(changes$unsafe))
        stop("External changes in an older session library. Review and preserve them before restarting: ",
             active$project_library, call. = FALSE)
    }
    rc_external_guard(paths, config)
  }
  verbose <- isTRUE(args$verbose)
  started <- proc.time()[["elapsed"]]
  label <- if (fun == "rc_external_update") args$action else fun
  if (verbose && fun != "install") message("rcommons::",label,"() for ",project)
  value <- rc_subprocess(fun, args, config, stream = verbose)
  root <- rc_project_root(project)
  if (!is.null(root)) rc_autoscan(root, config, verbose)
  if (!is.null(root) && (isTRUE(activate_after) ||
      (!is.null(active) && identical(active$project, root)))) {
    error <- tryCatch({rc_activate(root, config, verbose = verbose); NULL}, error = identity)
    if (inherits(error, "error")) {
      attr(value, "restart_required") <- TRUE
      warning("The new project generation was committed. Restart R to use it; this session retains its previous library. ",
              conditionMessage(error), call. = FALSE)
    } else if (label == "discard" && length(intersect(value$package, loadedNamespaces()))) {
      # An external addition can be loaded but absent from both manifests.
      attr(value, "restart_required") <- TRUE
      warning("Restart R to unload discarded packages.", call. = FALSE)
    }
  }
  if (verbose && fun != "install")
    message(sprintf("%s finished in %.1fs.",if (fun=="init") "Library initialization" else label,proc.time()[["elapsed"]]-started))
  invisible(value)
}
