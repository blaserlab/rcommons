\name{setup_personal}
\alias{setup_personal}
\alias{setup_site}
\title{Configure personal startup or prepare a site startup file}
\description{Write the managed startup block using the library containing
the loaded rcommons package. Use a dedicated library for management tools
because its packages remain visible in active projects.}
\usage{
setup_personal(overwrite = FALSE, repos = NULL, cache = NULL,
               library_root = NULL, verbose = interactive())

setup_site(cache, path = "Rprofile.site.proposed", repos = NULL,
           overwrite = FALSE, verbose = interactive())
}
\arguments{
\item{overwrite}{Allow a managed block to be added to or updated in an
existing file. Changed files are backed up. Preserve any custom settings
by specifying them again.}
\item{repos}{Optional named character vector of repository URLs.}
\item{cache}{Personal package cache or, for site setup, an existing shared
cache directory that readers can access.}
\item{library_root}{Optional location for private project libraries.}
\item{verbose}{Print a message about the generated file.}
\item{path}{Destination for the site profile. By default a proposal in
the working directory.}
}
\details{
Personal setup writes \file{~/.Rprofile}. It refuses a linked profile,
a different \env{R_PROFILE_USER} target or an existing group membership.
Restart R normally after setup. The default site proposal must be reviewed
and deployed by an administrator. It disables cache writes and resolves
user identity and private library paths at startup. Neither function
installs packages. See \code{vignette("setup-personal", package = "rcommons")}
and \code{vignette("setup-site", package = "rcommons")}.
}
\value{The file path invisibly, with a backup attribute after replacement.}
\seealso{\code{\link{setup_group}}, \code{\link{startup_status}},
\code{\link{write_profile}}, \code{\link{commons_config}}}
