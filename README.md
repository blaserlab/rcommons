# rcommons

`rcommons` gives each user and project a separate R package library backed by
an immutable cache of installed packages. The cache can belong to one user or
be shared by a lab. Package installation uses `pak` when a package is absent
from the cache or an explicit repository, remote, or local source is requested.

It preserves the blaseRtemplates working policy: **prefer the latest compatible
build already in the cache, and refresh its full required dependency closure by
default.** Existing projects change only through an explicit package operation.
Opening an initialized project does not update its packages.

Project activation uses one generated startup block in either the user's
`~/.Rprofile` or the installation's `Rprofile.site`. **No project `.Rprofile` is
created.** The same block works in interactive R, RStudio, and ordinary Rscript
startup. This release does not implement a renv backend or Quarto integration.

## Which guide should I read?

* [Personal setup](vignettes/setup-personal.Rmd) uses `setup_personal()` for one researcher.
* [Group setup](vignettes/setup-group.Rmd) uses `setup_group()` for a shared server or cluster. Members join individually.
* [Site setup](vignettes/setup-site.Rmd) uses `setup_site()` to prepare a site profile for review.
* [Project templates](vignettes/templates.Rmd) shows how to create and share a standard layout.
* [Using rcommons in RStudio](vignettes/getting-started.Rmd) covers daily work, linking packages and restoring a catalog. Use `vignette("getting-started", package = "rcommons")`.

Use `verbose = TRUE` on any public function for operation details in scripts.
Use `options(rcommons.verbose = FALSE)` to quiet routine progress in RStudio.

## Install and start

Install the source tarball in a normal bootstrap library. The command below
assumes `digest`, `filelock`, and `fs` are already available there; repository
installs also need `pak >= 0.11.2`. For a fresh installation, use the
[binary-aware bootstrap recipe](inst/ADMINISTRATION.md#2-install-the-bootstrap-package).

```r
install.packages("rcommons_0.1.0.9019.tar.gz", repos = NULL, type = "source")
```

Keep `rcommons` and its infrastructure dependencies accessible at R startup.
On a shared server, the administrator should install them into the installation's
site library. `pak >= 0.11.2` is needed for repository installations and is
optional for cache-only use. `type = "source"` above installs the distributed
pure-R rcommons tarball; it does not set the policy for analysis packages.

For a single user, install in a dedicated tools library and enable startup once:

```r
rcommons::setup_personal()
```

The writer preserves text outside its managed block and backs up an existing
profile. Changing any existing profile requires `overwrite = TRUE`; omit that
argument to require a new file. Review the generated block, then restart R.

### When RStudio does not appear to read the home profile

Run this in the affected RStudio session after installing this version:

```r
rcommons::startup_status()
```

It reports the home directory R is actually using, selector variables, candidate
files and precedence, whether the new managed block was observed, any recorded
failure, and the active project/library. An inferred filename is not proof that
R executed it. The name must be `.Rprofile` in `path.expand("~")`; a proposed
file called `Rprofile.test` is not automatically selected. With the filename
corrected, check `R_PROFILE_USER`, a `.Rprofile` in the startup working directory,
and whether the R session was actually restarted. Those can bypass a home
profile. See [R's startup rules](https://stat.ethz.ch/R-manual/R-devel/library/base/html/Startup.html).

The old generated block was silent outside a project. A configured session with
no active project can therefore have loaded correctly. New blocks print a short
interactive acknowledgement, including when no project is found; scripts remain
quiet. Set `options(rcommons.startup.quiet = TRUE)` before the managed block to
suppress the acknowledgement.

Installing the revised package does not rewrite an existing profile. Regenerate
its managed block with the intended configuration and `overwrite = TRUE` to get
the marker/message and the new platform-dependent repository default. The writer
backs up the original and preserves unrelated code. Keep existing cache/library
paths until a deliberate migration; an explicit directory called `state` remains
supported. Inspect conflicting old activation code instead of deleting it blindly.

The default strict startup policy exits R with status 1 if the generated block
cannot load or activate the configured environment, including interactive R.
Use `R --vanilla` to start a repair session that skips profiles. Direct calls to
`rcommons::startup()` report ordinary R errors and do not exit the process.

Create a project from compatible cached packages, excluding implicit site tools:

```r
rcommons::init("~/analysis/new-project")
```

An initially empty cache produces an empty project library. To start empty even
when the cache is populated, or to request a smaller starting set:

```r
rcommons::init("~/analysis/empty-project", packages = character())
rcommons::init("~/analysis/small-project", packages = c("ggplot2", "dplyr"))
```

`init()` and `install(mode = "cache")` select from the cache and do not download missing packages.
For the named-package example, populate the cache first or use `install()` after
an empty initialization. `init()` activates its project in interactive sessions;
use `activate = FALSE` when preparing a project without switching the current
session. Initialization now creates a normal `<project-name>.Rproj` file that can
be opened in RStudio; an existing `.Rproj` and its settings are preserved. The
small `.rcommons` file is a discovery marker for R sessions and scripts. Startup
also recognizes either file in an ancestor of the working directory. In interactive RStudio, activation requests a switch to the project's
single `.Rproj` through `rstudioapi`. Save work first because RStudio can
restart R. The new session reads its usual startup profile. Install
`rstudioapi` in the site library. Use `open = FALSE` to activate only the
library. Outside RStudio the working directory stays unchanged.

Interactive `install()` streams pak output and confirms the cache and project
library after commit. Use `verbose = FALSE` to silence these messages or
`options(rcommons.verbose = TRUE)` to enable them in scripts.

## Recovering after an installation failure

If pak fails during installation, rcommons checks completed packages left
in staging against the plan and tests whether they load. It retains validated
entries in the cache and reports their names. A failed import also allows
the other staged packages to be checked. The project stays on its previous
generation until the whole request succeeds.

```r
rcommons::cache_catalog(verify = TRUE)[, c("package", "version")]
rcommons::install("dplyr")
```

An incomplete cached root can be repaired by fetching missing dependencies.
Use `mode = "new"` to request a fresh plan even for cached roots. In auto
mode a rejected repository binary with incompatible build metadata gets
one source attempt at the same version. A source build needs a suitable
toolchain and an available source release.

Regenerate the managed profile when upgrading to see project, library and
cache paths on interactive startup. The single-file installer handles this.

## Install and update

Within an activated project:

```r
# Latest compatible cached build; use pak if the bare name is absent.
rcommons::install("ggplot2")

# Bypass the installed-package cache; still prefer a compatible binary.
rcommons::install("ggplot2", mode = "new")

# Deliberately build from source.
rcommons::install("ggplot2", type = "source")

# Preserve the exact remote request rather than replacing it with a cache name.
rcommons::install("owner/repository@commit-sha")

# Cache-only operation: fail if the requested packages are unavailable.
rcommons::install("ggplot2", mode = "cache")

# Select a version, or an exact build from this runtime.
rcommons::install("ggplot2", version = "4.0.5")
builds <- subset(rcommons::cache_catalog(), package == "ggplot2")
rcommons::install("ggplot2", hash = builds$hash[1], mode = "cache")

# Opt out of recursive dependency refresh for this operation.
rcommons::install("ggplot2", mode = "cache", dependencies = FALSE)
```

Repository installs default to `type = "auto", upgrade = FALSE`: compatible
binaries take priority even when a newer source version exists. Source is a
fallback where the repository has no suitable binary. Remote source trees and
source archives may require a build. `mode = "new"` bypasses only rcommons'
installed-package cache; it does not request a source build. An explicit
`upgrade = TRUE` on a pak installation chooses the newest-version policy, which
can select a newer source release.

If pak reports failed binary downloads, automatic mode retries the transaction
once with source overrides for those packages only. The selected versions stay
pinned. With the default public Posit Linux repository, rcommons tries the
Posit CRAN source endpoint, then cloud.r-project.org and its CRAN archive.
It checks names and versions before indexing the files in a temporary source
repository for pak. Custom repositories keep their original configuration.
Source builds require the matching archives and local build dependencies.
If recovery fails, the active project library stays unchanged.

With `repos = NULL`, configuration selects Posit Package Manager's portable
`manylinux_2_28` repository on Linux with glibc >= 2.28 and x86_64/aarch64 R.
Other or unidentified Linux platforms use CRAN with source fallback; Windows and
macOS use CRAN's native binaries. Selection is offline at startup. Explicit
repository URLs are preserved. Binary availability depends on the repository
and R/platform combination. See the [portable repository documentation](https://packagemanager.posit.co/__docs__/admin/serving-binaries.html).

The default `dependencies = TRUE` selects the latest compatible cached builds of
`Depends`, `Imports`, and `LinkingTo` dependencies recursively. The complete
proposed project library is validated before it is committed. Numeric package
versions are compared numerically; same-version builds have deterministic
selection rules. Use explicit versions or hashes when an analysis needs a
particular build.

`dependencies = FALSE` preserves dependency identities already in that project.
It does not waive dependency requirements: a missing or incompatible dependency
causes an error before the library changes. A required package version that
cannot be satisfied is reported rather than silently substituted.

Package mutations run in an isolated R process and commit a complete new library
generation. With the default strict policy, if the calling session has a changed
or removed package already loaded, the commit succeeds but the session keeps its
previous library paths. The function warns that a restart is needed and sets
`attr(result, "restart_required")` to `TRUE` on its returned result. Restart R to
activate the committed generation; the package operation does not need repeating.

## Inspect and preserve an environment

```r
rcommons::catalog()             # Current user's project packages and identities
rcommons::status()              # Current project diagnostics
rcommons::startup_status()      # Profile selection and observed startup state
rcommons::doctor()              # Configuration, links, and environment checks
rcommons::cache_catalog()       # Compatible published builds
rcommons::cache_verify()        # Check cached artifact integrity

rcommons::snapshot(file = "analysis-environment.rds")
```

Every committed generation keeps its internal records and exports `catalog.tsv`,
`dependencies.tsv`, and an exact `manifest.rds` into the project under
`library_catalogs/<user_key>/<runtime>/`. The user/runtime directory
keeps different users from overwriting one another's catalogs. To get the actual
paths, inspect `attr(rcommons::catalog(), "project_catalog")` and
`attr(rcommons::catalog(), "project_manifest")`.

If the project is read-only, a private library commit still succeeds with a
visible export warning. `doctor()` reports a missing/stale project catalog;
`rcommons::sync_catalog()` republishes it when project write access is restored.
Export uses locked, recoverable directory replacement, without promising one
atomic directory swap on every platform. The private generation is authoritative.
If the same user uses two private library roots for the same project/runtime,
the most recent export wins; `doctor()` identifies disagreement with the selected
private library.

### Day-to-day Git workflow

Open your project and keep working. Startup activates your private library
without comparing it with Git or asking you to reconcile differences.
Changing branches leaves that library alone. A successful library mutation
publishes your latest catalog. Use `sync_catalog()` to explicitly republish it.
Commit the TSVs when useful. The local manifest contains machine-specific
details. Check for previously tracked manifests before sharing a repository,
since ignore rules only affect untracked files.

Explicit `init()` sets up local Git and ignore rules unless you pass
`git = FALSE`. Existing repositories are reused. To create a private GitHub
remote, use `init(github = TRUE)` with an authenticated gh CLI. Nothing
automatically stages, commits, pulls or pushes.

```r
rcommons::clone("owner/project")  # for a fresh checkout
rcommons::catalogs()
rcommons::restore("shelby")
rcommons::restore("brad", ref = "HEAD~5")
rcommons::restore("new")                   # current packages from cache
rcommons::restore("new", upgrade = TRUE)   # allow repository updates
rcommons::scan_dependencies(full = TRUE)
rcommons::restore("minimal")               # replaces the package set
```

These are independent choices. Exact user restores require compatible cached
builds. Use `rebuild = TRUE` only when usable source references are available.
The prompt follows Git HEAD on the next console command, including switches
made in another terminal. Disable it with `git_prompt = FALSE` in commons_config.

Startup and successful library changes refresh
`library_catalogs/required_packages.tsv` from saved code. The scanner reads
changed files without executing them. Review the list before sharing.
Add dynamic dependencies to `required_packages.txt`, one package per line.
Run `scan_dependencies(full = TRUE)` before a release to include recent edits
and see any scan errors. Disable automatic scans with `scan_dependencies = FALSE`.

### Exact private snapshots

`snapshot()` refuses to record
the current generation while this session is still active on an older one; first
restart R or activate the current generation successfully. To reproduce a
manifest in another project using an accessible compatible cache:

```r
rcommons::init("~/analysis/reproduction", packages = character(), activate = FALSE)
rcommons::restore("analysis-environment.rds", project = "~/analysis/reproduction")
```

Exact restore requires the recorded content identities in the configured cache
and a matching runtime. It does not claim that a manifest alone can recreate
missing package artifacts, an operating system, or a compiler toolchain. Keep
cache backups and source provenance with important analyses.

`rollback()` republishes the preceding retained project generation as a new
current generation. It still needs the recorded cache artifacts:

```r
rcommons::rollback()
```

When a snapshot contains usable source references, `rebuild()` explicitly asks
pak to reconstruct its recorded package versions using the saved repositories.
This is useful when moving to a new R/runtime namespace. It creates new installed
content identities and needs
validation of the resulting analysis; imported packages without recoverable
source references cannot be rebuilt automatically.

```r
rcommons::init("~/analysis/rebuilt", packages = character(), activate = FALSE)
rcommons::rebuild("analysis-environment.rds", project = "~/analysis/rebuilt")
```

## Share the cache, keep user libraries separate

For a lab, a trusted publisher with read-only consumers is the simplest model.
Create a proposed site profile without embedding the administrator's home:

```r
rcommons::write_profile(
  "Rprofile.site.proposed",
  config = list(cache = "/srv/rcommons/cache", write_cache = FALSE)
)
```

The administrator reviews and incorporates the generated block into the active
`Rprofile.site`. Unspecified user and library paths are resolved for the user
running each R session. The profile content is also valid in a user profile.
Repositories can be specified in the same configuration list.

The publisher imports already installed packages using a writable configuration:

```r
publisher <- rcommons::commons_config(
  cache = "/srv/rcommons/cache", write_cache = "/srv/rcommons/cache"
)
rcommons::cache_import("/srv/rcommons/build-library", config = publisher)
```

`cache_import()` copies and fingerprints installed package contents. It does not
rewrite the source library. Group-writable caches are possible for mutually
trusted publishers, but filesystem owners and administrators can still replace
files; content hashes and read-only modes are not an access-control boundary.
See [administration and migration](inst/ADMINISTRATION.md) for permissions,
personal writable overlays, startup placement, cache retention, and upgrades.

## How project updates stay consistent

An operation prepares a complete new library generation, validates it, and then
publishes it from an isolated R worker. This keeps management dependencies from
preloading different package builds into the analysis session. Failed preparation
leaves the previous generation available.
Running sessions can retain their existing generation; a subsequent activation
selects the latest complete generation. The cache contains independent immutable
artifacts, so a user's package changes do not rewrite another user's linked
package files.

On Windows, automatic linking uses directory junctions; on Unix it uses symlinks.
An explicit `link_method = "copy"` configuration is available where links cannot
be used. For Windows installations with restrictive path-length settings, choose
short cache and library roots, such as `C:/rc/cache` and `C:/rc/user_project`.

### What the directories and locks mean

| Item | Purpose |
|---|---|
| `user_project/` | Default root for the separate libraries of each user and project. Explicit legacy `state` paths remain valid. |
| `R-4.5-x86_64-pc-linux-gnu-linux-rhel-9.6/` | Runtime directory with R major/minor, platform, operating system and optional toolchain tag. Existing hashed libraries remain usable in place. |
| `generations/` | Complete historical selections of package links and records for consistent publication, older running sessions, and rollback. Symlinks/junctions share installed bytes; explicit copy mode duplicates them. |
| `project.lock` | OS-backed lock serializing updates to one user's project library. This synchronization file does not record package versions. |
| `.publish.lock` | OS-backed lock serializing publication into a cache runtime. It prevents competing writers from publishing incomplete/conflicting content. |
| `library_catalogs/` | Project-local, per-user/runtime reproducibility records. A hidden catalog lock serializes export writers. |

Lock files may remain after the operating-system lock is released; their presence
does not mean a process still holds a lock. Do not remove them simply because
they exist. Existing libraries at the old default root or in a long runtime
directory are reused without silently starting a fresh environment or moving
user data. `startup_status()` reports an active legacy layout.

### Where downloads and package sources go

There are three storage layers. rcommons removes its temporary installation
library after import or an ordinary failure; completed installed artifacts remain
in the immutable rcommons cache. pak separately retains downloaded/built package
archives in its persistent user cache. Its temporary working downloads are a
separate directory. Inspect the actual pak cache with:

```r
pak::cache_summary()                 # Includes cachepath
pak::cache_list()
pak::cache_list(platform = "source")
```

Set `R_PKG_CACHE_DIR` before loading pak to choose another persistent cache base;
`cache_summary()` reports the resulting package-cache path. If
`PKG_PACKAGE_CACHE_DIR` is overridden instead, pak 0.11.2 installs there but its
inspection helpers can still report the default cache: inspect the explicit
override directory directly. rcommons does not automatically clear downloads. pak supplies explicit
cache deletion functions, documented in its [cache API](https://pak.r-lib.org/reference/cache.html)
and [configuration reference](https://pak.r-lib.org/reference/pak-config.html).
Installed package directories are not a pristine source archive; a binary
installation may never download source. Archive required source tarballs and
remote references separately for long-term reproducibility.

This isolation covers R packages. External tools, system libraries, Python
environments, and compiler configuration still need a lab-level update plan.

### Start with your lab's template

With a group template configured, use a new directory for each example.

```r
rcommons::init("~/workspace/new_study")
rcommons::init("~/workspace/study.data", kind = "package",
               template_args = list(title = "Study Data", news = TRUE))
rcommons::init("~/workspace/plain", template = NULL)
```

To try edits directly, pass `template = "~/workspace/lab-templates"`.
The template is applied once. Existing projects retain their files.
See `vignette("templates", package = "rcommons")` for customization and Git revisions.

## Optional function providers

Export a function with the signature `create(path, kind, ...)`. A user
passes it as `template = labTemplates::create` to `rcommons::init()`.
The example name is illustrative. The external package determines all
layout and content. There are no bundled templates.

* `path` is an existing empty staging directory with the requested basename.
  Write only below it. Use relative references inside generated files since
  the directory moves. Return normally for success or raise an error.
* For `kind = "project"`, a blaseRtemplates-style provider can put the
  dependency, configuration, initialization and Git scripts under `R/`.
* For `kind = "package"`, generate a valid `DESCRIPTION` whose `Package`
  matches the directory name and a `NAMESPACE`. The provider can place
  maintenance scripts under `inst/data-raw/`, create `R/data.R` and `data/`,
  and control author fields and roxygen through `template_args`. Include
  rules for `library_catalogs/` and `.rcommons` in `.Rbuildignore`.
* Supply at most one `.Rproj`. A custom `.gitignore` can coexist with the
  rules appended by rcommons. Leave Git initialization, startup, package
  installation, catalog creation and RStudio switching to rcommons.

The callback runs in the caller's R session. Use trusted code and avoid
global side effects. See `?rcommons::init` for reserved paths and failure
behavior. Opening or cloning a project never invokes a provider.

## Documentation and validation

- `vignette("getting-started", package = "rcommons")` runs a small local example
  showing recursive refresh, its opt-out, and exact restoration.
- [Administration](inst/ADMINISTRATION.md) explains deployment and migration.
- [CI instructions](inst/ci/README.md) explain installed-artifact verification,
  the native OS/R matrix, a Linux test using two real accounts, and the separate
  optional network tests on Linux, macOS, and Windows.

The packaged CI workflow is a runnable configuration, not a claim that hosted
jobs have already passed. Validate the supplied version on your actual lab
filesystem and RStudio deployment before moving active projects.

## Optional site library

Use a separate directory for each compatible R runtime. Install rcommons,
digest, filelock, fs, pak (>= 0.11.2) and any Git helpers there. Give ordinary
users read and traverse access. Enforce write restrictions with filesystem
permissions. Keep analysis packages in the project.

```r
cfg <- rcommons::commons_config(site_library = "/path/to/runtime/site-library")
rcommons::write_profile("Rprofile.proposed", config = cfg)
# After starting with that profile in a project
rcommons::startup_status()$pak_worker
```

The optional directory follows the active generation and precedes R's system
library. The default NULL keeps only the project and system libraries active.
Generated profiles honor RCOMMONS_BOOTSTRAP_LIBRARY first, then look for
rcommons in the configured site. Management workers prefer the site for
infrastructure. If pak is absent from worker libraries, they can use the
project copy. The diagnostic loads pak in a child only when requested.

Site membership alone adds nothing to a project manifest. Default initialization
skips site names as cache roots. Explicit requests and required dependencies
still enter the managed project so that snapshots can restore those versions.
Existing generations remain unchanged. Project copies can shadow site tools.

## 9018 cache consolidation

See the [administration guide](inst/ADMINISTRATION.md) for offline
`cache_consolidate()`, backups and per-user link repair. New cache entries
contain the named package and its .rcommons metadata. Keep full build
hashes in snapshots. Use `cache_verify()` for on-demand integrity checks.

## 9014 runtime indexes

After upgrading an existing cache, run `rcommons::cache_reindex(cache)`
once as its owner, passing the cache root. On OSC use
`rcommons::cache_reindex(rcommons::group_status()$shared_cache)`.
New caches are indexed on publication. See the administration guide for recovery,
shared and personal cache scope, and the explicit content audit.

## Group policies in 9016

Use `setup_group(root, cache_policy = "hybrid", publishers = "blas02")`
for personal installs by default and direct shared publication by the owner.
See [group setup](vignettes/setup-group.Rmd) for cache policies and permissions.
Inspect both caches with `cache_catalog(scope = "all")`, preview personal
promotion with `promote(dry_run = TRUE)` and enable optional stage timings
with `options(rcommons.timing = TRUE)`.

## Working inside a protected session

On PAS2413, opening interactive R outside a project takes you to your own
`~/workspace/baseproject`. The first start initializes it from the cache.
Use it for exploratory work. Open a named project for an analysis.
When RStudio's API is available and no project is open, rcommons requests
that RStudio open the fallback project. If the window still shows no
project, use **File → Open Project** to select its `.Rproj`.

The prompt shows the project and, when available, its Git branch, for
example `[ test8 | main ] >`. Check `getwd()` before deleting files.
Subdirectories are allowed. If you leave the active project with
`setwd()`, the guard returns to its root after the console task completes.
Use **Open Project** to switch, or call `rcommons::activate(path)` for an
initialized project in plain R. A new session is safest when package
versions differ.

**This guard cannot prevent deletion.** Code within one expression or
sourced script can change directory and delete files before the callback
runs. Paths containing `..`, absolute paths, terminals, and sessions
that bypass the managed startup profile remain outside its protection.
Use `rcommons::group_status()$guard_active` to check an interactive session.

See the administration guide for migration procedures.
