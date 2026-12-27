\name{cache_resume}
\alias{cache_resume}
\title{Finish Caching an Interrupted Project Installation}
\description{
Resume publication of installed packages after \code{\link{install}()} completed
its pak step. The current project library stays usable until the new generation
has passed dependency checks and is committed.
}
\usage{
cache_resume(project = getwd(), config = NULL, verbose = TRUE,
             discard = FALSE)
}
\arguments{
  \item{project}{An initialized project directory or a directory within it.}
  \item{config}{Session defaults or the original named configuration list.
  See \code{\link{rcommons_config}}.}
  \item{verbose}{Show progress and the number of packages remaining.}
  \item{discard}{If \code{TRUE}, remove this project's pending installation,
  including uncached files. Published artifacts and committed generations
  are preserved.}
}
\details{
After pak succeeds, the pending generation contains the installation plan and
the actual installed package directories. Starting in 0.1.0.9029, rcommons
saves the plan before validating the library. It sets aside pak's
\file{_cache} working directory and repeats any unfinished validation on
resume. Unexpected entries, including install locks, block publication.
Inspect the reported entries before retrying. Never treat a remaining lock
as evidence that a package finished installing. If the library is incomplete,
discard the pending work and rerun the original request.

Each validated build is published to
the configured cache or matched to an identical existing build. Its directory
is replaced by a link. Resume checks completed links against cache metadata,
then processes remaining directories without rehashing linked package trees.
An interrupted link replacement can be retried from the saved directory.
With \code{link_method = "copy"}, small receipts record completed imports
and the committed library uses verified copies.

Run this function from the same user, project, R runtime and cache configuration
after restarting R. Only one installation can be pending in that scope.
Resume uses the saved plan, including source information and requested pins.
A missing dependency or an incompatible binary may still require a repository
fetch. The original pak transaction is not rerun. Activation follows the
same rules as \code{\link{install}()}.

A changed project generation prevents a stale commit. If the original plan is
no longer appropriate, discard it and repeat the desired installation. A
failure before the successful pak plan is recorded cannot be resumed. If a
killed worker left incomplete work, discard it before retrying. This function
does not resume standalone \code{\link{cache_import}()} calls, rebuilds or
installations started before version 0.1.0.9026.
}
\value{
Invisibly, the selected package records as for \code{\link{install}()}, or
\code{TRUE} after discard. An error is raised when there is no pending work.
}
\examples{
\dontrun{
# Reopen the project after an interruption during caching.
cache_resume()

# Alternatively, abandon pending work and keep the current generation.
cache_resume(project = "/path/to/project", discard = TRUE)
}
}
\seealso{\code{\link{install}}, \code{\link{cache_catalog}}, \code{\link{rollback}}}
