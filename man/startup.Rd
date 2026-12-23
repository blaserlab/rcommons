\name{startup}
\alias{startup}
\alias{startup_status}
\alias{write_profile}
\title{Activate Projects Through a User or Site Startup Profile}
\description{
Set repositories and discover a project from the current directory or an
ancestor. Generate the same managed startup block for a user profile or
\file{Rprofile.site}, without creating a project \file{.Rprofile}.
Inspect startup selection and recorded activation without changing the session.
\code{startup_status()} also probes pak in a clean worker. Its \code{pak_worker}
field contains \code{ok} and either version and path or an error message.
Ordinary startup does not run this probe. The status fields \code{template}
and \code{template_root} report the default source and its shared root.
The latter is NULL for a personal source or when no default is selected.
}
\usage{
startup(config = NULL, project = NULL,
  verbose = TRUE)

startup_status(verbose = TRUE)

write_profile(path, config = NULL, overwrite = FALSE,
  verbose = TRUE)
}
\arguments{
  \item{verbose}{Show progress and operation details. Use \code{verbose = FALSE} for a quiet call.}
  \item{config}{A \code{\link{commons_config}} object, a named list of its
  arguments, or \code{NULL} for the session configuration or defaults.}
  \item{project}{Directory from which to search upward for a \file{.rcommons}
  marker or \file{.Rproj} file. \code{NULL} starts at \code{getwd()}.}
  \item{path}{Path to the profile file to create or update.}
  \item{overwrite}{Logical. Required to update any existing target file.
  Existing text outside the managed block is preserved and the original file
  is backed up before replacement.}
}
\details{
Outside a recognized project, \code{startup()} sets repositories and
configuration without creating a project library. Within a project it activates
the current user's generation. If missing and \code{auto_init = TRUE}, that
state is initialized in an isolated R process from the compatible cache.
Startup does not contact package repositories, change the working directory,
or require an interactive session.

Install rcommons and its infrastructure dependencies in a library visible
before project activation. A site deployment normally uses an administrator
managed site library. Alternatively set the environment variable
\env{RCOMMONS_BOOTSTRAP_LIBRARY} to the bootstrap library before starting R.
If no override is set, the generated block looks first for rcommons in the
explicitly configured site library.
For a user installation, the normal startup-visible user library (configured
through \env{R_LIBS_USER}) must already exist when R starts. A package installed
only in an activated project's library will not necessarily be available at the
next startup. Set \env{RCOMMONS_BOOTSTRAP_LIBRARY} in the user or site
environment before startup when using a dedicated bootstrap library.

The writer validates the complete proposed profile with the R parser before
replacement. Incomplete or duplicate managed markers cause an error. It does
not modify \file{.Renviron}, Git configuration, or project startup files.

With the default \code{strict = TRUE}, a generated-profile startup failure
prints a diagnostic and exits R with status 1, even in interactive R. Start
\code{R --vanilla} to repair the profile, configuration, or project library.
With \code{strict = FALSE}, the block records
\code{getOption("rcommons.startup_error")}, clears the active-project option,
restricts library paths to \code{.Library}, and warns instead. Other profile
code executing afterward can change that state. A direct call to
\code{startup()} throws an ordinary error; it never quits R itself.

For RStudio, the user profile must be named exactly \file{.Rprofile} in the
directory returned by \code{path.expand("~")} in that R session. A file named
\file{Rprofile.test} is only a proposed file unless explicitly selected through
\env{R_PROFILE_USER}. Restart R to test a changed profile; simply resuming an
existing session does not demonstrate that a profile was read again.

R reads the file selected by \env{R_PROFILE_USER} when that variable is set.
Otherwise a \file{.Rprofile} in the startup working directory takes precedence
over the home \file{.Rprofile}. An existing project profile, including an older
environment's activation script, can therefore bypass the home profile. Inspect
and deliberately reconcile that file or selector; rcommons does not remove
another environment's configuration. The user \file{.Renviron} or a launcher
can set these selectors before profile processing. R startup flags such as
\option{--vanilla} and \option{--no-init-file} can skip profiles; graphical
front ends may interpret their launch options differently. Later user startup
code may also override a site profile.

Newly generated blocks record \code{getOption("rcommons.profile_loaded")}
when entered and keep a completion record in
\code{getOption("rcommons.profile_state")}. On successful interactive startup
they report the active project, or explain that configuration is loaded but no
project is active. They show the active project directory and library (or
the configured library root), configured site library, R system library and
cache paths. Set \code{options(rcommons.startup.quiet = TRUE)} before the
managed block to suppress this acknowledgement. Scripts remain quiet. Older
generated profiles must be regenerated to gain these markers and messages;
\code{write_profile(..., overwrite = TRUE)} replaces only the managed block,
with a backup of the original file.

\code{startup_status()} is a read-only diagnostic. It reports R's home, the
user's home and current working directory, startup selector paths, inferred
profile/environment-file selection and file availability, the execution marker,
configuration and activation status, project discovery, bootstrap and active
library paths, and the recorded startup error. It neither initializes projects
nor sources profiles, modifies session options, or prints the entire
environment. When available, inference uses the directory and selector values
recorded at managed-block entry. Otherwise it uses the current session values,
which may have changed since startup. R does not expose a definitive list of
executed profile files: an inferred candidate is never presented as proof that
that file ran. A missing execution marker also cannot prove that an older
profile or a direct \code{startup()} call did not configure rcommons.
}
\value{
\code{startup()} invisibly returns the normalized project root, or \code{NULL}
outside a recognized project. \code{write_profile()} invisibly returns the
profile path, with a \code{backup} attribute when an existing file was backed
up.

\code{startup_status()} returns a named list. \code{selection} is a data frame
with file role, selector variable and value, inferred source and path, existence,
readability, and startup-flag suppression. \code{profile_observed} and
\code{profile_completed} describe the recorded managed-block execution, not
the inferred source filenames. \code{configured}, \code{active_project},
\code{project_found}, \code{startup_error}, \code{library_paths}, and
\code{notes} describe the current session and useful explanations.
}
\examples{
\dontrun{
# Run in the RStudio session whose startup is being investigated.
startup_status()

profile <- tempfile("Rprofile-proposed-")
write_profile(profile, config = list(cache = "/opt/rcommons/cache",
                                    write_cache = FALSE))
# Review the proposed file before deploying its block at user or site scope.
unlink(profile)
}
}
\seealso{\code{\link{commons_config}}, \code{\link{activate}}}

