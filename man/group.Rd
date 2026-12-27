\name{setup_group}
\alias{setup_group}
\alias{join_group}
\alias{leave_group}
\alias{group_status}
\title{Manage a shared Unix installation through home profiles}
\usage{
setup_group(root, personal_cache = NULL, repos = NULL, overwrite = FALSE,
            verbose = TRUE, cache_policy = c("hybrid", "shared", "readonly"),
            publishers = character(),
  project_guard = c("off", "warn", "enforce"),
  base_project = "~/.rcommons/baseproject", protected_paths = character(), template = NULL,
  bioc_version = NULL)
join_group(root, verbose = TRUE)
group_status(verbose = TRUE)
leave_group(verbose = TRUE)
}
\arguments{
\item{project_guard}{Interactive working directory policy. Off preserves normal startup.
Warn reports departures. Enforce starts outside sessions in the base project and
returns to the active project after a directory change. Checks occur between
top-level tasks. They cannot prevent deletion, catch changes within a task,
or control terminals. Protected project creation checks also apply to scripts.}
\item{base_project}{Absolute or home-relative fallback path evaluated for each user.
The default \file{~/.rcommons/baseproject} is the only project root
allowed inside private state by the guard. Its parent remains protected.}
\item{template}{Optional fallback Git template. Publish its revision before use.
The owner can select a new default with
\code{template_update(repo, group = root, default = TRUE)} without rerunning
\code{setup_group()}. See \code{\link{template_update}}.}
\item{protected_paths}{Additional directory trees excluded from project creation.
Home, the filesystem root, the workspace root, private state, caches and tools
receive built-in checks. Parents of protected trees are also reserved.}
\item{verbose}{Print a brief profile or group message.}
\item{root}{Trusted shared rcommons directory. Install the tools first under
\code{tools/R-major.minor} as described in the group setup vignette.}
\item{personal_cache}{Legacy argument. TRUE selects hybrid and FALSE selects readonly.
Do not combine with an explicit cache policy.}
\item{cache_policy}{The group default is hybrid. The site default is readonly.
Hybrid reads shared then personal and writes privately.
Shared reads and publishes directly to the shared cache. Readonly uses the
shared cache without a write destination.}
\item{publishers}{Unix login names assigned the shared policy regardless
of the default. Filesystem permissions must be arranged separately.}
\item{bioc_version}{Optional Bioconductor release string for the R major.minor
running setup, e.g. \code{"3.24"} for R 4.6. A named character vector can
cover multiple R series. See \code{\link{rcommons_config}}. The default
\code{NULL} leaves \env{R_BIOC_VERSION} alone.}
\item{repos}{Named repository URLs or NULL for runtime defaults.}
\item{overwrite}{Replace differing generated group files after review.}
}
\description{
The owner creates shared configuration and an onboarding script. Each member
runs the script once to test and add a managed block to their home profile.
The group administrator controls code run by all members. Protect that tree
and its parents against replacement. Only join a trusted group.
}
\details{
Joining evaluates the proposed profile, including existing startup code,
in a separate R process before replacement. Existing profiles are backed up.
A conflicting managed block must be removed manually first.
Leaving removes only the group block and keeps caches and project libraries.
Restart R after joining or leaving. Local startup profiles may take precedence.
Use \code{R --vanilla} for recovery. See \code{vignette("setup-group", package="rcommons")}.
}
\value{
Setup invisibly returns a read-only configuration. Joining and leaving
return the profile path invisibly, with a backup attribute after replacement,
or FALSE when leaving without a profile. Status returns a diagnostic list
for the running session, including the configured \code{bioc_version}.
}
