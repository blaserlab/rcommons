\name{sync_catalog}
\alias{sync_catalog}
\title{Refresh the Project Copy of a User's Package Catalog}
\usage{
sync_catalog(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
\item{project}{An rcommons project directory or a directory inside it.}
\item{config}{An rcommons configuration created by \code{commons_config()}.}
}
\description{
Copies the current committed user/project catalog, exact manifest, and dependency
table into the project's \code{library_catalogs} directory. Package-changing
operations refresh these files automatically. This function retries an export
after project write access has been restored, without creating another package
library generation.
}
\details{
Each user and compatible runtime has a separate directory below
\code{library_catalogs/<user_key>/<runtime>}. The directory contains
\code{catalog.tsv}, \code{manifest.rds}, and \code{dependencies.tsv}. Keep these
files with the project for reproducibility. The manifest can be passed to
\code{restore()} when its exact cached artifacts and compatible runtime remain
available. The files record the selected artifacts; they do not contain the
installed package bytes.

The private committed generation remains authoritative. A normal package
operation can succeed when a shared project is read-only; it issues a warning
if its project catalog cannot be refreshed. This explicit synchronization
function reports an error if publication fails. It serializes publication with
the user/project lock followed by a stable lock beside the project catalog,
replaces the complete metadata bundle recoverably, and
leaves an already identical bundle unchanged. Symbolic links and junctions are
not accepted as catalog destinations.
Unexpected files or directories inside an existing catalog bundle are preserved:
publication fails rather than deleting user-added content. Move that content
elsewhere before retrying synchronization.

If the same user maintains separate private libraries for this project on two
hosts, the project copy records the last completed export for that user and
runtime. It does not merge the libraries. \code{doctor()} checks the project copy
against the current host's private generation.

For shared writable projects, administrators must grant each user permission to
create their own directory below \code{library_catalogs}, or prepare those user
directories in advance. rcommons does not change existing project permissions.
New per-user namespaces and metadata bundle directories request mode \code{0755},
and new metadata files request mode \code{0644}, subject to a stricter user umask.
This allows peers to read a normally shared catalog without granting them write
access to its contents. Existing user-directory permissions are preserved.
}
\value{
Invisibly, a list containing \code{directory}, \code{catalog}, \code{manifest},
and \code{dependencies}, with the corresponding project export paths.
}
\seealso{\code{catalog()}, \code{snapshot()}, \code{restore()}, \code{doctor()}}
