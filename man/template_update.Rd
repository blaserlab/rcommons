\name{template_update}
\alias{template_update}
\title{Refresh a cached Git template}
\description{Fetch a revision, check its layout and publish a snapshot for future projects.}
\usage{
template_update(template = getOption("rcommons.template"),
  group = rc_template_group(template),
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
\item{template}{GitHub owner/repository or local Git directory, optionally followed by @ and a branch, tag or full commit ID.}
\item{group}{Protected group root. Defaults to the active group for its configured source. Use NULL for the personal cache.}
\item{verbose}{Print the resolved revision.}
}
\details{Only an administrator with write access can publish group templates.
Group readers use the approved snapshot without fetching. Personal remote or
revision-specific sources are cached on first use. A plain local directory
outside the group policy is read directly by \code{init()}. See
\code{vignette("templates", package = "rcommons")}.}
\value{Invisibly a list with template, commit and path.}
\seealso{\code{\link{init}}, \code{\link{setup_group}}}
