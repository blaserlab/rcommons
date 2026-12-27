# A provider is trusted R code, run explicitly by the caller, never by startup.
rc_template <- function(project, template, kind, args, verbose) {
  if (is.null(template)) {
    if (length(args) || kind != "project")
      stop("Supply a template source or function for package creation or template arguments.")
    return(invisible(NULL))
  }
  native <- is.character(template)
  if (!native && !is.function(template)) stop("Use a template source or a trusted provider function.")
  if (!is.list(args) || (length(args) && (is.null(names(args)) ||
      anyNA(names(args)) || any(!nzchar(names(args))) || anyDuplicated(names(args)) ||
      any(names(args) %in% c("path","kind")))))
    stop("template_args must be uniquely named, excluding path and kind.")
  target <- rc_normalize(rc_scalar_text(project,"project"))
  available <- function() !file.exists(target) && !isTRUE(nzchar(Sys.readlink(target),keepNA=TRUE))
  if (!available()) stop("Templates require a new destination. Existing files were left alone.")
  parent <- dirname(target)
  if (!dir.exists(parent)) dir.create(parent,recursive=TRUE)
  stage <- tempfile(".rcommons-template-",tmpdir=parent)
  if (!dir.create(stage,mode="0700")) stop("Cannot create template staging directory.")
  on.exit(unlink(stage,recursive=TRUE),add=TRUE)
  path <- file.path(stage,basename(target))
  if (!dir.create(path)) stop("Cannot create template workspace.")
  if (verbose) message("Preparing ",kind," template for ",target)
  render <- function() {
    cwd <- getwd()
    on.exit(setwd(cwd),add=TRUE)
    do.call(template,c(list(path=path,kind=kind),args),quote=TRUE)
  }
  if (native) {
    origin <- rc_template_resolve(template,verbose)
    if (length(setdiff(names(args),setdiff(names(formals(rc_tpl_render)),c("path","kind","root")))))
      stop("Unknown native template argument.")
    do.call(rc_tpl_render,c(list(path=path,kind=kind,root=origin$path),args),quote=TRUE)
  } else render()
  if (!dir.exists(path) || isTRUE(nzchar(Sys.readlink(path),keepNA=TRUE)))
    stop("The template must leave a real project directory.")
  entries <- rc_manage("rc_template_entries", path = path)
  reserved <- intersect(entries$relative,c(".git",".rcommons",".Rprofile",".Renviron","library_catalogs"))
  if (length(reserved)) stop("Template wrote reserved paths: ",paste(reserved,collapse=", "))
  if (length(rc_rstudio_projects(path))>1L) stop("Provide at most one RStudio project file.")
  if (kind=="package") {
    desc <- rc_read_description(path)
    if (!identical(unname(desc[["Package"]]),basename(target)) ||
        !("NAMESPACE" %in% entries$relative[entries$type=="file"]))
      stop("Package template needs a matching Package name and NAMESPACE.")
  }
  if (native) {
    writeLines(c("Format: rcommons-1","Profile: user-or-site",
      paste("Template:",origin$template),paste("Template-Commit:",origin$commit),
      paste("Template-Kind:",kind)),file.path(path,".rcommons"))
  }
  if (!available() || !file.rename(path,target)) stop("Cannot place template at ",target)
  if (verbose) message("Created ",sum(entries$type=="file")," template files in ",target)
  invisible(target)
}

rc_template_entries <- function(path) {
  rc_management()
  .rc_storage_tree(path)
}
