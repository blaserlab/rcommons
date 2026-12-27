\name{update_rcommons}
\alias{update_rcommons}
\title{Update rcommons in the Tools Library}
\description{Install rcommons from GitHub or a local checkout into the
library that supplied the running package. Restart R after the update.}
\usage{
update_rcommons(source = "blaserlab/rcommons", verbose = TRUE,
                            build_vignettes = TRUE)
}
\arguments{
\item{source}{The default fetches the default branch of
\code{blaserlab/rcommons} with Git. Alternatively supply a local
rcommons source directory. Local installation includes uncommitted edits.}
\item{verbose}{Print the destination and restart reminder.}
\item{build_vignettes}{Build and verify the HTML vignettes by default.
Use \code{FALSE} to pass \code{--no-build-vignettes} to \code{R CMD build}
when rendering tools are unavailable. This can remove previously installed guides.}
}
\details{
The personal user, group owner or site administrator needs write access
to the tools library. Permission to publish packages in a cache is separate.
Check the destination with \code{getNamespaceInfo(asNamespace("rcommons"), "path")}.
The function checks the running installation against configured tools
and refuses project libraries, linked packages and configured cache locations.

The updater runs \code{R CMD build} in a temporary directory, checks
the archive for the vignette index and HTML outputs, and installs that
archive with \code{R CMD INSTALL}. It checks the installed version and,
by default, verifies all topics using \code{utils::vignette} in the
destination library. A build failure stops before installation.

Install the tools dependencies first. For rendering, install \pkg{knitr}
and \pkg{rmarkdown} with their dependencies in a sibling library named by
appending \code{-build} to the tools library path, or in the tools library.
Make Pandoc available on PATH or via \env{RSTUDIO_PANDOC}. The build
uses the optional sibling, tools and base R libraries. The sibling is
excluded from final installation and normal project startup. The updater
does not download missing build dependencies. A local checkout requires
no GitHub access.
Profiles, project libraries and cache selections are left alone.
In a shared installation update each R runtime separately and ask users
to restart before continuing. The running namespace is not reloaded.
}
\value{The destination library path, invisibly.}
\examples{
\dontrun{
update_rcommons()
update_rcommons("~/workspace/rcommons")
update_rcommons(build_vignettes = FALSE)
# After a normal update and restart
vignette(package = "rcommons")
}
}
\seealso{\code{\link{startup_status}}, \code{\link{install}}}
