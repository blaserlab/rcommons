\name{cache_reindex}
\alias{cache_reindex}
\title{Rebuild One Runtime Cache Index}
\usage{
cache_reindex(cache = NULL, config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
\item{cache}{One cache root. Defaults to the configured writable cache.}
\item{config}{Configuration from \code{commons_config()}.}
\item{verbose}{Print the build and dependency counts.}
}
\description{Read all committed artifact metadata for the current runtime and
replace the paired package and dependency tables under the publisher lock.
Requires write access to the runtime directory. Existing packages and project
libraries are untouched. Use \code{cache_verify()} to audit package contents.}
\details{Run once for an existing cache and after changes by older writers or
external tools. A clean index is trusted until the next update. An interrupted
publication triggers a metadata scan until a successful update or rebuild.
An interrupted rebuild does not replace the last committed index.}
\value{Invisibly, a data frame with the columns of \code{cache_catalog()}.}
\seealso{\code{\link{cache_catalog}}, \code{\link{cache_verify}}}
