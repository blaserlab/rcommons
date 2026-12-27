\name{discard}
\alias{discard}
\title{Discard Packages Installed Outside rcommons}
\description{
Recreate the exact selection in the current project's manifest in a fresh
generation. Omit external additions and restore replaced packages from cache.
}
\usage{
discard(project = getwd(), config = NULL, dry_run = FALSE, verbose = TRUE)
}
\arguments{
  \item{project}{An initialized project or a directory within it.}
  \item{config}{Session settings or a named configuration list.
    See \code{\link{rcommons_config}}.}
  \item{dry_run}{If \code{TRUE}, check the selection and show the plan
    without creating or activating a generation.}
  \item{verbose}{Show progress.}
}
\details{
Finish all installations first. Review \code{discard(dry_run = TRUE)}.
Each call scans the current library again. The operation covers all detected
external installations, including dependencies and same-version replacements.
An external package with unsatisfied dependencies can still be discarded.

The current manifest contains the selection from before the external changes.
In contrast, \code{\link{rollback}()} normally selects an earlier generation.
Discard verifies the recorded cache builds, including their content hashes.
This can take time with large packages. Read-only caches are sufficient.
No packages are downloaded, built, published or removed from cache.

The old library stays on disk. The new selection is activated for the current
project. Restart R if a discarded build was loaded. No generation is created
when there are no changes. Missing cache builds, unsafe entries, incomplete
installs, missing managed packages and pending managed installs require
inspection. See \code{\link{cache_resume}} for pending work.
}
\value{
A data frame of package names (\code{package}), external versions
(\code{installed}), recorded versions (\code{catalog}, \code{NA} for new
packages) and \code{action} (\code{remove} or \code{restore}). Returned
visibly for previews and invisibly otherwise.
}
\examples{
\dontrun{
  rcommons::discard(dry_run = TRUE)
  # After reviewing all changes
  rcommons::discard()
}
}
\seealso{\code{\link{adopt}}, \code{\link{catalog}}, \code{\link{doctor}}}
