# Run from the directory containing the rcommons archive, in a clean R.
# Override the root only for a different allocation or a disposable pilot.
local({
  root <- normalizePath(Sys.getenv("RCOMMONS_GROUP_ROOT", "/fs/ess/PAS2413/rcommons"),
                        mustWork = TRUE)
  archive <- normalizePath("rcommons_0.1.0.9019.tar.gz", mustWork = TRUE)
  if ("rcommons" %in% loadedNamespaces())
    stop("Start a clean session with R --vanilla using the intended R module.")
  previous <- Sys.umask("0027")
  on.exit(Sys.umask(previous))
  check <- function(p) {
    if (!dir.exists(p) || normalizePath(p) != p || file.access(p, 3L) != 0L ||
        bitwAnd(as.integer(file.info(p)$mode), 18L) != 0L)
      stop("Expected an owner-writable protected directory at ", p)
  }
  check(root)
  check(file.path(root, "tools"))
  lib <- file.path(root, "tools", paste0("R-", getRversion()[1, 1:2]))
  if (!dir.exists(lib)) dir.create(lib, mode = "2750")
  check(lib)
  .libPaths(c(lib, .Library), include.site = FALSE)
  needed <- c("digest", "filelock", "fs", "pak", "rstudioapi")
  missing <- setdiff(needed, rownames(utils::installed.packages(lib.loc = lib)))
  if (length(missing)) {
    repos <- getOption("repos")
    if (!length(repos) || any(repos == "@CRAN@")) repos <- c(CRAN = "https://cloud.r-project.org")
    utils::install.packages(missing, lib = lib, repos = repos)
  }
  for (pkg in needed) if (!length(find.package(pkg, lib.loc = lib, quiet = TRUE)))
    stop("Missing ", pkg, " in ", lib, ". Install it there before retrying.")
  if (!file.exists(file.path(lib, "rcommons", "DESCRIPTION")))
    utils::install.packages(archive, lib = lib, repos = NULL, type = "source")
  if (utils::packageVersion("rcommons", lib.loc = lib) != "0.1.0.9019")
    stop("Review the installed version before upgrading the shared library.")
  if (root == "/fs/ess/PAS2413/rcommons") {
    rcommons::setup_group(root, project_guard="enforce", publishers="blas02",
      protected_paths=file.path(dirname(root), c("data/raw","refdata")))
  } else rcommons::setup_group(root)
  message("Group ready. In a fresh session run source(",
          encodeString(file.path(root, "bootstrap", "setup_user.R"), quote = '"'), ")")
})
