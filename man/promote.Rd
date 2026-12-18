\name{promote}
\alias{promote}
\title{Publish personal installed builds to the active group cache}
\usage{
promote(packages = NULL, dry_run = FALSE, config = NULL,
        verbose = getOption("rcommons.verbose", interactive()),
        verify = FALSE)
}
\arguments{
\item{packages}{Names of personal roots or NULL for all personal builds.}
\item{dry_run}{Report proposed actions without writing.}
\item{config}{Configuration for the active group runtime.}
\item{verbose}{Show progress.}
\item{verify}{Also audit source and reused destination content.}
}
\description{Publish trusted installed builds from the caller's personal
cache. A named request selects compatible personal roots and their required
dependencies across the two caches. Existing identical builds are reused.
With NULL, all personal versions are considered and each requirement must
have an available candidate. No package is downloaded.}
\details{Use an active group configuration and an account with shared
publication rights. A hybrid member can preview without shared write access.
The readonly policy disables promotion. Existing private artifacts and project
links remain intact. Publication is atomic per build. Repeat an interrupted
operation to complete the transfer. Use options(rcommons.timing = TRUE)
for elapsed times including traversal, hashing, copying and index updates.}
\value{Data frame with package, version, hash, runtime, action and path.}
\seealso{\code{\link{cache_transfer}}, \code{\link{setup_group}}}
