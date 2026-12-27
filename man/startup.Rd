\name{startup_status}
\alias{startup_status}
\title{Check Which Project and Package Libraries R Is Using}
\description{
Inspect the current session and check whether the managed profile ran.
Run this after opening a project or when R cannot find a package.
}
\usage{
startup_status(verbose = TRUE)
}
\arguments{
\item{verbose}{Print startup diagnostics. Use FALSE to return them quietly.}
}
\details{
Open a project in a fresh R session. The profile looks for a project in
the working directory or its parents. It selects your package library for
that project and runtime, followed by the configured tools library and R's
system library. If needed, startup creates a project library from the
compatible cache without downloading packages. A group with enforced
project protection can redirect an interactive session to its base project.

Check \code{library_paths} for the search order and \code{site_library}
for the configured tools. The \code{template} and \code{template_root}
fields identify the active default and shared root. This diagnostic also
checks pak in a separate R process. Ordinary startup skips that probe.

Compare \code{bioc_version} (configured release or \code{NULL}) with
\code{r_bioc_version} (the current \env{R_BIOC_VERSION}, or \code{NA}
when unset). A successful \code{pak_worker} probe also reports
\code{r_bioc_version} from the isolated worker. These fields do not query
repositories. Run \code{pak::repo_get()} to inspect the repository URLs.

Use \code{R --vanilla} for recovery if a strict startup profile exits
after an error. This bypasses profiles. Check the installation and the
profile selected by \env{R_PROFILE} and \env{R_PROFILE_USER}. A project
\file{.Rprofile} can prevent the home profile from running.
}
\value{A list of startup diagnostics, including a \code{pak_worker} result
with \code{ok} and either version and path or an error message.}
\seealso{\code{\link{setup_personal}}, \code{\link{setup_site}},
\code{\link{setup_group}}, \code{\link{group_status}}}
