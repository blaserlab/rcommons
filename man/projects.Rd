\name{init}
\alias{init}
\alias{activate}
\alias{remove}
\alias{rollback}
\title{Initialize, Activate, Remove Packages, or Roll Back a Project}
\description{
Manage separate user/project libraries as complete immutable generations.
Initialization creates an RStudio project file and a small discovery marker.
Package libraries remain in the user's configured \file{user_project} root;
readable catalogs and exact manifests are also exported inside the project.
}
\usage{
init(project = getwd(), packages = NULL, config = NULL,
  activate = interactive(), open = activate, git = TRUE, github = FALSE, private = TRUE,
  template = NULL, kind = c("project", "package"), template_args = list(),
  verbose = getOption("rcommons.verbose", interactive()))

activate(project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

remove(packages, project = getwd(), config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))

rollback(project = getwd(), generation = NULL, config = NULL,
  verbose = getOption("rcommons.verbose", interactive()))
}
\arguments{
  \item{verbose}{Show progress and operation details. Defaults to interactive sessions unless the rcommons.verbose option is set.}
  \item{template}{Local template directory, GitHub owner/repository, or trusted creation function.
  Git sources can include @revision. Omission uses the configured default for new directories.
  Explicit NULL skips the default. For a function only, the following applies.
  It is called once as \code{template(path, kind, ...)} in the caller's R session.}
  \item{kind}{Either \code{"project"} or \code{"package"}. Package creation requires a provider.}
  \item{template_args}{Named list of provider-specific arguments. Names must be unique
  and cannot include \code{path} or \code{kind}.}
  \item{project}{Project directory. \code{init()} may create it. Other
  operations also accept a directory within an existing marked project.}
  \item{packages}{Package names. For \code{init()}, \code{NULL} selects all
  compatible cached package names except tools already supplied by the configured
  site library. Explicit selections and required project dependencies remain
  recorded. Supplying \code{character()} starts empty, and named
  selections include required dependencies. For \code{remove()}, names to
  remove from the current project.}
  \item{config}{A \code{\link{commons_config}} object, a named list of its
  arguments, or \code{NULL} for the session configuration or defaults.}
  \item{git}{Initialize a local Git repository if needed and append missing ignore rules.}
  \item{github}{Use TRUE or a repository name to request GitHub creation via the authenticated gh CLI. No automatic commits or pushes.}
  \item{private}{Create a private GitHub repository by default.}
  \item{activate}{Logical. Whether \code{init()} should activate the resulting
  library in the calling session. Defaults to \code{interactive()}.}
  \item{open}{With activation, request that interactive RStudio open the
  project's single \file{.Rproj} in the current session via \pkg{rstudioapi}.
  Switching projects can restart R and prompt to save work. Set to
  \code{FALSE} for library activation alone. Already open projects, background
  workers and ordinary R sessions do not switch.}
  \item{generation}{Retained generation directory name, such as
  \code{"000000000001"}. \code{NULL} chooses the immediately preceding
  committed generation.}
}
\details{
Initialization is cache-only and is valid with an empty cache. Default
initialization skips builds with missing dependency names when recovering
from an incomplete cache. Explicit selections still require a complete set. It creates a
normal \file{.Rproj} file that can be opened in RStudio, preserving an existing
project's filename and settings. New project files disable automatic workspace
restore and save. The \file{.rcommons} marker supports project discovery from
ordinary R sessions and subdirectories; it is not a startup script.

Repeated initialization repairs missing scaffolding and refreshes a missing or
stale project catalog, but does not update an existing library's package set.
It writes no project \file{.Rprofile}. Project identity includes the normalized absolute path;
moving a project requires restoring its snapshot at the new location.

New private libraries and catalog exports use the full runtime directory,
for example \file{R-4.5-x86_64-pc-linux-gnu-linux-rhel-9.6}. An optional
runtime tag is appended. Existing libraries under the earlier hashed
runtime spelling or the former default root are reused,
without moving files or selecting newer packages. Explicit configured paths,
including paths named \file{state}, remain authoritative. Ambiguous duplicate
initialized layouts are reported instead of merged.

Each committed generation also exports \file{catalog.tsv},
\file{dependencies.tsv}, and \file{manifest.rds} under
\file{library_catalogs/<user-key>/<runtime-directory>/} in the project.
Different users and runtimes have separate exports. The exact manifest is
accepted by \code{\link{restore}}. If a read-only project or another filesystem
error prevents export, the private library commit remains valid and a warning
identifies the export problem. \code{\link{sync_catalog}} repairs the project
copy after write access is available; \code{\link{doctor}} detects stale copies.

\code{activate()} checks the selected generation and sets library paths to
its library, the optional configured site library, and \code{.Library}, excluding arbitrary user/site fallbacks. It
also records active-project configuration and repositories. Under the default
strict policy, incompatible loaded namespaces cause an error before paths
change. Non-strict activation warns and permits the change.

\code{init()}, \code{remove()}, and \code{rollback()} perform mutations in an
isolated R process, validating a complete proposed package set before publishing
a new generation. Removal fails if remaining packages require the removed
package. Rollback republishes the selected earlier set as a new generation;
it does not delete history or cached artifacts.

After a successful commit, an active calling session attempts activation.
Under the default strict policy, a changed or removed already-loaded namespace
causes a warning, retains the calling session's previous library paths, and adds
\code{restart_required = TRUE} to the returned value. Restart R to use the
committed generation. A failed preparation leaves the preceding complete
generation available. Other running sessions can continue using retained older
generations.

The \file{project.lock} file supports an operating-system lock around each
private library update. Its presence does not mean a lock is held. Leave lock
files in place; deleting one during an operation can defeat coordination.
Generations retain prior sets of links for running sessions and rollback.
In symlink or junction mode, generations share installed package contents in
the cache. Explicit copy mode duplicates those contents.

Use \code{rcommons::remove()} explicitly to distinguish package removal from
\code{base::remove()}, which removes R objects.
}
\section{Git and local templates}{
Use a new destination. The native renderer combines common files with project or package files.
Supported arguments in \code{template_args} include title, author, holder, fields, roxygen,
mit, news and vars. See \code{vignette("templates", package = "rcommons")} and
\code{\link{template_update}}. The source and revision are recorded in \file{.rcommons}.
}
\section{Function providers}{
Supply a new destination. The provider writes only inside an empty staging
directory with the final basename and uses relative references. Its return
value is ignored. Raise an error to cancel. No templates are bundled.
The provider can supply one RStudio project file. Leave \file{.git},
\file{.rcommons}, \file{library_catalogs}, \file{.Rprofile} and \file{.Renviron}
to the environment manager. Symbolic links are rejected. For packages, supply
\file{DESCRIPTION} with a matching Package name and a \file{NAMESPACE}.
After validation the directory moves into place before normal initialization.
If initialization then fails, the generated files remain. Retry without a
provider. Startup never invokes the provider.
}
\value{
\code{init()} and \code{rollback()} invisibly return a list of project,
generation, library, manifest, catalog, history, and lock paths, plus the
RStudio project file(s), project export paths, actual \code{library_root},
actual \code{runtime_directory}, and logical \code{legacy_layout}.
\code{activate()} invisibly returns the activated library path.
\code{remove()} invisibly returns the remaining package-record data frame.
Mutation results may have attribute \code{restart_required = TRUE} as described
above.
}
\examples{
\dontrun{
root <- tempfile("rcommons-project-example-")
cfg <- commons_config(cache = file.path(root, "cache"),
                      library_root = file.path(root, "user_project"))
project <- file.path(root, "analysis")
init(project, packages = character(), config = cfg, activate = FALSE)
catalog(project, config = cfg)
}
}
\seealso{\code{\link{install}}, \code{\link{snapshot}}, \code{\link{startup}}}

