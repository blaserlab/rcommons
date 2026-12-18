rc_tpl_scalar <- function(x, label) {
  if (!is.character(x) || length(x)!=1L || is.na(x) ||
      !nzchar(trimws(x)) || grepl("[\r\n]",x)) stop("Expected one line for ",label)
  unname(x)
}

rc_tpl_named_values <- function(x, label) {
  if (!is.list(x) || (length(x) && (is.null(names(x)) || anyNA(names(x)) ||
      any(!nzchar(names(x))) || anyDuplicated(tolower(names(x))))))
    stop(label," must be a uniquely named list.")
}

rc_tpl_git_value <- function(key) {
  if (!nzchar(Sys.which("git"))) return("")
  out <- suppressWarnings(system2("git", c("config","--global","--get",key),
                                  stdout=TRUE, stderr=FALSE))
  if (length(out)) out[[1L]] else ""
}

rc_tpl_identity_for <- function(author, holder) {
  if (is.null(author)) {
    name <- rc_tpl_git_value("user.name")
    email <- rc_tpl_git_value("user.email")
    if (!nzchar(name) || !nzchar(email)) {
      warning("Missing Git identity. Replace the author and license placeholders before sharing.",
              call.=FALSE)
      if (!nzchar(name)) name <- "Your Name"
      if (!nzchar(email)) email <- "your.email@example.org"
    }
    author <- utils::person(given=name, email=email, role=c("aut","cre"))
  }
  if (!inherits(author,"person")) stop("author must be a person() object.")
  ids <- which(vapply(seq_along(author), function(i) "cre" %in% author[i]$role, logical(1)))
  if (length(ids)!=1L) stop("Specify exactly one maintainer with role 'cre'.")
  who <- author[ids]
  email <- rc_tpl_scalar(who$email,"maintainer email")
  if (!grepl("^[^[:space:]@]+@[^[:space:]@]+$",email)) stop("Invalid maintainer email.")
  name <- rc_tpl_scalar(paste(c(who$given,who$family),collapse=" "), "author")
  if (is.null(holder)) holder <- name
  list(name=name, holder=rc_tpl_scalar(holder,"holder"), author=author)
}

# Only explicit .tmpl files are rendered. A file named _dir.tmpl keeps
# an otherwise empty directory in the distributed source tree.
rc_tpl_sources <- function(root, rel="") {
  if (isTRUE(nzchar(Sys.readlink(root),keepNA=TRUE)) || !dir.exists(root) || file.access(root,5L)!=0L) stop("Cannot read ", root)
  entries <- list.files(root,all.files=TRUE,no..=TRUE)
  files <- character()
  for (entry in entries) {
    path <- file.path(root,entry)
    if (isTRUE(nzchar(Sys.readlink(path),keepNA=TRUE))) stop("Linked template: ",path)
    key <- paste0(rel,entry)
    if (dir.exists(path)) {
      files <- c(files,rc_tpl_sources(path,paste0(key,"/")))
    } else if (endsWith(key,".tmpl")) {
      if (!utils::file_test("-f",path)) stop("Expected a regular file: ",path)
      dest <- sub("[.]tmpl$","",key)
      dest <- sub("^dot-",".",dest)
      if (grepl("(^|/)([.]{1,2}|[.]git|[.]rcommons|[.]Rprofile|[.]Renviron|library_catalogs)(/|$)",dest) ||
          grepl("[\\\\:]",dest) || !nzchar(basename(dest)) ||
          grepl("(^|/)([.]RData|[.]Rhistory|[.]Rproj[.]user|[.]gitmodules|[.]gitattributes)(/|$)",dest,ignore.case=TRUE)) stop("Reserved template path: ",dest)
      files <- c(files,stats::setNames(path,dest))
    }
  }
  if (anyDuplicated(names(files))) stop("Duplicate template output.")
  files
}

rc_tpl_substitute_text <- function(lines, values) {
  matches <- gregexpr("[{][{][A-Za-z][A-Za-z0-9_]*[}][}]",lines)
  replacements <- lapply(regmatches(lines,matches),function(tokens) {
    keys <- substring(tokens,3L,nchar(tokens)-2L)
    missing <- setdiff(keys,names(values))
    if (length(missing)) stop("Missing template variable: ",missing[1L])
    unname(values[keys])
  })
  regmatches(lines,matches) <- replacements
  lines
}

rc_tpl_files <- function(root,kind) {
  common <- file.path(root,"common")
  base <- if (dir.exists(common)) rc_tpl_sources(common) else character()
  overrides <- rc_tpl_sources(file.path(root,kind))
  base[names(overrides)] <- overrides
  base
}

rc_tpl_render <- function(path, kind, root,
                     title = NULL, author = getOption("rcommons.author",getOption("rcommons.templates.author")),
                     holder = NULL, fields = list(), roxygen = TRUE,
                     mit = TRUE, news = FALSE, vars = list()) {
  path <- rc_tpl_scalar(path,"path")
  if (!dir.exists(path) || length(list.files(path,all.files=TRUE,no..=TRUE)))
    stop("Use init() with a new destination.")
  for (flag in list(roxygen,mit,news))
    if (!is.logical(flag) || length(flag)!=1L || is.na(flag)) stop("Use TRUE or FALSE for template flags.")
  rc_tpl_named_values(fields,"fields")
  rc_tpl_named_values(vars,"vars")
  name <- rc_tpl_scalar(basename(path),"name")
  if (kind=="project" && (length(fields) || news)) stop("fields and news require kind = 'package'.")
  if ("Title" %in% names(fields)) {
    if (!is.null(title)) stop("Set title once.")
    title <- fields$Title
    fields$Title <- NULL
  }
  if ("Authors@R" %in% names(fields)) {
    author <- fields[["Authors@R"]]
    fields[["Authors@R"]] <- NULL
  }
  if (is.null(title)) title <- if (kind=="package") paste("Data and Tools for",name) else name
  title <- rc_tpl_scalar(title,"title")
  id <- rc_tpl_identity_for(author,holder)
  people <- lapply(unclass(id$author),function(x)
    as.call(c(list(quote(person)), Filter(Negate(is.null),x))))
  expr <- if (length(people)==1L) people[[1L]] else as.call(c(list(quote(c)),people))
  values <- c(name=name,title=title,author=id$name,holder=id$holder,
              authors=paste(deparse(expr,width.cutoff=500L),collapse=" "),
              year=format(Sys.Date(),"%Y"),version=if ("Version" %in% names(fields))
                rc_tpl_scalar(fields$Version,"Version") else "0.0.0.9000")
  if (length(vars)) {
    if (any(!grepl("^[A-Za-z][A-Za-z0-9_]*$",names(vars))) ||
        length(intersect(names(vars),names(values)))) stop("Invalid or reserved template variable.")
    values <- c(values,vapply(vars,rc_tpl_scalar,character(1),label="variable"))
  }
  selected <- rc_tpl_files(root,kind)
  if (!length(selected)) stop("No template files for ",kind)
  if (kind=="package" && !grepl("^[A-Za-z]([A-Za-z0-9.]*[A-Za-z0-9])?$",name))
    stop("Use a valid R package name.")
  for (dest in names(selected)) {
    if ((!mit && dest %in% c("LICENSE","LICENSE.md")) || (!news && dest=="NEWS.md")) next
    file <- file.path(path,dest)
    if (!dir.exists(dirname(file)) && !dir.create(dirname(file),recursive=TRUE))
      stop("Cannot create directory for ",dest)
    if (basename(dest)=="_dir") next
    if (file.exists(file)) stop("Duplicate output: ",dest)
    lines <- readLines(selected[[dest]],warn=FALSE,encoding="UTF-8")
    writeLines(enc2utf8(rc_tpl_substitute_text(lines,values)),file,useBytes=TRUE)
  }
  if (kind=="package") {
    description <- file.path(path,"DESCRIPTION")
    namespace <- file.path(path,"NAMESPACE")
    if (!file.exists(description) || !file.exists(namespace))
      stop("Package templates need DESCRIPTION.tmpl and NAMESPACE.tmpl.")
    d <- read.dcf(description)
    if (nrow(d)!=1L) stop("Invalid DESCRIPTION.")
    d <- as.list(d[1L,,drop=TRUE])
    if (any(!grepl("^[A-Za-z][A-Za-z0-9@./-]*$",names(fields))) ||
        any(tolower(names(fields)) %in% c("package","authors@r","title")))
      stop("Invalid or reserved DESCRIPTION field.")
    if (!mit && identical(d$License,"MIT + file LICENSE")) d$License <- "Proprietary"
    if (!roxygen) {
      d$Roxygen <- NULL
      lines <- readLines(namespace,warn=FALSE)
      writeLines(lines[!startsWith(lines,"# Generated by roxygen2")],namespace)
    }
    for (key in names(fields)) d[[key]] <- rc_tpl_scalar(fields[[key]],key)
    if (identical(d$License,"MIT + file LICENSE") && !file.exists(file.path(path,"LICENSE")))
      stop("Missing package LICENSE template.")
    if (!is.null(fields$License) && mit && fields$License!="MIT + file LICENSE" &&
        file.exists(file.path(path,"LICENSE.md"))) stop("Use mit = FALSE to change License.")
    write.dcf(as.data.frame(d,check.names=FALSE,stringsAsFactors=FALSE),description,width=100L)
    rproj <- file.path(path,paste0(name,".Rproj"))
    if (!length(rc_rstudio_projects(path))) writeLines(c("Version: 1.0","","RestoreWorkspace: No",
      "SaveWorkspace: No","UseSpacesForTab: Yes","NumSpacesForTab: 2","Encoding: UTF-8",
      "","BuildType: Package","PackageUseDevtools: Yes",
      if (roxygen) "PackageRoxygenize: rd,collate,namespace"),rproj)
  }
  invisible(path)
}
