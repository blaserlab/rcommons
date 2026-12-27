# Run from the checkout or a directory with one built archive, in a clean R.
# Override the root only for a different allocation or a disposable pilot.
local({
  root <- normalizePath(Sys.getenv("RCOMMONS_GROUP_ROOT", "/fs/ess/PAS2413/rcommons"),
                        mustWork = TRUE)
  checkout <- file.exists("inst/bootstrap/install.R") && file.exists("DESCRIPTION")
  render <- Sys.getenv("RCOMMONS_BUILD_VIGNETTES", "TRUE")
  if (!render %in% c("TRUE", "FALSE")) stop("Set RCOMMONS_BUILD_VIGNETTES to TRUE or FALSE.")
  render <- as.logical(render)
  if (checkout) {
    version <- read.dcf("DESCRIPTION")[1L, "Version"]
  } else {
    archive <- list.files(pattern = "^rcommons_[0-9.]+[.]tar[.]gz$")
    if (length(archive) != 1L) stop("Supply a checkout or exactly one rcommons source archive.")
    version <- sub("^rcommons_(.*)[.]tar[.]gz$", "\\1", archive)
  }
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
  repos <- getOption("repos")
  if (!length(repos) || any(repos == "@CRAN@")) repos <- c(CRAN = "https://cloud.r-project.org")
  missing <- setdiff(needed, rownames(utils::installed.packages(lib.loc = lib)))
  if (length(missing)) utils::install.packages(missing, lib = lib, repos = repos)
  for (pkg in needed) if (!length(find.package(pkg, lib.loc = lib, quiet = TRUE)))
    stop("Missing ", pkg, " in ", lib, ". Install it there before retrying.")
  if (!file.exists(file.path(lib, "rcommons", "DESCRIPTION"))) {
    if (checkout) {
      if (render) {
        build <- paste0(lib, "-build")
        if (!dir.exists(build)) dir.create(build, mode = "2750")
        check(build)
        missing <- setdiff(c("knitr", "rmarkdown"), rownames(utils::installed.packages(lib.loc = build)))
        if (length(missing)) utils::install.packages(missing, lib = build, repos = repos)
      }
      source("inst/bootstrap/install.R", local = TRUE)
      install_rcommons(lib, build_vignettes = render)
    } else {
      utils::install.packages(archive, lib = lib, repos = NULL, type = "source")
    }
  }
  if (utils::packageVersion("rcommons", lib.loc = lib) != version)
    stop("Review the installed version before upgrading the shared library.")
  if (render && !nrow(utils::vignette(package = "rcommons", lib.loc = lib)$results))
    stop("Missing vignettes. Install a built archive or rebuild from the checkout.")
  if (root == "/fs/ess/PAS2413/rcommons") {
    rcommons::setup_group(root, project_guard="enforce", publishers="blas02",
      protected_paths=file.path(dirname(root), c("data/raw","refdata")))
  } else rcommons::setup_group(root)
  message("Group ready. In a fresh session run source(",
          encodeString(file.path(root, "bootstrap", "setup_user.R"), quote = '"'), ")")
})
