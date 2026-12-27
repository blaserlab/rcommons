# A group profile loaded after a site profile takes precedence.
rc_template_site <- function(spec) {
  if (!is.null(spec) && is.null(getOption("rcommons.group")) &&
      identical(spec, getOption("rcommons.site_template")))
    getOption("rcommons.site_template_root")
}

# Resolve home-relative and relative Git sources on the administrator's machine.
rc_shared_template <- function(template) {
  if (is.null(template)) return(NULL)
  s <- rc_template_spec(template)
  if (s$remote) return(s$spec)
  paste0(s$url, if (s$pinned) paste0("@", s$ref) else "")
}

rc_site_template_root <- function(site) {
  if (.Platform$OS.type != "unix") stop("Shared site templates require Unix.")
  root <- rc_normalize(rc_scalar_text(site, "site"), mustWork = TRUE)
  if (!dir.exists(root) || dirname(root) == root ||
      bitwAnd(as.integer(file.info(root)$mode), 18L) != 0L)
    stop("Use a protected site directory without group or other write access: ", root)
  root
}

rc_site_template_options <- function(template, root) {
  # Older site profiles pass NULL for both arguments when no source was set.
  if (is.null(root)) root <- dirname(getOption("rcommons.config")$cache[[1L]])
  selected <- rc_template_default(root, "site")
  if (!is.null(selected)) template <- selected
  options(rcommons.site_root = root)
  if (is.null(template)) root <- NULL
  previous <- getOption("rcommons.site_template")
  if (!is.null(template) || (!is.null(previous) &&
      identical(previous, getOption("rcommons.template"))))
    options(rcommons.template = template)
  options(rcommons.site_template = template, rcommons.site_template_root = root)
}

rc_template_group <- function(spec) {
  if (!is.null(spec) && identical(spec, getOption("rcommons.group_template")))
    getOption("rcommons.group", getOption("rcommons.group_template_root"))
}

rc_template_root <- function(spec) {
  group <- rc_template_group(spec)
  if (length(group)) group else rc_template_site(spec)
}

# Keep the choice of source separate from each source's CURRENT revision.
rc_template_default <- function(root, scope) {
  store <- file.path(root, "templates")
  path <- file.path(store, paste0("DEFAULT-", scope))
  if (!file.exists(path)) return(NULL)
  rc_site_template_root(root)
  paths <- c(store, path)
  if (any(nzchar(Sys.readlink(paths))) || !utils::file_test("-f", path) ||
      any(bitwAnd(as.integer(file.info(paths)$mode), 18L) != 0L))
    stop("Unprotected shared template default: ", path)
  spec <- readLines(path, n = 2L, warn = FALSE)
  if (length(spec) != 1L || !nzchar(spec)) stop("Invalid template default: ", path)
  source <- rc_template_spec(spec)
  if (!source$remote && !startsWith(source$source, "/"))
    stop("Expected an absolute template source in ", path)
  spec
}

rc_publish_template_default <- function(root, scope, spec) {
  store <- file.path(root, "templates")
  tmp <- tempfile(".default-", tmpdir = store)
  on.exit(unlink(tmp))
  writeLines(spec, tmp)
  if (!Sys.chmod(tmp, "0640", use_umask = FALSE) ||
      !file.rename(tmp, file.path(store, paste0("DEFAULT-", scope))))
    stop("Cannot publish the template default in ", store)
}

rc_select_template_default <- function(root, scope, spec) {
  # A standalone administrator can use the snapshot without joining a group.
  group <- getOption("rcommons.group")
  if (scope == "group" && (is.null(group) || identical(group, root))) {
    options(rcommons.template = spec, rcommons.group_template = spec,
            rcommons.group_template_root = root)
  } else if (scope == "site" && is.null(group) &&
             identical(getOption("rcommons.site_root", root), root)) {
    options(rcommons.template = spec, rcommons.site_template = spec,
            rcommons.site_template_root = root, rcommons.site_root = root,
            rcommons.group_template = NULL, rcommons.group_template_root = NULL)
  }
}

rc_template_spec <- function(x) {
  x <- unname(rc_scalar_text(x,"template"))
  if (grepl("[[:cntrl:]]",x)) stop("Invalid template specification.")
  parts <- strsplit(x,"@",fixed=TRUE)[[1L]]
  if (length(parts)>2L || endsWith(x,"@") || !nzchar(parts[1L])) stop("Invalid template revision.")
  source <- parts[1L]
  ref <- if (length(parts)==2L) parts[2L] else "HEAD"
  if (!grepl("^[A-Za-z0-9][A-Za-z0-9_./-]*$",ref) || grepl("..",ref,fixed=TRUE))
    stop("Use a branch, tag or full commit ID.")
  remote <- grepl("^[a-zA-Z0-9][a-zA-Z0-9-]*/[a-zA-Z0-9][a-zA-Z0-9._-]*$",source)
  if (remote) {
    url <- paste0("https://github.com/",sub("[.]git$","",source),".git")
  } else {
    if (!grepl("^(/|~/|[.]/|[.][.]/|[A-Za-z]:/)",source) && !dir.exists(source))
      stop("Use owner/repo or a local directory. Prefix relative paths with ./")
    url <- rc_normalize(source)
  }
  list(spec=x, source=source, url=url, ref=ref, remote=remote, pinned=length(parts)==2L)
}

rc_template_location <- function(s,root) {
  base <- if (length(root)) file.path(root,"templates") else
    getOption("rcommons.template_cache",rc_user_path("templates"))
  # Separate each source/ref pair from both the package cache and other pins.
  key <- paste0(rc_safe_component(basename(s$source),"template",48L),"-",
                rc_md5_text(paste(if (s$remote) s$source else s$url,s$ref,sep="@")))
  file.path(base,key)
}

rc_template_commit <- function(dir) {
  file <- file.path(dir,"CURRENT")
  if (!file.exists(file)) return(NULL)
  id <- readLines(file,warn=FALSE)
  if (length(id)!=1L || !grepl("^([a-f0-9]{40}|[a-f0-9]{64})$",id) ||
      !dir.exists(file.path(dir,id))) stop("Invalid template snapshot. Run template_update().")
  id
}

# Read blobs from a bare repository, with no checkout, hooks or submodules.
rc_template_fetch <- function(s, dest) {
  gitdir <- tempfile("template-git-")
  on.exit(unlink(gitdir,recursive=TRUE),add=TRUE)
  rc_command("git",c("init","--quiet","--bare",gitdir))
  git <- function(...) rc_git(gitdir,"-c","core.hooksPath=/dev/null",...)
  git("fetch","--quiet","--no-tags","--no-recurse-submodules","--depth=1",s$url,s$ref)
  id <- git("rev-parse","--verify","FETCH_HEAD^{commit}")
  if (length(id)!=1L || !grepl("^([a-f0-9]{40}|[a-f0-9]{64})$",id)) stop("Invalid Git commit.")
  if (grepl("^([a-fA-F0-9]{40}|[a-fA-F0-9]{64})$",s$ref) && tolower(s$ref)!=id)
    stop("Git returned a different commit.")
  lines <- git("ls-tree","-r",id,"--","common","project","package")
  for (line in lines) {
    pair <- strsplit(line,"\t",fixed=TRUE)[[1L]]
    if (length(pair)!=2L || !grepl("^100(644|755) blob [a-f0-9]+$",pair[1L]) ||
        !grepl("^(common|project|package)/[a-zA-Z0-9._ /-]+$",pair[2L]) ||
        grepl("(^|/)[.]{1,2}(/|$)",pair[2L]))
      stop("Unsafe or unsupported template entry: ",line)
    if (!endsWith(pair[2L],".tmpl")) next
    name <- file.path(dest,pair[2L])
    if (!dir.exists(dirname(name))) dir.create(dirname(name),recursive=TRUE)
    oid <- sub("^.* ","",pair[1L])
    status <- system2("git",shQuote(c("-C",gitdir,"cat-file","blob",oid)),stdout=name)
    if (status!=0L) stop("Cannot extract template: ",pair[2L])
  }
  rc_template_validate(dest)
  id
}

rc_template_validate <- function(root) {
  kinds <- intersect(c("project","package"),list.files(root))
  if (!length(kinds)) stop("Expected a project/ or package/ template.")
  for (kind in kinds) {
    files <- rc_tpl_files(root,kind)
    if (!length(files)) stop("No template files for ",kind)
    if (kind=="package" && !all(c("DESCRIPTION","NAMESPACE") %in% names(files)))
      stop("Package templates need DESCRIPTION.tmpl and NAMESPACE.tmpl.")
  }
  invisible(TRUE)
}

template_update <- function(template = getOption("rcommons.template"),
                            group = rc_template_group(template),
                            verbose = TRUE, site = NULL, default = FALSE) {
  default <- rc_scalar_flag(default, "default")
  rc_scalar_flag(verbose,"verbose")
  s <- rc_template_spec(template)
  # Explicit destinations override session defaults, including group = NULL
  # for a personal update. Preserve the original positional arguments.
  if (missing(group)) {
    if (!missing(site)) {
      group <- NULL
    } else if (default) {
      group <- getOption("rcommons.group")
      if (is.null(group)) site <- getOption("rcommons.site_root")
    } else {
      site <- rc_template_site(template)
    }
  }
  if (!is.null(group) && !is.null(site)) stop("Specify only one of group and site.")
  root <- if (!is.null(site)) rc_site_template_root(site) else if (length(group)) rc_group_dir(group)
  shared <- length(root) > 0L
  if (default) {
    if (!shared) stop("A shared default requires a group or site root.")
    s <- rc_template_spec(rc_shared_template(template))
  }
  dest <- rc_template_location(s,root)
  base <- dirname(dest)
  for (d in c(base,dest)) {
    if (!dir.exists(d)) dir.create(d,recursive=TRUE,mode=if(shared) "2750" else "0700")
    if (!dir.exists(d) || isTRUE(nzchar(Sys.readlink(d),keepNA=TRUE)) ||
        file.access(d,3L)!=0L || (shared && bitwAnd(as.integer(file.info(d)$mode),18L)!=0L))
      stop("Template cache must be writable by its owner and protected: ",d)
    if (shared && !Sys.chmod(d,"2750",use_umask=FALSE)) stop("Cannot set shared access on ",d)
  }
  scope <- if (length(group)) "group" else "site"
  result <- rc_manage("rc_template_update", dest = dest, root = root, scope = scope,
                      s = s, shared = shared, default = default, verbose = verbose)
  if (default) rc_select_template_default(root, scope, s$spec)
  invisible(result)
}

rc_template_update <- function(dest, root, scope, s, shared, default, verbose) {
  rc_with_lock(file.path(dest,".update.lock"), {
    stage <- tempfile(".stage-",tmpdir=dest)
    if (!dir.create(stage)) stop("Cannot stage templates.")
    on.exit(unlink(stage,recursive=TRUE),add=TRUE)
    id <- rc_template_fetch(s,stage)
    target <- file.path(dest,id)
    if (shared) {
      dirs <- list.dirs(stage,full.names=TRUE)
      files <- list.files(stage,recursive=TRUE,all.files=TRUE,full.names=TRUE)
      if (!all(Sys.chmod(dirs,"2750",use_umask=FALSE)) ||
          !all(Sys.chmod(files,"0640",use_umask=FALSE))) stop("Cannot set template permissions.")
    }
    if (!dir.exists(target) && !file.rename(stage,target)) stop("Cannot publish template.")
    rc_template_validate(target)
    tmp <- tempfile(".current-",tmpdir=dest)
    on.exit(unlink(tmp),add=TRUE)
    writeLines(id,tmp)
    if (!Sys.chmod(tmp,if(shared) "0640" else "0600",use_umask=FALSE) ||
        !file.rename(tmp,file.path(dest,"CURRENT"))) stop("Cannot activate template.")
    if (default)
      rc_publish_template_default(root, scope, s$spec)
    if (verbose) message("Template ",s$spec," at ",id)
    invisible(list(template=s$spec,commit=id,path=target))
  },timeout=120000)
}

rc_template_resolve <- function(spec,verbose) {
  s <- rc_template_spec(spec)
  root <- rc_template_root(spec)
  if (!length(root) && !s$remote && !s$pinned) {
    path <- rc_normalize(s$url,mustWork=TRUE)
    id <- "unversioned"
    if (file.exists(file.path(path,".git")) && nzchar(Sys.which("git"))) {
      id <- tryCatch(rc_git(path,"rev-parse","--verify","HEAD"),error=function(e) "unversioned")
      if (length(rc_git(path,"-c","core.fsmonitor=false","status","--porcelain","--",
                        "common","project","package"))) id <- paste0(id,"-modified")
    }
    return(list(template=path,commit=id,path=path))
  }
  dir <- rc_template_location(s,root)
  id <- rc_template_commit(dir)
  if (is.null(id)) {
    if (length(rc_template_group(spec))) stop("Group template is unavailable. Ask the owner to run template_update().")
    if (length(root)) stop("Site template is unavailable. Ask the administrator to run template_update().")
    return(template_update(spec,group=NULL,verbose=verbose))
  }
  list(template=s$spec,commit=id,path=file.path(dir,id))
}
