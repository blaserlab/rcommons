\name{cache_consolidate}
\alias{cache_consolidate}
\title{Shorten build directories and repair private project generations}
\usage{
cache_consolidate(cache, dry_run = TRUE, config = NULL,
                  relink_only = FALSE, verbose = TRUE)
}
\arguments{
\item{cache}{One existing root holding named installed packages and .rcommons metadata.}
\item{dry_run}{Preview without writing. Set FALSE only during offline maintenance.}
\item{config}{Configuration for this runtime, user and private library root.}
\item{relink_only}{Repair the configured user's generation paths against an already
consolidated cache without writing to that cache.}
\item{verbose}{Report counts of changes.}
}
\description{Retire relative package aliases and move long build directories in place.
Full SHA-256 identities, selected versions, and generation numbers are retained.}
\details{Unix only. Back up the cache and user libraries and stop readers and
writers before applying in a clean session. The writer lock cannot stop readers.
During the operation some symlinks temporarily point at future locations.
Rerun the same operation after interruption before resuming work.
Only committed generations in this user's configured library root for this
runtime are covered. Other users must run with relink_only = TRUE after the
owner finishes, before starting their projects. External links are outside
the scope of this function. A directory literally named package from the
original 9012 format is unsupported. Use cache_verify for a content audit.}
\value{A data frame of build identities, original and destination directories,
alias removals and symlink counts.}
