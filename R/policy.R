# Use the login identity at startup. The OS controls actual publication rights.
rc_policy <- function(policy, publishers, login = unname(Sys.info()[["user"]])) {
  if (!is.character(publishers) || anyNA(publishers) || any(!nzchar(publishers)))
    stop("publishers must be a character vector of login names.")
  if (login %in% publishers) "shared" else policy
}

rc_can_publish <- function(cache, runtime) {
  ns <- file.path(cache, runtime)
  if (!dir.exists(ns)) return(unname(file.access(cache, 3L) == 0L))
  dirs <- file.path(ns, c(".staging", ".rcommons"))
  lock <- file.path(ns, ".publish.lock")
  isTRUE(file.access(ns, 3L) == 0L && all(file.access(dirs[dir.exists(dirs)], 3L) == 0L) &&
           (!file.exists(lock) || file.access(lock, 6L) == 0L))
}

rc_scopes <- function(cfg, scope) {
  if (scope == "effective") return(cfg$cache)
  root <- getOption("rcommons.group")
  if (!length(root) || !file.path(root, "cache") %in% cfg$cache)
    stop("Explicit group scopes require the active group configuration.")
  shared <- file.path(root, "cache")
  personal <- path.expand("~/.rcommons/cache")
  switch(scope, shared = shared, personal = personal, all = c(shared, personal))
}

# Keep writable infrastructure separate from sealed hash directories.
rc_multiwriter <- function(ns) {
  .Platform$OS.type == "unix" && file.exists(file.path(ns, ".group-writers"))
}

rc_shared_dir <- function(path) {
  made <- dir.create(path, mode = "2770", showWarnings = FALSE)
  if (.rc_storage_entry_type(path) != "directory") stop("Invalid shared directory: ", path)
  if (made && !Sys.chmod(path, "2770", use_umask = FALSE))
    stop("Cannot set shared directory permissions: ", path)
  if (file.access(path, 3L) != 0L) stop("Cannot publish in ", path)
}

rc_timed <- function(label, expression) {
  if (!isTRUE(getOption("rcommons.timing"))) return(force(expression))
  start <- proc.time()[["elapsed"]]
  on.exit(message(sprintf("[rcommons] %s %.3f s", label, proc.time()[["elapsed"]] - start)))
  force(expression)
}
