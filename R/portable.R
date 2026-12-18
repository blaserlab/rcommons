# Publish only fields that identify builds, never host paths or credentials.
rc_portable <- function(records, deps, directory) {
  tab <- records[, c("package","version","source","hash","runtime"), drop = FALSE]
  public <- grepl("^(?:(?:cran|standard|bioc|installed)::[A-Za-z0-9.]+@[0-9.-]+|(?:[A-Za-z0-9.]+=)?github::[A-Za-z0-9_./-]+@[a-fA-F0-9]{7,64})$",tab$source, perl = TRUE)
  bad <- !public
  if (any(bad)) tab$source[bad] <- paste0("installed::",tab$package[bad],"@",tab$version[bad])
  rc_write_tsv(tab[order(tab$package, method = "radix"),,drop=FALSE], file.path(directory,"catalog.tsv"))
  idx <- order(deps$parent, deps$package, deps$field, deps$op, deps$version, method = "radix")
  rc_write_tsv(deps[idx,,drop=FALSE], file.path(directory,"dependencies.tsv"))
}

# Old private generations are immutable. Convert only the exported TSVs.
rc_export_paths <- function(paths, dir) {
  header <- readLines(paths$catalog,n=1L,warn=FALSE)
  if (length(header) && grepl('"path"',header,fixed=TRUE)) {
    m <- readRDS(paths$manifest)
    dir.create(dir)
    rc_portable(m$records,m$dependencies,dir)
    paths$catalog <- file.path(dir,"catalog.tsv")
    paths$dependencies <- file.path(dir,"dependencies.tsv")
  }
  paths
}

rc_revision <- function(project, ref) {
  rc_scalar_text(ref,"ref")
  if (startsWith(ref,"-") || grepl("[[:cntrl:]]",ref)) stop("Invalid Git revision.")
  hash <- rc_git(project,"rev-parse","--verify",paste0(ref,"^{commit}"))
  if (length(hash)!=1L || !grepl("^[a-f0-9]{40,64}$",hash)) stop("Unknown Git commit.")
  hash
}

catalogs <- function(project = getwd(), ref = NULL,
  verbose = getOption("rcommons.verbose", interactive())) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  project <- rc_project(project)
  if (verbose) message("Listing user catalogs in ",project,if (!is.null(ref)) paste("at",ref))
  paths <- if (is.null(ref)) {
    root <- file.path(project,"library_catalogs")
    users <- list.dirs(root,recursive=FALSE)
    dirs <- unlist(lapply(users,list.dirs,recursive=FALSE),use.names=FALSE)
    dirs <- dirs[file.exists(file.path(dirs,"catalog.tsv"))]
    if (!length(dirs)) character() else file.path("library_catalogs",basename(dirname(dirs)),basename(dirs),"catalog.tsv")
  } else rc_git(project,"ls-tree","-r","--name-only",rc_revision(project,ref),"--","library_catalogs")
  paths <- grep("^library_catalogs/u-[A-Za-z0-9._-]+/R-[A-Za-z0-9._-]+/catalog[.]tsv$",paths,value=TRUE)
  data.frame(user=sub("^u-","",basename(dirname(dirname(paths)))),
             runtime=basename(dirname(paths)),file=paths,stringsAsFactors=FALSE)
}

rc_named_snapshot <- function(name, project, config, ref = NULL, runtime = NULL) {
  listing <- catalogs(project,ref)
  ids <- unique(c(name,sub("^u-","",rc_user_key(name))))
  choices <- listing[listing$user %in% ids,,drop=FALSE]
  if (!is.null(runtime)) choices <- choices[choices$runtime==rc_scalar_text(runtime,"runtime"),,drop=FALSE]
  if (nrow(choices)>1L && is.null(runtime)) {
    hit <- choices$runtime==rc_library_runtime(config)
    if (!any(hit)) hit <- choices$runtime == rc_legacy_runtime(config)
    if (sum(hit)==1L) choices <- choices[hit,,drop=FALSE]
  }
  if (!nrow(choices)) stop("No matching catalog for ",name,". See catalogs().",call.=FALSE)
  if (nrow(choices)!=1L) stop("Multiple catalogs match. Select runtime from catalogs().",call.=FALSE)
  if (is.null(ref)) {
    lines <- readLines(file.path(project,choices$file),warn=FALSE,encoding="UTF-8")
  } else {
    prefix <- rc_git(project,"rev-parse","--show-prefix")
    lines <- rc_git(project,"cat-file","blob",paste0(rc_revision(project,ref),":",prefix,choices$file))
  }
  if (!length(lines)) stop("The catalog is empty or unreadable.")
  tab <- utils::read.delim(text=paste(lines,collapse="\n"),colClasses="character",
                          check.names=FALSE,na.strings=character(),quote='"')
  required <- c("package","version","hash","runtime","source")
  if (!all(required %in% names(tab)) || anyDuplicated(names(tab)) ||
      anyNA(tab[,required]) || any(!nzchar(tab$package)) ||
      any(!grepl("^[0-9]+([.-][0-9]+)*$",tab$version)) || length(unique(tab$runtime))>1L)
    stop("Malformed project catalog.",call.=FALSE)
  runtime <- if (nrow(tab)) tab$runtime[1L] else config$runtime
  rc_read_snapshot(list(schema=1L, runtime=runtime,records=tab[,required,drop=FALSE]))
}

rc_restore_set <- function(mode, project, config, clean, upgrade, verbose) {
  paths <- rc_project_paths(project,config)
  current <- rc_current_records(project,config)
  if (mode=="minimal") {
    tab <- rc_scan(project,config,full=TRUE,write=FALSE)
    names <- tab$package
    if (!length(names)) stop("No direct packages detected. Review required_packages.txt before minimal restore.",call.=FALSE)
    selected <- rc_install_set(names, project, TRUE, "auto", config, FALSE, "auto", verbose, clean)
    attr(selected,"rcommons.receipt") <- attr(selected,"rcommons.summary") <- NULL
    return(invisible(selected))
  }
  if (!nrow(current)) return(invisible(current))
  fixed <- NULL
  if (upgrade) {
    repo <- grepl("^(cran|bioc|standard)::",current$source)
    if (any(repo)) {
      refs <- sub("@.*$","",current$source[repo])
      fetched <- rc_fetch_packages(refs,project,config,TRUE,TRUE,verbose=verbose)
      fixed <- fetched$records
    }
  }
  view <- rc_index_view(config)
  result <- rc_index_select(view, current$package, FALSE, fixed = fixed)
  selected <- result$records
  rc_commit(selected,project,config,reason=if(upgrade) "refresh-repositories" else "refresh-cache",
            expected=paths$generation, requirements=result$deps)
  invisible(selected)
}
