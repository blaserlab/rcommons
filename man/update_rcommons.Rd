\name{update_rcommons}
\alias{update_rcommons}
\title{Update rcommons in the Tools Library}
\description{Install rcommons from GitHub or a local checkout into the
library that supplied the running package. Restart R after the update.}
\usage{
update_rcommons(source = "blaserlab/rcommons", verbose = TRUE)
}
\arguments{
\item{source}{The default fetches the default branch of
\code{blaserlab/rcommons} with Git. Alternatively supply a local
rcommons source directory. Local installation includes uncommitted edits.}
\item{verbose}{Print the destination and restart reminder.}
}
\details{
The personal user, group owner or site administrator needs write access
to the tools library. Permission to publish packages in a cache is separate.
Check the destination with \code{getNamespaceInfo(asNamespace("rcommons"), "path")}.
The function checks the running installation against configured tools
and refuses project libraries, linked packages and configured cache locations.

Installation uses \code{R CMD INSTALL} in a separate process. Install
the tools dependencies first. A local checkout requires no GitHub access.
Profiles, project libraries and cache selections are left alone.
In a shared installation update each R runtime separately and ask users
to restart before continuing. The running namespace is not reloaded.
}
\value{The destination library path, invisibly.}
\examples{
\dontrun{
update_rcommons()
update_rcommons("~/workspace/rcommons")
}
}
\seealso{\code{\link{startup_status}}, \code{\link{install}}}
