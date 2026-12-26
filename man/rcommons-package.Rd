\name{rcommons-package}
\alias{rcommons}
\alias{rcommons-package}
\docType{package}
\title{Shared Package Libraries and Project Environments}
\description{
Manage immutable caches of installed R packages and separate libraries for each
user, project, and runtime. Prefer compatible cached builds, install explicit
sources with pak, record exact content identities, and activate projects through
a user or site startup profile.
}
\details{
Initialize projects with \code{\link{init}}. Its default selects the latest
compatible cached builds; \code{packages = character()} starts empty.
\code{\link{install}} refreshes required dependencies
recursively by default. Existing projects retain their selected packages until
an explicit operation changes them.

Project mutations prepare and publish complete immutable library generations in
an isolated R process. Under the default strict policy, a calling session that
has a conflicting package already loaded retains its previous library and is
told to restart after a successful commit. Each generation has a readable
catalog and an exact manifest. A manifest is not a backup of installed artifacts
or of operating-system dependencies.

Use \code{\link{setup_personal}}, \code{\link{setup_site}} or
\code{\link{setup_group}} once, then restart R. Update the installed tools
with \code{\link{update_rcommons}}. The package never creates a project
\file{.Rprofile}. It does not provide Quarto or Python environment management.

See \code{vignette("getting-started", package = "rcommons")} for an evaluated
offline example. The installed package also contains
\file{ADMINISTRATION.md} and \file{ci/README.md}.
}
\seealso{
\link{rcommons_config}, \code{\link{startup_status}},
\code{\link{cache_import}}, \code{\link{snapshot}}, \code{\link{doctor}}
}
\keyword{package}

