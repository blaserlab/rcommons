\name{snapshot}
\alias{snapshot}
\alias{restore}
\alias{rebuild}
\title{Record, Restore, or Rebuild a Project Environment}
\description{
Verify and export an exact project manifest, restore its recorded cached
artifacts, or explicitly reconstruct recorded versions from available sources.
}
\usage{
snapshot(project = getwd(), file = NULL, config = NULL,
  verbose = TRUE, verify = FALSE)

restore(file, project = getwd(), clean = TRUE, config = NULL,
  ref = NULL, runtime = NULL, upgrade = FALSE, rebuild = FALSE,
  verbose = TRUE)

rebuild(file, project = getwd(), config = NULL, clean = TRUE,
  verbose = TRUE)
}
\arguments{
  \item{verify}{For \code{snapshot()}, request a full content audit. The default checks metadata.}
  \item{project}{Initialized project directory or a directory within it.}
  \item{file}{For \code{snapshot()}, an optional new RDS file path; existing
  files are not overwritten. For \code{restore()} and \code{rebuild()}, an RDS
  manifest path or a manifest list returned by \code{snapshot()}.}
  \item{config}{\code{NULL} for the session settings or a named list. See \link{rcommons_config}.}
  \item{ref}{Git revision for a named user catalog.}
  \item{runtime}{Runtime directory from \code{catalogs()} when multiple catalogs match.}
  \item{upgrade}{Allow repository refresh for \code{restore("new")}.}
  \item{rebuild}{Explicitly reconstruct a recorded environment from source references.}
  \item{verbose}{Show snapshot and restore details, including package progress during repository installs.}
  \item{clean}{Logical. \code{TRUE} replaces the selected project package set;
  \code{FALSE} retains existing packages not replaced by the supplied manifest
  or rebuilt result. The complete result must satisfy dependency requirements.}
}
\details{
Legacy snapshots and catalogs may include rcommons. Restore and rebuild
omit that entry even if its original artifact is missing. The running tools
version must satisfy any package requirements for rcommons.

Every committed generation already contains a manifest. \code{snapshot()}
checks installed identities and checks for untracked library entries and
conflicting loaded builds before returning or exporting it. It refuses to
snapshot the current project while the calling session is still active on an
older generation. Restart R in the project first.

For \code{restore()}, file may also be a user name from \code{\link{catalogs}},
\code{"new"} for the newest compatible cached set of current packages, or
\code{"minimal"} for direct packages detected in code and their dependencies.
Minimal restore may use repositories. Review \code{\link{scan_dependencies}} first.
By default restoring a manifest or user catalog is an exact, offline operation. It requires the same runtime
namespace and accessible artifacts matching every recorded package, version,
and content hash. It does not replace a missing build with a nearby version or
different same-version content.

\code{rebuild()} explicitly uses pak to reconstruct recorded package versions
from their source references, using saved repository configuration when
available. It can target a different compatible R/runtime namespace. Resulting
installed contents receive their own identities and require analysis validation.
Records with insufficient source provenance are rejected. Local source paths,
remote commits, and repository tarballs must still be available. Reconstruction
does not restore external tools, system libraries, or compiler configuration.

Both restore and rebuild commit complete generations in isolated R processes.
Under the default strict policy, a conflicting loaded package in the active
caller leaves that caller on its older library, with a warning and a
\code{restart_required = TRUE} result attribute after successful commit.
}
\value{
\code{snapshot()} invisibly returns a manifest list containing schema and
runtime identity, project and generation information, package records, link
metadata, repository configuration, and timestamps.
\code{restore()} invisibly returns the complete restored package-record data
frame. \code{rebuild()} invisibly returns the rebuilt package records. Mutation
results may have a \code{restart_required = TRUE} attribute.
}
\examples{
\dontrun{
root <- tempfile("rcommons-snapshot-example-")
cfg <- list(cache = file.path(root, "cache"),
                      library_root = file.path(root, "state"))
first <- file.path(root, "first")
second <- file.path(root, "second")
init(first, packages = character(), config = cfg, activate = FALSE)
saved <- snapshot(first, config = cfg)
init(second, packages = character(), config = cfg, activate = FALSE)
restore(saved, project = second, config = cfg)
}
}
\seealso{\code{\link{catalog}}, \code{\link{rollback}},
\code{\link{migrate_library}}}

