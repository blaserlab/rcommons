\name{cache_transfer}
\alias{cache_transfer}
\alias{cache_compact}
\title{Copy verified installed builds between compatible caches}
\usage{
cache_compact(from, to, dry_run = TRUE, config = NULL,
               verbose = getOption("rcommons.verbose", interactive()))
cache_transfer(from, to, packages = NULL, dry_run = FALSE,
               config = NULL, verbose = getOption("rcommons.verbose", interactive()), verify = FALSE)
}
\arguments{
  \item{verify}{For \code{cache_transfer()}, request a full content audit. The default checks metadata.}
\item{from, to}{Separate existing cache root directories. The caller selects the destination explicitly and needs permission to write there.}
\item{packages}{Optional package names. Includes every matching build for the configured runtime. NULL selects all. Dependencies are not added automatically.}
\item{dry_run}{Verify and report proposed actions without writing to the destination.}
\item{config}{Configuration supplying the runtime and lock timeout.}
\item{verbose}{Show progress.}
}
\description{Check metadata before copying. Reuse matching builds. Publish each new artifact under the destination lock and check the copied bytes. No downloads or package installation are performed.}
\details{For side-by-side migration, cache_compact previews by default and requires a new runtime namespace in a separate existing root. Applying verifies source contents and copies builds with short directory identifiers. Keep the original for older links. Resume interrupted copies with cache_transfer and verify = TRUE. Only transfer trusted packages. Integrity checks do not establish trust. Source references are retained, so review them before sharing. Packages with absolute references to external libraries may still require those libraries on the target. An interrupted run can be repeated. Completed builds are retained.}
\value{A data frame of packages, versions, hashes, runtime, actions and destination paths.}
