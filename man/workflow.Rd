\name{catalogs}
\alias{catalogs}
\alias{clone}
\alias{scan_dependencies}
\title{Use Git Projects and Discover Package Requirements}
\description{List portable user catalogs, clone and initialize a project, or
refresh its advisory dependency list without executing analysis code.}
\usage{
catalogs(project = getwd(), ref = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

clone(repo, project = NULL, config = NULL, activate = interactive(),
  open = activate, packages = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

scan_dependencies(project = getwd(), config = NULL, full = FALSE,
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
  \item{project}{A project directory. For cloning, a new destination that defaults to the repository name.}
  \item{ref}{Optional Git revision. The default reads working files.}
  \item{repo}{Git URL, local path, or GitHub owner/name.}
  \item{config}{Configuration from \code{\link{commons_config}}.}
  \item{activate}{Activate the cloned project.}
  \item{open}{Request opening the project in interactive RStudio.}
  \item{packages}{Initial package selection as for \code{\link{init}}.}
  \item{full}{Read all eligible files again, bypassing cached metadata.}
}
\details{
The incremental scanner looks for literal library calls, namespace references
and data_attach calls in R scripts and R chunks of Rmd, Qmd and Rnw documents.
It can miss dynamic calls or include conditional dependencies. Put additional
package names in required_packages.txt at the project root, one per line.
The result is published under library_catalogs/required_packages.tsv.
Automatic scans are best effort. Run explicitly to diagnose errors.
Catalogs are updated on library changes. Startup does not reconcile a private
library with the checked-out catalog. Use \code{\link{restore}} explicitly.
}
\value{\code{catalogs} returns user, runtime and file columns.
\code{clone} returns the initialization result invisibly.
\code{scan_dependencies} returns package names, file counts and detection methods.}
