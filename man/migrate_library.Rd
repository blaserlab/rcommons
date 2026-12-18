\name{migrate_library}
\alias{migrate_library}
\title{Migrate an Existing Installed Library Without Updating Its Packages}
\description{
Import the selected installed contents of a source library and commit that
exact package set to a user/project library. The original library is preserved.
}
\usage{
migrate_library(source_library, project = getwd(), config = NULL,
  packages = NULL,
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
  \item{source_library}{Installed-package library directory. This can be an
  existing blaseRtemplates project library for a compatible runtime.}
  \item{project}{Destination project directory, created and initialized if
  necessary. Existing project state is replaced by a new generation.}
  \item{config}{A \code{\link{commons_config}} object, a named list of its
  arguments, or \code{NULL} for the session configuration or defaults.}
  \item{packages}{Optional names to import. \code{NULL} discovers all
  non-base installed packages in the source library. A selected subset must
  still form a valid project package set.}
}
\details{
The operation runs in an isolated R process, uses \code{\link{cache_import}}
to copy and fingerprint installed packages, and commits the imported identities.
It does not select newer versions elsewhere in the cache, infer missing sources,
or mutate the source library. An old cache hash is not reused as the new content
identity. Broken links, invalid installed metadata, incompatible builds, or an
unsatisfied dependency set cause an error.

Use a separate cache/state configuration for a migration pilot and validate
scientific results in a fresh session before retiring the original environment.
Under the default strict policy, an active caller with a conflicting loaded
package retains its previous library after a successful commit and receives a
restart warning.
}
\value{
Invisibly, the migrated project catalog, including package records,
\code{link_mode}, and \code{generation}. A \code{restart_required = TRUE}
attribute indicates that the calling session could not activate the new
generation.
}
\examples{
\dontrun{
# Use an existing, compatible installed library and a fresh destination.
root <- tempfile("rcommons-migration-example-")
cfg <- commons_config(cache = file.path(root, "cache"),
                      library_root = file.path(root, "state"))
migrate_library("/path/to/old/project-library",
                project = file.path(root, "analysis"), config = cfg)
}
}
\seealso{\code{\link{cache_import}}, \code{\link{snapshot}},
\code{\link{rebuild}}}
