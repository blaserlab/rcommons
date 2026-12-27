\name{adopt}
\alias{adopt}
\title{Register Packages Installed Outside rcommons}
\description{
Inspect installed packages added to the current project library by other
installers and register them together in a new project generation.
}
\usage{
adopt(project = getwd(), config = NULL, dry_run = FALSE, verbose = TRUE)
}
\arguments{
  \item{project}{An initialized project or a directory within it.}
  \item{config}{Session settings or a named configuration list.
    See \code{\link{rcommons_config}}.}
  \item{dry_run}{If \code{TRUE}, validate the selection and return a preview
    without publishing packages or changing the project.}
  \item{verbose}{Show progress during adoption.}
}
\details{
Activation checks the current library for new installed package directories
and replacements of managed links. For copy-mode entries, activation checks
the installed \file{DESCRIPTION} against the cached build. Adoption and the
final check before a generation change compare full package contents.
Detection alone never publishes packages. Finish all other installs first.

To reject all external changes, preview \code{\link{discard}(dry_run = TRUE)}
and then run \code{discard()}. This restores the current recorded selection.

Review \code{adopt(dry_run = TRUE)} before using \code{adopt()}. Each call
inspects the current state. Adoption includes all detected additions and
replacements, including installed dependencies. It preserves unrelated
catalog entries and checks the combined set of required dependencies.
It does not download missing packages or update unrelated builds.

An identical cached build can be reused even with read-only cache access.
New builds go to the configured writable cache. If that cache is shared,
other users may be able to use these builds. Only adopt trusted packages.
The preview shows \code{NA} for an unavailable write destination.

Unexpected links, unfinished install locks, incomplete packages and missing
managed entries require inspection. The physical \file{_cache} scratch
directory is skipped. The rcommons package belongs in the tools library.
For an interrupted managed install, see \code{\link{cache_resume}}.

A successful adoption creates a new generation using the configured link
or copy method. The old library remains on disk. A failure before commit
can leave published builds in the cache for a retry. Restart R if loaded
namespaces prevent activation of the new generation.
}
\value{
A data frame with \code{package}, \code{version}, \code{change} (add or
replace), \code{action} (reuse or publish), \code{cache} and \code{hash}.
The preview returns visibly. Adoption returns invisibly. With no changes,
the result has zero rows and the generation stays the same.
}
\examples{
\dontrun{
  rcommons::adopt(dry_run = TRUE)
  # After checking the package list and cache destinations
  rcommons::adopt()
  rcommons::catalog()
}
}
\seealso{\code{\link{install}}, \code{\link{cache_import}}, \code{\link{doctor}}}
