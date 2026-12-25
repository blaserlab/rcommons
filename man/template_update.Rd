\name{template_update}
\alias{template_update}
\title{Refresh a cached Git template}
\description{Fetch a revision, check its layout and publish a snapshot for future projects.}
\usage{
template_update(template = getOption("rcommons.template"),
  group = rc_template_group(template),
  verbose = TRUE, site = NULL, default = FALSE)
}
\arguments{
\item{template}{GitHub owner/repository or local Git directory, optionally followed by @ and a branch, tag or full commit ID.}
\item{group}{Protected group root. Defaults to the active group for its configured source. Use NULL for the personal cache.}
\item{site}{Protected Unix site root containing \file{templates/}. Supply
the same directory used as \code{template_root} by \code{setup_site()}.
Choose at most one of \code{site} and \code{group}.}
\item{default}{If TRUE, select the published source for new projects and
packages at this site or group. FALSE leaves the choice unchanged.}
\item{verbose}{Print the resolved revision.}
}
\details{With \code{default = TRUE}, specify the group or site root, or
omit both to select the active group or, otherwise, the active site.
Personal updates cannot set a shared default. For example, an owner can run
\code{template_update("blaserlab/lab-templates", group = root, default = TRUE)}.
Local sources are stored as absolute paths. The selection takes effect in
the active installation immediately and for other users at their next startup.

The owner can remove \file{templates/DEFAULT-group} or
\file{templates/DEFAULT-site} to restore the corresponding setup profile's
fallback on restart. Each file holds one source, optionally with a revision.
A group profile loaded after a site profile takes precedence.

With \code{default = FALSE} and both destinations omitted, the configured
source uses its shared store. Other sources use the personal cache.
Pass \code{group = NULL} explicitly for a personal update. A plain local
directory outside shared policy is read directly by \code{init()}.

Only the owner with write access can publish shared templates. Package
publisher status grants no template permissions. Readers use the approved
snapshot offline. If it is missing, creation fails without fetching.
A successful update changes the active revision for future creations.
An invalid revision leaves the previous snapshot active. See
\code{vignette("templates", package = "rcommons")}.}
\value{Invisibly a list with template, commit and path.}
\seealso{\code{\link{init}}, \code{\link{setup_group}}, \code{\link{setup_site}}}
