\name{install}
\alias{install}
\title{Install Packages with Recursive Dependency Refresh}
\description{
Select compatible cached builds or obtain explicit sources through pak, then
publish a validated new project-library generation. Required dependencies are
refreshed recursively by default. The tools library supplies rcommons.
To update it, use \code{\link{update_rcommons}}. Explicit project requests
for rcommons are rejected.
}
\usage{
install(packages, project = getwd(), dependencies = TRUE,
  mode = c("auto", "new", "cache"), config = NULL, upgrade = FALSE,
  type = c("auto", "source"), version = NULL, hash = NULL,
  verbose = TRUE)
}
\arguments{
  \item{packages}{For \code{install()}, package names, \code{name@version}
  requests, or pak references such as \code{cran::name}, GitHub references, or
  \code{local::/path/to/package}. Existing local paths are accepted.}
  \item{project}{Initialized project directory or a directory within it.}
  \item{dependencies}{Logical. \code{TRUE} refreshes the full recursive
  required dependency closure from Depends, Imports, and LinkingTo.
  \code{FALSE} preserves existing dependency identities, while still rejecting
  a final library with missing or incompatible requirements.}
  \item{mode}{Use \code{"auto"} to prefer cached builds and obtain missing
  packages through pak. Use \code{"cache"} to prohibit repository access.
  Use \code{"new"} for fresh acquisition of requested roots through pak.
  Explicit references and source builds require auto or new mode.}
  \item{config}{\code{NULL} for the session settings or a named list. See \link{rcommons_config}.}
  \item{upgrade}{Logical. The default \code{FALSE} prefers compatible binary
  releases, even when a newer source release exists. \code{TRUE} explicitly
  requests pak's newest-version policy, which may select a newer source
  release. Installation uses an isolated staging library, so \code{FALSE} does
  not retain old project dependencies when \code{dependencies = TRUE}.
  This argument does not change cache-only version selection.}
  \item{type}{\code{"auto"}, the default, selects binaries with source
  fallback when the requested package, version, runtime, or dependency
  constraints cannot be satisfied by available compatible binaries. Explicit
  local, GitHub, and other source requests remain authoritative.
  \code{"source"} bypasses the rcommons installed cache and requests source
  packages for the installation and its dependency closure.}
  \item{version}{Exact version as a character string. An unnamed vector
  must match the requests in order. A named vector may pin a subset of
  package names. A version in the request must agree with this argument.}
  \item{hash}{Exact cached SHA-256 content hash, with the same naming rules.
  Supply 6 to 64 hexadecimal digits. A prefix must uniquely identify a build for the specified package and optional version. With both pins, both must match.
  Unavailable hashes fail. Incompatible with new mode, source builds or upgrades.}
  \item{verbose}{TRUE for progress and itemized receipt, FALSE for silence.
  The default is \code{TRUE} in scripts and interactive sessions. Explicit
  \code{NULL} requests a concise interactive summary and silent batch operation.}
}
\details{
Cache-only installation never contacts repositories. It compares package versions
numerically and resolves a compatible complete package set, including
constraints of unchanged project packages. Exact pins never silently fall
back to another build. Suggests packages are not added by the default required
dependency policy.

On Unix, requests for bare package names, GitHub references or a mixture of
both can reuse cached repository dependencies. For example,
\code{install("github::owner/repo@revision")} still installs the requested
GitHub revision through pak. The revision does not force a fresh installation
of every dependency.

After pak resolves the request, rcommons offers a temporary secondary library
of cache links for repository dependencies matching the planned names and
exact versions for this runtime. It prefers the project's current build when
several match. The stored source records provenance and does not restrict
these matches. For example, a package imported with an \code{installed::}
label or a URL can satisfy a repository dependency. The stored source and
hash are preserved. No reimport is necessary.

rcommons passes matching repository versions to pak as exact dependency
constraints. For a GitHub dependency, the cached package must also match
the GitHub host, owner, repository, subdirectory and full commit SHA
resolved by pak. rcommons checks the installed \file{DESCRIPTION} and
preserves the GitHub requirement. A branch that moves to a new commit
requires a matching build even when the package version is unchanged.

Direct requests, local paths, URLs and other remote types are excluded
from this secondary library. If pak installs a
replacement, the staged build takes precedence. Upgrades, explicit
package version or hash pins, \code{type = "source"}, \code{dependencies = FALSE},
references with query options and other source types bypass this optimization.

pak 0.11.2 or newer installs directly into a pending project generation.
After pak succeeds, completed builds are published to the configured writable
cache. Use \code{\link{cache_resume}()} after an interruption during caching. Explicit source requests remain
bound to the artifacts pak actually installed. A writable personal overlay may
be used alongside a read-only shared cache. pak is optional for cache-only
operations and does not automatically install operating-system packages here.

The default binary preference also applies to directly requested repository
packages. rcommons expresses unversioned repository requests through pak's
public dependency-request API, because pak's ordinary direct requests prefer
the newest release even with \code{upgrade = FALSE}. pak still resolves the
complete dependency graph; rcommons does not substitute its own repository
dependency solver. pak's installation-cost objective can also favor one source
package over a binary with several dependencies. rcommons therefore checks
repository packages selected as source for feasible binary alternatives,
starting with requested packages and then their dependencies. Available binary
versions are tried newest first as exact constraints on the full pak plan.
A preference is kept only when the complete plan remains compatible and the
target is actually selected as a binary. New source dependencies are checked
as they appear. The same accepted references and platforms are used for
installation. This policy preserves prior feasible binary choices; it does
not search every possible version combination to minimize the number of
source packages globally.

Exact user version requests are never weakened to obtain a binary. The
\code{?source} parameter on an individual pak reference is also honored.
During planning, transport, corrupt-metadata, and unexpected resolver errors stop the operation
instead of being treated as evidence that source is required. A limit of 1024
feasibility solves also stops before installation if preference planning cannot
complete within that bound.

On Linux, binaries require a repository that actually provides binaries for
the running R and system. The default configuration selects Posit Public
Package Manager's portable Linux repository on supported glibc systems.
Explicit repository configurations are preserved. See
\link{rcommons_config}. A repository or platform without an available
compatible binary requires source fallback; setting R's \code{pkgType}
alone cannot create Linux binaries.

After planning, if pak names failed repository binary downloads in automatic
mode, rcommons retries the pinned transaction once with source overrides
for those packages. With the default Posit Linux repository, the retry uses
a temporary source repository populated from Posit CRAN or, if needed,
cloud.r-project.org and its archive. This requires the matching sources and any build tools.
Source download errors and unrecognized failures stop the transaction.

If an installed repository binary fails the R version, operating system or
platform checks in automatic mode, rcommons attempts one source installation
of that package at the same version. A package declaring
\code{NeedsCompilation: yes} may have a blank platform when the installed
tree and namespace metadata show no native library. A missing platform on
native code remains an error. Unrelated failures do not trigger a source retry.

After a pak installation error, completed, loadable packages matching the
plan can enter the cache. Failed cache imports do not prevent validation of
other entries. The error lists retained packages. No project generation is
committed on failure. With dependencies enabled, \code{install()} can fetch a
missing dependency of an already cached root using configured repositories
and a writable cache. Use \code{mode = "cache"} for offline operation.

Once pak succeeds, the pending library persists until commit or explicit
discard. An ordinary pak error cleans up the failed working library after
salvage. The temporary dependency-request directory is separate. Downloaded source or binary archives
and locally built archives normally remain in pak's separate, user-scoped
persistent cache. A binary installation does not necessarily download any
source archive. Inspect the actual location with
\code{pak::cache_summary()$cachepath}, all entries with
\code{pak::cache_list()}, or source entries with
\code{pak::cache_list(platform = "source")}. Set \env{R_PKG_CACHE_DIR}
before starting R to relocate pkgcache's cache base; pak adds its own
subdirectories, so inspect \code{cache_summary()} for the exact location.
This differs from \env{PKG_CACHE_DIR}, pak's temporary download work area.
The more specific pak setting \env{PKG_PACKAGE_CACHE_DIR} also changes the
installation archive directory, but pak 0.11.2's inspection utilities do not
honor that override and can report a different cache. rcommons does not delete
pak's persistent cache. This download cache is not a guaranteed long-term
source archive.

Source provenance is retained for direct and dependency packages, including
versioned repository references, available custom source-tarball URLs, and
resolved GitHub commit identities. Project manifests also record repository
configuration. These records cannot guarantee future source availability.

Mutations run in isolated R workers. After committing a new generation, an
active caller attempts activation. Under the default strict policy, conflicting
loaded packages cause a warning and \code{restart_required = TRUE} on the
returned value; the caller keeps its previous library until restart. The new
generation remains committed. See \code{\link{init}}.
}
\value{
Invisibly, a data frame of selected package records, including refreshed
dependencies. Columns are described in \code{\link{cache_catalog}}. A
\code{restart_required = TRUE} attribute indicates that the calling session
could not activate the committed generation.
}
\examples{
\dontrun{
# These cache-only examples assume an initialized project and cached builds.
install("examplepkg", mode = "cache", project = "/path/to/project")
install("examplepkg", mode = "cache", project = "/path/to/project", dependencies = FALSE)
install("examplepkg", mode = "cache", project = "/path/to/project", version = "1.0.0")
# Bypass the installed cache while still preferring a repository binary.
install("examplepkg", project = "/path/to/project", mode = "new")
# Explicitly request a source installation.
install("examplepkg", project = "/path/to/project", type = "source")
}
}
\seealso{\link{rcommons_config}, \code{\link{cache_import}},
\code{\link{snapshot}}}

