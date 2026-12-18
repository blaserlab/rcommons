\name{commons_config}
\alias{commons_config}
\title{Configure Cache, User and Project Libraries, Repositories, and Startup Policy}
\description{
Construct a validated configuration without creating directories or changing
the current session. Omitted cache, library, repository, and user settings resolve separately
for the user running R.
}
\usage{
commons_config(cache = NULL, library_root = NULL,
  repos = NULL,
  write_cache = NULL, user = NULL, link_method = "auto",
  lock_timeout = 10000, runtime_tag = NULL, verify = FALSE,
  strict = TRUE, auto_init = TRUE, site_library = NULL,
  git_prompt = TRUE, scan_dependencies = TRUE,
  verbose = getOption("rcommons.verbose", interactive()),
  project_guard = c("off", "warn", "enforce"),
  base_project = "~/workspace/baseproject", protected_paths = character())
}
\arguments{
\item{project_guard}{Interactive working directory policy. Off preserves normal startup.
Warn reports departures. Enforce starts outside sessions in the base project and
returns to the active project after a directory change. Checks occur between
top-level tasks. They cannot prevent deletion, catch changes within a task,
or control terminals. Protected project creation checks also apply to scripts.}
\item{base_project}{Absolute or home-relative fallback path evaluated for each user.
Its parent is reserved as a workspace root.}
\item{protected_paths}{Additional directory trees excluded from project creation.
Home, the filesystem root, the workspace root, private state, caches and tools
receive built-in checks. Parents of protected trees are also reserved.}
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
  \item{cache}{Character vector of cache roots in search order. \code{NULL}
  uses \code{tools::R_user_dir("rcommons", "cache")}. Exact duplicate
  identities are represented by the first configured root.}
  \item{library_root}{Root for separate user/project libraries. \code{NULL} uses
  \code{file.path(tools::R_user_dir("rcommons", "data"), "user_project")}.
  An explicitly supplied path, including a legacy directory named \file{state},
  is retained; configuration does not move or rename existing libraries.}
  \item{git_prompt}{Show the current branch in the interactive console prompt.}
  \item{scan_dependencies}{Refresh the advisory list of direct dependencies on startup and after library changes.}
  \item{site_library}{An existing readable library directory for trusted tools
  built for this runtime. Activated projects search it after the project and
  before the system library. Workers prefer it for management packages.
  The default \code{NULL} keeps the activated project isolated.}
  \item{repos}{Named character vector of package repository URLs. Missing
  names are generated. Used by startup and pak operations. \code{NULL} selects
  repositories for the running platform without contacting a server: compatible
  Linux systems use Posit Package Manager's portable \code{manylinux_2_28}
  CRAN repository; other systems use \url{https://cloud.r-project.org}.
  Explicit repository URLs, including \code{character()} for no repositories,
  are preserved. See Details for binary selection.}
  \item{write_cache}{One writable root also present in \code{cache}.
  \code{NULL} selects the first root; \code{FALSE} or \code{character()}
  disables publication. Read-only consumers can still initialize and link
  projects from available cache artifacts.}
  \item{user}{User identifier. \code{NULL} selects the operating-system user.
  This names state; it does not impersonate an account or grant permissions.}
  \item{link_method}{One of \code{"auto"}, \code{"symlink"},
  \code{"junction"}, or \code{"copy"}. Automatic mode uses Unix symlinks or
  Windows directory junctions. Link failures do not silently switch to copies.}
  \item{lock_timeout}{Nonnegative lock timeout in milliseconds.}
  \item{runtime_tag}{Optional administrative runtime label, at most 64
  characters, starting with a letter or digit and containing only letters,
  digits, dots, underscores, and hyphens. Supplements the R/platform/OS
  namespace; it does not probe external binary compatibility.}
  \item{verify}{Retained for compatibility with saved startup profiles. From
  0.1.0.9013 routine operations always use metadata. To audit installed
  files explicitly, call \code{cache_verify()} or \code{doctor(verify = TRUE)}.}
  \item{strict}{Logical. Reject incompatible already-loaded namespaces during
  activation. In a generated startup profile, \code{TRUE} also exits R with
  status 1 after a startup failure, including interactive startup. See
  \code{\link{write_profile}} for recovery and non-strict behavior.}
  \item{auto_init}{Logical. Whether startup may initialize this user's state
  for a recognized project using the compatible cache. Startup never downloads
  packages.}
}
\details{
Paths are normalized and explicit tilde paths are expanded when constructing
the configuration. The original unspecified defaults are retained for
\code{write_profile()}, so a shared profile can resolve them for each user.
  Leave user/library arguments unspecified when generating a site profile.

The automatic Linux repository requires a supported \code{x86_64} or
\code{aarch64} architecture and an identified glibc version of at least 2.28.
Unsupported or unidentified Linux systems use the standard CRAN repository,
where source fallback may be necessary. Windows and macOS use CRAN's native
binary repositories through pak. The default \code{repos = NULL} is retained
in generated profiles, so repository selection happens on the machine running
R, not the machine that wrote the profile. An explicit repository choice
remains fixed when the profile is copied.

Repository installations prefer a compatible binary by default, even when a
newer source version is available. Source is used when a suitable binary is
unavailable; sources such as local source trees and Git remotes may require
building. Binary availability is controlled by the configured repository and
the operating system, architecture, and R version. See \code{\link{install}}.

Functions accepting \code{config} also accept a named list of these arguments.
\code{config = NULL} uses \code{getOption("rcommons.config")} when set,
otherwise \code{commons_config()}. Construct a new configuration to change
derived runtime or user keys.
}
\value{
A list of class \code{rcommons_config}, containing normalized \code{cache},
\code{write_cache}, \code{library_root}, \code{user}, derived \code{user_key}
and \code{runtime}, and the repository, linking, locking, verification, strict,
and initialization settings. Attributes preserve arguments for profile
generation.
}
\examples{
\dontrun{
root <- tempfile("rcommons-example-")
cfg <- commons_config(cache = file.path(root, "cache"),
                      library_root = file.path(root, "user_project"))
shared <- commons_config(cache = "/srv/rcommons/cache", write_cache = FALSE)
}
}
\seealso{\code{\link{write_profile}}, \code{\link{cache_catalog}}}

