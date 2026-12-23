\name{template_update}
\alias{template_update}
\title{Refresh a cached Git template}
\description{Fetch a revision, check its layout and publish a snapshot for future projects.}
\usage{
template_update(template = getOption("rcommons.template"),
  group = rc_template_group(template),
  verbose = TRUE, site = NULL)
}
\arguments{
\item{template}{GitHub owner/repository or local Git directory, optionally followed by @ and a branch, tag or full commit ID.}
\item{group}{Protected group root. Defaults to the active group for its configured source. Use NULL for the personal cache.}
\item{site}{Protected Unix site root containing \file{templates/}. Supply
the same directory used as \code{template_root} by \code{setup_site()}.
Choose at most one of \code{site} and \code{group}.}
\item{verbose}{Print the resolved revision.}
}
\details{With both destinations omitted, the configured group or site
default uses its shared store. A group profile loaded after a site profile
takes precedence. Other sources use the personal cache. Pass
\code{group = NULL} explicitly for a personal update. A plain local
directory outside shared policy is read directly by \code{init()}.

Only the owner with write access can publish shared templates. Package
publisher status grants no template permissions. Readers use the approved
snapshot offline. If it is missing, creation fails without fetching.
A successful update changes the active revision for future creations.
An invalid revision leaves the previous snapshot active. See
\code{vignette("templates", package = "rcommons")}.}
\value{Invisibly a list with template, commit and path.}
\seealso{\code{\link{init}}, \code{\link{setup_group}}, \code{\link{setup_site}}}
