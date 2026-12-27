\name{setup_personal}
\alias{setup_personal}
\alias{setup_site}
\title{Configure personal startup or prepare a site startup file}
\description{Write the managed startup block using the library containing
the loaded rcommons package. Use a dedicated library for management tools
because its packages remain visible in active projects.}
\usage{
setup_personal(overwrite = FALSE, repos = NULL, cache = NULL,
               library_root = NULL, verbose = TRUE, bioc_version = NULL)

setup_site(cache, path = "Rprofile.site.proposed", repos = NULL,
           overwrite = FALSE, verbose = TRUE,
           cache_policy = c("readonly", "hybrid", "shared"),
           publishers = character(), template = NULL,
           template_root = dirname(cache),
           project_guard = c("off", "warn", "enforce"),
           base_project = "~/.rcommons/baseproject",
           protected_paths = character(), bioc_version = NULL,
           from = NULL)
}
\arguments{
\item{overwrite}{Allow a managed block to be added to or updated in an
existing file. Changed files are backed up. This controls the destination
only. Use \code{from} to select a source profile.}
\item{from}{Optional existing site profile to read without executing it.
If both \code{cache} and \code{from} are omitted, use \env{R_PROFILE}
when set, otherwise \file{Rprofile.site} in \code{R.home("etc")}.}
\item{bioc_version}{Optional Bioconductor release string for the R major.minor
running setup, e.g. \code{"3.24"} for R 4.6. A named character vector can
cover multiple R series. See \code{\link{rcommons_config}}. The default
\code{NULL} leaves \env{R_BIOC_VERSION} alone.}
\item{repos}{Optional named character vector of repository URLs.}
\item{cache}{Personal package cache or, for site setup, an existing shared
cache directory that readers can access. Supplying \code{cache} without
\code{from} creates a fresh site configuration using the argument defaults.}
\item{library_root}{Optional location for private project libraries.}
\item{verbose}{Print a message about the generated file.}
\item{cache_policy}{Site default for logins outside \code{publishers}.
\code{"readonly"} uses only cached builds. \code{"hybrid"} searches the shared
cache first and installs missing builds in \file{~/.rcommons/cache}.
\code{"shared"} directs all users to publish to the shared cache.}
\item{publishers}{Login names assigned \code{"shared"} at startup.
Grant filesystem write access separately.}
\item{template}{Optional site default for new projects and packages.
Supply a GitHub owner/repository or local Git directory, optionally followed
by @ and a branch, tag or full commit ID. This is the fallback when there is no
published default. NULL omits the fallback.}
\item{template_root}{Existing protected Unix directory containing the
shared \file{templates/} directory. Defaults to the parent of the normalized
package cache. An explicit root also applies to defaults published later.}
\item{project_guard}{Site project policy. The default \code{"off"} preserves
normal startup. \code{"warn"} reports work outside a project.
\code{"enforce"} starts interactive sessions outside a valid project in
\code{base_project} and returns users to the active project between tasks.}
\item{base_project}{Fallback project for \code{"enforce"}. Use an absolute
path or a path starting with \file{~/} for a separate project per user.}
\item{protected_paths}{Additional directory trees to protect from project
creation. Supply absolute or \file{~/} paths. With the guard enabled,
project creation in these trees or at their ancestors warns or fails
according to the policy, including in scripts.}
\item{path}{Destination for the site profile. By default a proposal in
the working directory.}
}
\details{
Personal setup writes \file{~/.Rprofile}. It refuses a linked profile,
a different \env{R_PROFILE_USER} target or an existing group membership.
Restart R normally after setup. The default site proposal must be reviewed
and deployed by an administrator. By default, the site cache is
read-only. Both site and group profiles resolve the login and private paths
at startup. Use a read-only or hybrid default to designate specific publishers.
A shared default requires write access for every user.

When updating a site, supply only the changes. For example, run
\code{rcommons::setup_site(bioc_version = "3.24")} under R 4.6.
The reader recovers the saved policy and publisher list before any
login-specific changes. Omitted settings and code outside the managed
block are preserved. Explicit \code{repos = NULL} restores repository
defaults and \code{publishers = character()} clears the publisher list.
A scalar release replaces the pin for the current R series alone.
A named vector replaces the entire mapping and \code{bioc_version = NULL}
clears all pins.

Load rcommons from the same tools library used by the source profile.
If the block is missing, ambiguous or cannot be reproduced, setup stops.
To change the cache, supply both \code{from} and \code{cache}. To edit
in place, use the same file for \code{from} and \code{path} and set
\code{overwrite = TRUE}. Review a separate proposal before deployment.

Site profiles preserve \file{~/} in the guard settings until each user's
session resolves the paths. Keep the fallback outside protected trees.
See \link{rcommons_config} for built-in protections and limitations.

To select a default without regenerating the profile, use
\code{template_update(template, site = root, default = TRUE)}
where \code{root} is the same directory as \code{template_root}. Setup and
startup do not fetch the template. The owner maintains the template directory
independently of package publishers. Neither function
installs packages. See \code{vignette("setup-personal", package = "rcommons")}
and \code{vignette("setup-site", package = "rcommons")}.
}
\value{The file path invisibly, with a backup attribute after replacement.}
\seealso{\code{\link{template_update}}, \code{\link{setup_group}}, \code{\link{startup_status}},
\code{\link{setup_site}}, \link{rcommons_config}}
