\name{cache_import}
\alias{cache_import}
\alias{cache_catalog}
\alias{cache_dependencies}
\alias{cache_verify}
\title{Import, Inspect, and Verify Immutable Cached Package Builds}
\description{
Copy installed R packages into a content-addressed cache, read published build
and dependency records, or verify complete artifacts without modifying them.
}
\usage{
cache_import(library = .libPaths()[1L], packages = NULL,
  config = NULL, source = NULL,
  verbose = TRUE)

cache_catalog(config = NULL, verify = FALSE,
  verbose = TRUE,
  scope = c("effective", "shared", "personal", "all"))

cache_dependencies(config = NULL,
  verbose = TRUE)

cache_verify(config = NULL, verbose = TRUE,
             packages = NULL)
}
\arguments{
  \item{scope}{Effective uses configured roots and deduplicates builds. In
  group sessions, shared and personal select a single physical cache. All
  includes both physical caches, retaining identical builds in both.}
  \item{verbose}{Show package progress and elapsed time. Use \code{verbose = FALSE} for a quiet call.}
  \item{library}{One installed-package library directory. Source directories
  and package tarballs must first be installed into a build library.}
  \item{packages}{For \code{cache_verify()}, select names to audit across all configured roots or NULL for all. For import, supply installed package names. \code{NULL}
  discovers entries in \code{library}; base R packages are skipped in automatic
  discovery and cannot be explicitly imported.}
  \item{config}{\code{NULL} for the session settings or a named list. See \link{rcommons_config}.}
  \item{source}{Optional provenance override: one character string or a named
  character vector keyed by package. Otherwise provenance is inferred from
  installed DESCRIPTION metadata. An imported package may lack enough source
  information for later reconstruction.}
  \item{verify}{Logical. Whether \code{cache_catalog()} recomputes content
  hashes as well as validating artifact metadata.}
}
\details{
Cache queries and maintenance run in a separate R process using the installed
rcommons build. Configuration, group scope and the default import library
come from the caller. Inspecting the cache before \code{install()} leaves
the session free to load management dependencies from the new generation.

Import preserves the source library. It validates installed metadata and
runtime compatibility, fingerprints installed contents, and publishes complete
artifacts under an operating-system writer lock. Identical existing artifacts
are reused after metadata checks. Published cache files are read-only. Cache ownership
and directory permissions remain the administrator's responsibility; hashes
and read-only modes do not prevent an authorized owner from replacing content.

Cache queries use paired runtime indexes when available. Missing, dirty
or damaged indexes fall back to per-artifact metadata. See
\code{\link{cache_reindex}} for maintenance and recovery. Queries select the configured runtime namespace and ignore
unfinished staging directories. A read-only consumer does not need a writer
lock to query artifacts. Duplicate identical builds across roots are represented
once by \code{cache_catalog()}, using cache order.

\code{cache_verify()} returns failed-artifact diagnostics rather than stopping
at the first invalid artifact. Errors scanning or accessing the cache still
raise an error. There is no automatic cross-user cache garbage collector.
}
\value{
\code{cache_import()} and \code{cache_catalog()} return data frames with
character columns \code{package}, \code{version}, \code{hash}, \code{runtime},
\code{path}, \code{cache}, \code{source}, \code{built}, and \code{published}.
\code{path} identifies installed package contents within the artifact.

\code{cache_dependencies()} returns a data frame with \code{parent},
\code{parent_hash}, dependency \code{package}, comparison \code{op}, required
\code{version}, and DESCRIPTION \code{field}.

\code{cache_verify()} returns a data frame with \code{package}, \code{version},
\code{hash}, artifact \code{path}, logical \code{ok}, and diagnostic
\code{message}. Empty inputs return zero-row data frames with these columns.
}
\examples{
\dontrun{
root <- tempfile("rcommons-cache-example-")
cfg <- list(cache = file.path(root, "cache"),
                      library_root = file.path(root, "state"))
cache_catalog(cfg)
cache_verify(cfg)
# Import an existing installed build library without changing it:
# cache_import("/path/to/build-library", config = cfg)
}
}
\seealso{\code{\link{install}}, \code{\link{migrate_library}}}

