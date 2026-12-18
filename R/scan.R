# A metadata-only warm path. Do not parse or execute an analysis at startup.
rc_code_files <- function(dir) {
  entries <- list.files(dir, full.names = TRUE, no.. = TRUE)
  entries <- entries[!basename(entries) %in% c("library_catalogs", "node_modules",
    "renv", "packrat", "venv", "site-library", "user_project", "_site", "_book",
    "_freeze", "cache", "dist", "build", "vendor", "u_p")]
  entries <- entries[!grepl("(_files|_cache|[.]Rcheck)$", entries)]
  if (!length(entries)) return(character())
  links <- Sys.readlink(entries)
  entries <- entries[is.na(links) | !nzchar(links)]
  isdir <- dir.exists(entries)
  c(grep("[.](r|rmd|qmd|rnw)$", entries[!isdir], ignore.case = TRUE, value = TRUE),
    unlist(lapply(entries[isdir], rc_code_files), use.names = FALSE))
}

rc_code_text <- function(path) {
  lines <- readLines(path, warn = FALSE, encoding = "UTF-8")
  if (!grepl("[.]r$", path, ignore.case = TRUE)) {
    sweave <- grepl("[.]rnw$", path, ignore.case = TRUE)
    start <- if (sweave) "^\\s*<<.*>>=" else "^\\s*[\x60~]{3,}\\s*\\{[rR]([, }]|$)"
    end <- if (sweave) "^\\s*@\\s*$" else "^\\s*[\x60~]{3,}\\s*$"
    inside <- FALSE
    for (i in seq_along(lines)) {
      if (!inside) {
        inside <- grepl(start, lines[i], perl = TRUE)
        lines[i] <- ""
      } else if (grepl(end, lines[i], perl = TRUE)) {
        inside <- FALSE
        lines[i] <- ""
      }
    }
  }
  paste(lines, collapse = "\n")
}

rc_code_hits <- function(files) {
  if (!length(files)) return(list())
  text <- unname(vapply(files, rc_code_text, character(1)))
  # Consume quoted text and comments as complete matches so embedded examples
  # never become separate hits. Literal package arguments precede this rule.
  name <- "[A-Za-z][A-Za-z0-9.]*"
  fun <- "(?:library|requireNamespace|require|loadNamespace|data_attach)"
  arg <- paste0("\\b", fun, "\\s*\\(\\s*(?:(?:package|collection)\\s*=\\s*)?",
                "(?:\\x22",name,"\\x22|'",name,"'|",name,")(?=\\s*[,\\)])")
  tokens <- paste0("#[^\\n]*|\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'|",
                   arg, "|\\b", name, "\\s*:::{0,1}")
  pieces <- regmatches(text, gregexpr(tokens, text, perl = TRUE))
  which_file <- rep.int(seq_along(files), lengths(pieces))
  x <- unlist(pieces, use.names = FALSE)
  keep <- !grepl("^[#\"']", x)
  x <- x[keep]
  which_file <- which_file[keep]
  ns <- grepl("::$", x)
  literals <- x[!ns]
  quoted <- grepl("[\"']", literals)
  keep <- quoted | grepl("^(library|require)\\s*\\(", literals)
  pkg <- sub("^.*\\(\\s*((package|collection)\\s*=\\s*)?[\"']?", "", literals[keep], perl = TRUE)
  pkg <- sub("[\"']$", "", pkg)
  method <- sub("\\s*\\(.*$", "", literals[keep], perl = TRUE)
  packages <- c(sub("\\s*:+$", "", x[ns]), pkg)
  methods <- c(rep("namespace",sum(ns)), method)
  groups <- factor(c(which_file[ns], which_file[!ns][keep]), levels=seq_along(files))
  hits <- if (length(packages)) paste(packages, methods, sep=":") else character()
  unname(split(hits, groups))
}

rc_scan <- function(project, config, full = FALSE, write = TRUE) {
  paths <- rc_project_paths(project, config)
  idx <- file.path(paths$root, "scan-v1.rds")
  target <- file.path(project, "library_catalogs", "required_packages.tsv")
  extra <- file.path(project, "required_packages.txt")
  files <- rc_code_files(project)
  if (file.exists(extra)) files <- c(files, extra)
  files <- sort(unique(files), method = "radix")
  info <- file.info(files, extra_cols = FALSE)
  if (anyNA(info$size)) stop("Cannot stat a project source file.")
  stamp <- paste(info$size, sprintf("%.9f",as.numeric(info$mtime)), sprintf("%.9f",as.numeric(info$ctime)))
  old <- if (!full && file.exists(idx)) tryCatch(readRDS(idx),error=function(e) NULL)
  match_old <- match(files, old$files)
  changed <- is.na(match_old) | stamp != old$stamp[match_old]
  if (is.null(old)) changed <- rep(TRUE, length(files))
  unchanged <- !is.null(old) && identical(old$files, files) && !any(changed)
  if (unchanged && (!write || (isTRUE(old$written) && file.exists(target)))) return(old$table)
  hits <- vector("list", length(files))
  if (any(!changed)) hits[!changed] <- old$hits[match_old[!changed]]
  code <- changed & files != extra
  if (any(code)) hits[code] <- rc_code_hits(files[code])
  if (any(changed & files == extra)) {
    manual <- unique(trimws(sub("#.*$", "", readLines(extra, warn = FALSE))))
    manual <- rc_package_names(manual[nzchar(manual)])
    hits[[match(extra,files)]] <- if (length(manual)) paste0(manual,":manual") else character()
  }
  all <- unlist(hits,use.names=FALSE)
  names_found <- sub(":.*$", "", all)
  file_id <- rep.int(seq_along(hits), lengths(hits))
  pkgs <- sort(unique(names_found), method="radix")
  pkgs <- setdiff(pkgs, c("base", "compiler", "datasets", "graphics", "grDevices",
    "grid","methods","parallel","splines","stats","stats4","tcltk","tools","utils"))
  ids <- match(names_found,pkgs)
  counts <- tabulate(ids[!duplicated(paste(file_id,ids))],nbins=length(pkgs))
  by_pkg <- split(sub("^[^:]*:", "", all), factor(ids,levels=seq_along(pkgs)))
  tab <- data.frame(package=pkgs, files=counts,
    methods=vapply(by_pkg,function(x) paste(sort(unique(x),method="radix"),collapse=","),character(1)),
    row.names=NULL)
  if (write && (!identical(tab,old$table) || !file.exists(target) || full || !isTRUE(old$written))) {
    parent <- dirname(target)
    if (!dir.exists(parent)) dir.create(parent, showWarnings = FALSE)
    if (isTRUE(nzchar(Sys.readlink(parent),keepNA=TRUE)) || isTRUE(nzchar(Sys.readlink(target),keepNA=TRUE)))
      stop("Cannot write requirements through a symbolic link.")
    tmp <- tempfile(".rcommons-scan-",tmpdir=parent)
    on.exit(unlink(tmp), add=TRUE)
    rc_write_tsv(tab,tmp)
    if (!file.exists(target) || !identical(unname(tools::md5sum(tmp)),unname(tools::md5sum(target))))
      if (!file.rename(tmp,target)) stop("Could not refresh required_packages.tsv")
  }
  if (!dir.exists(paths$root)) dir.create(paths$root, recursive=TRUE,showWarnings=FALSE)
  tmp <- tempfile("scan-",tmpdir=paths$root)
  on.exit(unlink(tmp), add=TRUE)
  saveRDS(list(files=files,stamp=stamp,hits=hits,table=tab,written=write),tmp,compress=FALSE)
  if (!file.rename(tmp,idx)) stop("Cannot save the dependency scan index.")
  tab
}

scan_dependencies <- function(project = getwd(), config = NULL, full = FALSE,
  verbose = getOption("rcommons.verbose", interactive())) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  project <- rc_project(project)
  if (verbose) message(if (full) "Scanning all saved code in " else "Checking changed files in ",project)
  tab <- rc_scan(project, rc_config(config), rc_scalar_flag(full,"full"))
  if (verbose) message(nrow(tab)," direct packages recorded in ",file.path(project,"library_catalogs","required_packages.tsv"))
  tab
}

rc_autoscan <- function(project, config, verbose = FALSE) {
  if (isTRUE(config$scan_dependencies))
    tryCatch(suppressWarnings(scan_dependencies(project, config,verbose=verbose)),
      error=function(e) if (verbose) message("Dependency scan skipped. ",conditionMessage(e)))
  invisible(NULL)
}
