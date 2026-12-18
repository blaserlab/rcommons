\name{catalog}
\alias{catalog}
\alias{status}
\alias{doctor}
\title{Inspect Project Records and Diagnose Environment Problems}
\description{
Read the current user's project catalog, compare package and session paths, or
diagnose cached content, project libraries, dependencies, and startup conflicts.
}
\usage{
catalog(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

status(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

doctor(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()), verify = FALSE)
}
\arguments{
  \item{verify}{For \code{doctor()}, request a full content audit. The default checks metadata.}
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
  \item{project}{Project directory or a directory within it. \code{doctor()}
  can also report that a directory has no recognized project.}
  \item{config}{A \code{\link{commons_config}} object, a named list of its
  arguments, or \code{NULL} for the session configuration or defaults.}
}
\details{
Catalogs describe the latest committed generation for this user and runtime.
An older running session may still have a previous generation active. These
functions do not update packages or repair state automatically.

\code{doctor()} checks cached artifact metadata, untracked project-library
entries, stale active generations, missing or stale project-local catalogs,
project package contents, required
dependencies, loaded namespace identities, and existing project startup files.
Filesystem scanning/access errors or unreadable committed metadata may still
raise an error instead of producing a diagnostic row.
}
\value{
\code{catalog()} returns the package-record data frame described by
\code{\link{cache_catalog}}, with \code{link_mode} and \code{generation}.
Attributes \code{project_catalog}, \code{project_manifest}, and \code{library}
give the project export and current private library paths.

\code{status()} adds \code{library_path}, logical \code{present} and
\code{loaded}, \code{loaded_path}, and logical \code{active_generation}.

\code{doctor()} returns a data frame with character \code{check},
\code{package}, and \code{message}, and logical \code{ok}.
}
\examples{
\dontrun{
root <- tempfile("rcommons-diagnostics-example-")
cfg <- commons_config(cache = file.path(root, "cache"),
                      library_root = file.path(root, "user_project"))
project <- file.path(root, "analysis")
init(project, packages = character(), config = cfg, activate = FALSE)
catalog(project, config = cfg)
status(project, config = cfg)
doctor(project, config = cfg)
}
}
\seealso{\code{\link{snapshot}}, \code{\link{sync_catalog}},
\code{\link{startup_status}}, \code{\link{cache_verify}}}

