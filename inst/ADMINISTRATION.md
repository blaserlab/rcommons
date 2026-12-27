# Administering rcommons

This release provides one package-cache implementation with pak as the explicit
installation backend. It does not depend on renv, manage Python environments, or
provide Quarto integration. Begin with a test cache and copies of representative
projects before changing an existing lab environment.

## 1. Choose the storage and trust model

Every project has a library for each user, runtime, and normalized project path.
The project directory contains a normal `.Rproj` file, a small `.rcommons`
discovery marker, and exported reproducibility records. Library generations and
their internal records live under the user/project library root. A project key
includes its path, so two projects with the same basename do not share a library.
Moving a project to a different absolute path creates a different project identity;
restore its exported manifest at the new location.

Personal, group and site profiles resolve private paths under the home
directory of the user starting R. The library root is
`~/.rcommons/user_project`. Personal and hybrid installations use
`~/.rcommons/cache` for private builds. Personal templates live in
`~/.rcommons/templates`. Keep shared caches, group templates and managed
tools in their configured locations. R still reads its standard startup
files. The project-level `.rcommons` marker is a separate file.

Libraries and catalog exports use the full runtime name, for example
`R-4.5-x86_64-pc-linux-gnu-linux-rhel-9.6`. An optional runtime tag is
appended. An explicit `library_root` or `cache` overrides the default.
Global R and XDG directory variables no longer select these private paths.

**Updating a group installation.** Install the updated package in the
group tools library. For each supported R major/minor version, repeat the
original `setup_group()` call with the same root, publisher list, cache policy,
repositories, guard settings and template, adding `overwrite = TRUE`.
Review any custom edits before replacing generated files. Earlier group
profiles explicitly select `~/.rcommons/u_p`. Members can restart R after
the group configuration is regenerated. They do not need to join again.
Personal and site profiles with omitted paths pick up the defaults at restart.

No migration runs. The first start under a new root can initialize a
different package selection. Preserve the original catalog or snapshot
before opening a project if you need to reproduce its earlier environment.
A new generation can refresh the catalog exported in the project.

Public commands report progress by default, including in batch jobs.
Use `verbose = FALSE` on individual calls to suppress progress. Generated
startup code retains its brief interactive acknowledgement.

With a writable project, each successful generation exports `catalog.tsv`, `dependencies.tsv`, and
`manifest.rds` into `project/library_catalogs/<user_key>/<runtime>/`.
The catalog carries the generation and installed identities; the manifest
supports exact restore. Separate user/runtime directories avoid clobbering
another user's environment. They do not impose one shared environment on a team.
Publish a named snapshot when everyone should restore the same selection.

Installed package artifacts are shared separately. Configure cache roots in
search order. `write_cache` chooses the one root an operation may publish into;
`write_cache = FALSE` makes cache use read-only. A cache may be read-only for one
user and writable for an authorized publisher.

### Recommended: trusted publisher, read-only consumers

Create a cache owned by a service account or designated administrator. Give
consumers directory traversal and file-read access, but no write access to the
cache, its ancestors, or artifacts. On a typical Unix host, an administrator might
start with:

```sh
sudo install -d -o rpublisher -g rusers -m 0755 /opt/rcommons/cache
```

Replace account names and paths with those already provisioned at your site.
The package does not create accounts, change ownership, or grant permissions.
ACLs can restrict reads to the intended group when world-readable storage is
inappropriate. Verify traversal permissions on parent directories as well.

Use a site-wide read-only configuration for routine users:

```r
rcommons::setup_site("/opt/rcommons/cache")
```

The publisher uses an explicit configuration for import or installation:

```r
publisher <- list(
  cache = "/opt/rcommons/cache",
  write_cache = "/opt/rcommons/cache"
)
rcommons::cache_import("/opt/rcommons/build-library", config = publisher)
```

Build-library contents must be installed R packages for the current compatible
R/platform runtime, not source directories or tarballs. Import copies them; it
does not move or alter the build library. Only a completely published artifact
appears in cache queries.

### Pin Bioconductor for a specific R series

For an existing site, run `rcommons::setup_site(bioc_version = "3.24")`
under R 4.6 to generate a proposal from the installed site profile.
For a group, add `bioc_version = "3.24"` to your full `setup_group()`
call. Finish pending installs before changing
the pin. Deploy the reviewed profile and restart R. The configured pin
overrides an inherited `R_BIOC_VERSION` for that R series. Removing the
pin leaves external settings in effect on the next fresh start.

For scripts run with `Rscript --vanilla`, include `bioc_version = "3.24"`
in the full configuration list passed to `rcommons::install()`. A script
calling pak directly without the profile must supply its own environment.
No release is inferred from the contents of the shared cache. See the
site setup vignette for validation.

### Personal writable cache alongside a shared cache

Use a hybrid policy to let users install packages into their private cache
while retaining access to the shared cache. The administrator prepares a
profile with the following call and reviews it before deployment.

```r
rcommons::setup_site("/opt/rcommons/cache", cache_policy = "hybrid")
```

The profile resolves each user's private cache at startup. Use
`setup_personal()` for a standalone installation.

### Group-writable cache

A group of mutually trusted publishers can share write permission to a cache.
Provision group ownership, setgid inheritance, an appropriate umask or default
ACL, and access to the writer lock consistently. Validate these settings with two
actual accounts on the intended filesystem. Readers do not need the writer lock.

The package marks published artifacts read-only and serializes publication. An
owner, a sufficiently privileged administrator, or a writer with permission to
replace containing directories can still change them. Do not put untrusted
writers into a cache that other users execute code from. Prefer a single trusted
publishing account if different writers' ownership/ACLs would make later work
unreliable.

## 2. Install the bootstrap package

Install `rcommons`, `digest`, `filelock`, and `fs` into a library R can see before
project activation. Install `pak >= 0.11.2` there as well if users will fetch packages.
For a site profile, this should be an administrator-managed site library, not
one administrator's private user library. For example:

```sh
R CMD INSTALL --library=/usr/local/lib/R/site-library rcommons_0.1.0.9038.tar.gz
```

Install dependencies first and use the actual site-library location reported by
your R installation. On a workstation, a normal user library is sufficient.
Keep this bootstrap library stable during running R sessions.

For a new single-user pilot, the following installs dependencies with binary
preference. Run it in `R --vanilla`; for a site installation, replace `bootstrap`
with the actual administrator-managed site-library path. The pak installer URL
is its [official prebuilt distribution](https://pak.r-lib.org/reference/install.html).

```r
bootstrap <- path.expand("~/.rcommons/tools/pilot")
dir.create(bootstrap, recursive = TRUE, showWarnings = FALSE)
.libPaths(c(bootstrap, .libPaths()))
install.packages("pak", lib = bootstrap, repos = sprintf(
  "https://r-lib.github.io/p/pak/stable/%s/%s/%s",
  .Platform$pkgType, R.Version()$os, R.Version()$arch
))
stopifnot(utils::packageVersion("pak", lib.loc = bootstrap) >= "0.11.2")

libc <- if (identical(unname(Sys.info()[["sysname"]]), "Linux"))
  tryCatch(suppressWarnings(system2("getconf", "GNU_LIBC_VERSION",
    stdout = TRUE, stderr = FALSE)), error = function(e) character()) else character()
portable <- identical(unname(Sys.info()[["sysname"]]), "Linux") &&
  R.version$arch %in% c("x86_64", "aarch64", "arm64") &&
  length(libc) == 1L && grepl("^glibc [0-9]+[.][0-9]+$", libc)
if (portable) portable <- package_version(sub("^glibc ", "", libc)) >= "2.28"
options(repos = c(CRAN = if (portable)
  "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest"
  else "https://cloud.r-project.org"), pkg.sysreqs = FALSE)

request <- tempfile("rcommons-bootstrap-request-")
dir.create(request)
write.dcf(data.frame(
  Package = "rcommonsBootstrapRequest", Version = "1.0.0",
  Title = "Bootstrap dependency request",
  Description = "Temporary package dependency request for rcommons.",
  License = "MIT", Imports = "digest, filelock, fs"
), file.path(request, "DESCRIPTION"))
pak::pkg_install(paste0("deps::", request), lib = bootstrap,
                 dependencies = NA, upgrade = FALSE)
unlink(request, recursive = TRUE)  # Only this newly created temporary request
install.packages("/path/to/rcommons_0.1.0.9038.tar.gz",
                 lib = bootstrap, repos = NULL, type = "source")
stopifnot("quick-start" %in% vignette(package = "rcommons", lib.loc = bootstrap)$results[, "Item"])
```

The temporary dependency request keeps pak's binary preference for the bootstrap
dependencies, including when a newer source release exists; the request package
itself is not installed. The source-format rcommons archive contains pure R code.
This does not configure analysis packages to build from source. If a compatible
binary is unavailable, source fallback can still need provisioned system tools.

If that library is not in R's ordinary startup search path, set the
`RCOMMONS_BOOTSTRAP_LIBRARY` environment variable to its absolute path before
starting R. The profile uses this explicitly configured location to find
`rcommons`. It must be readable by every intended user and contain the required
infrastructure dependencies.

The bootstrap library supports rcommons' own management code. Activation limits
the analysis search path to the selected project library and R's own library;
it does not append arbitrary user or site packages as a fallback for missing
project dependencies.

## 3. Install one startup block at user or site scope

Choose the setup function for the installation. Review a site proposal
before merging it into Rprofile.site. For group membership use the supplied
bootstrap script. Personal setup preserves surrounding text and backs up
the old profile when replacing an existing file.

```r
# Personal installation
rcommons::setup_personal(overwrite = TRUE)

# Site administrator
rcommons::setup_site("/opt/rcommons/cache")
```

With the default `strict = TRUE`, a failure inside the generated block prints a
diagnostic and exits R with status 1, including interactive startup. This prevents
an analysis from continuing under an unintended library after startup fails.
Start `R --vanilla` to bypass profiles and repair the configuration or project
library.

With `strict = FALSE`, a generated-profile failure instead records the diagnostic
in `getOption("rcommons.startup_error")`, clears the active-project setting,
restricts library paths to R's own `.Library`, and warns. Later startup code can
still change those paths. Non-strict mode also permits explicit activation with
already-loaded conflicting namespaces after a warning; it gives up the default
guarantee that an incompatible active session retains its previous library.

For a site deployment, combine the reviewed block with the actual active
`Rprofile.site` selected by the R installation or its `R_PROFILE` environment
variable. Confirm the path with your server configuration rather than assuming
that every installed R version shares one file. On a shared server, avoid
installing both a user and a site block with conflicting policies.

In the actual RStudio session, run `path.expand("~")` to identify R's home
directory, and use the exact filename `.Rprofile` there. `Rprofile.test` is only a
proposed filename unless selected explicitly. A set `R_PROFILE_USER` overrides
the usual search, even if its path is missing. With that variable unset, R looks
in the startup working directory before the home directory; an existing project
`.Rprofile` can therefore bypass the home file. The selectors can come from
`.Renviron` or the session launcher. A site profile executes earlier and can
itself be changed by later user-profile code. See
[R's startup documentation](https://stat.ethz.ch/R-manual/R-devel/library/base/html/Startup.html).

After installing this version, `rcommons::startup_status()` reports these paths
and selectors, file availability, any recorded startup error, actual library
paths, and the active project. Candidate selection is explicitly an inference;
it is not a claim that R executed the candidate. New generated blocks record
their execution separately in `rcommons.profile_loaded`/`rcommons.profile_state`
options. Older blocks have no such marker. Inspect their `rcommons.config`
option as well as the new diagnostic.

Installing a tarball does not regenerate a previously deployed startup file.
Repeat the original setup call with `overwrite = TRUE` to replace
only the managed block, keeping its automatic backup. Preserve intended legacy
cache/library roots. To adopt platform-specific binary repositories, use a new
configuration with `repos = NULL`; an old explicitly saved CRAN URL stays fixed.
Restart the R session to test the new block; resuming an existing session does not
establish that startup was run again.

During migration, make one environment manager responsible for activation and
review old startup code that changes `.libPaths()`. Explicitly disabled startup,
such as `Rscript --vanilla`, bypasses profiles by design. For batch jobs, start Rscript from the project directory with profiles enabled.

Outside a marked project or a directory with an `.Rproj` ancestor, startup sets
the configured repositories without creating a project library. In a recognized
project, it activates this user's current library. With `auto_init = TRUE`, a
user opening the project for the first time starts from the compatible cache
without contacting package repositories. Set `auto_init = FALSE` for a policy
requiring deliberate initialization.

The old generated profile was silent in the no-project case. New blocks announce
successful interactive activation or that configuration is loaded without an
active project. `options(rcommons.startup.quiet = TRUE)` placed before the managed
block suppresses the acknowledgement. Automatic startup stays quiet in scripts. Explicit commands default to verbose output.

## 4. Understand new projects and update behavior

`init()` creates a standard `<project-name>.Rproj` file if no RStudio project
file is present, and leaves an existing project's settings unchanged. Open this
file in RStudio. The `.rcommons` file supplies generic project discovery for R
and scripts; it is not a package catalog or executable startup script. The
function does not change the working directory and never writes `.Rprofile`.

`init(project, packages = NULL)` starts with the latest compatible cached builds
for all cached package names. It does not mean the latest releases on the
internet. The empty-cache result is a valid empty library.

`init(project, packages = character())` creates an empty library deliberately.
`init(project, packages = c("pkgA", "pkgB"))` resolves those cached packages and
their required dependencies. A missing cache entry causes an error rather than
a startup download. Explicit `install()` is the network-capable operation.

Opening an initialized project preserves its current generation. For an update,
`install()` refreshes the requested packages and their full recursive
required dependency closure by default. `dependencies = FALSE` preserves the
dependency builds already selected for this project, provided the complete
result remains valid. It does not permit broken dependencies.

Package versions are ordered numerically. Same-version builds are distinguished
by their content hash and selected deterministically. For a manuscript or another
fixed analysis, use an exported exact snapshot rather than relying on a changing
"latest" selection.

User libraries are independent even when users share a project directory. The
project's automatic per-user manifest is not a shared consensus lockfile. If the
team needs one common environment, publish an explicit snapshot with the analysis
and have each user restore it.

### Binary preference and explicit sources

`install()` defaults to `type = "auto", upgrade = FALSE`. When it needs pak,
it prefers compatible binaries, including over a newer source version. Source
is a fallback where no suitable binary is available. Explicit source repositories,
Git remotes, local source trees, and source tarballs may require compilation.
`mode = "new"` bypasses only the rcommons installed cache. Use `type = "source"`
to deliberately build from source; use `mode = "new", upgrade = TRUE` only
when the newest-version policy should take priority over binary preference.

`repos = NULL` selects the portable manylinux_2_28 CRAN repository on supported
Linux systems with glibc >= 2.28 and x86_64/aarch64 R. Unsupported/unknown Linux
systems use standard CRAN with source fallback. Windows and macOS use CRAN's
native repositories. This detection is offline, and explicit repository vectors
are kept unchanged. pak >= 0.11.2 is required for this installation path. See
[Posit's binary compatibility documentation](https://packagemanager.posit.co/__docs__/admin/serving-binaries.html).

### External installations in a project library

An installer using the first entry of `.libPaths()` can add a directory
or replace a link in a committed project library. Activation reports those
changes even with a quiet site profile. The check runs at activation and
before managed generation changes. It does not intercept R functions or
poll the library after every console command. Detection never publishes
anything. Copy-mode activation compares DESCRIPTION files. Adoption and
the final generation check compare full content hashes for managed copies.

1. Finish other installations and review `rcommons::adopt(dry_run = TRUE)`.
   The preview covers the current user's project and runtime. It includes
   every external package, including dependencies. Review replacements
   carefully, particularly when the destination is the group cache.
2. Run `rcommons::adopt()` to adopt the current set. This checks installed
   metadata, runtime compatibility and the combined dependency graph before
   publishing new builds. Identical cached builds keep their original
   provenance. With read-only access every build must already be cached.
3. Check `rcommons::catalog()` and restart R if a loaded namespace prevents
   activation. A successful switch preserves the previous generation.

To reject all changes, review `rcommons::discard(dry_run = TRUE)` and run
`rcommons::discard()`. This verifies the exact builds recorded in the current
manifest, including their content hashes, and creates a clean generation.
The selection can be restored with read-only cache access. No external
packages enter the cache. The earlier library stays on disk. Restart R if
discarded packages were loaded. Use `rollback()` only when you intend to
return to a different managed selection.

Foreign links, incomplete installs and lock directories require inspection.
The physical `_cache` working directory is skipped. Use `doctor()` to
investigate a damaged library. If an external install occurred during a
pending managed install, review both before choosing which work to retain.
To retain the external installation, explicitly abandon the pending install
with `cache_resume(discard = TRUE)` before adopting. This discards unpublished
pending files. A failed commit may leave validated cache artifacts available
for retry. Other installers do not honor rcommons locks, so keep them idle
throughout adoption.

### Source downloads and installed caches

For `install()`, pak writes into `generations/.pending/next/library` under the
current user's project and runtime. Keep room there for unpacked packages.
On Unix, a GitHub revision can use the same dependency cache as a bare
package request. In verbose output, `Matching cached dependencies available
to pak: N` counts the builds offered through a temporary secondary library.
pak may still install a replacement. Check the final per-package report
for `reused from cache`. Upgrades, source-only installs and explicit
package version or hash pins bypass the secondary library.

Starting in 0.1.0.9030, existing imports are eligible without a cache
reindex or reimport. For a repository dependency, rcommons matches the
package name and exact planned version in the active runtime's cache.
The catalog keeps the original `source` field, including `repository:RSPM::`,
`installed::` and URL entries. A URL in this field describes the cached
build. A URL required by the current installation plan still directs pak
to that source. If several builds match, the current project's build is
preferred. A matching version alone does not establish identical contents.
Use an exact cache hash when a specific build is required.

Starting in 0.1.0.9031, GitHub dependencies can also be linked into the
secondary library. rcommons compares pak's resolved commit with `RemoteSha`
in the cached package's `DESCRIPTION`, along with the package, version,
GitHub host, owner, repository and subdirectory. A branch name, abbreviated
commit or cache content hash alone cannot identify a GitHub checkout.
Missing metadata leaves the dependency for pak to install. Existing builds
with complete metadata need no reimport. The directly requested GitHub
package still goes through pak, which may contact GitHub to resolve refs.

Once pak succeeds, rcommons saves the plan privately before validation.
It moves pak's `_cache` working directory outside the pending library and
removes it during cleanup. Other unexpected entries block publication and
are reported by name. After validation, rcommons publishes builds under
the configured cache policy, then replaces package directories with links.
The pending generation becomes active only after validation and commit.

If caching stops, reopen the same project and run `rcommons::cache_resume()`.
A separate install lock serializes writers to this working library. A newer
committed generation prevents a stale resume. To abandon pending work, use
`rcommons::cache_resume(discard = TRUE)`. This keeps published builds and
committed generations. If the worker stopped before it recorded pak success,
discard the incomplete work and repeat the original installation.

rcommons does not keep a second pristine source archive beside every installed
package, and a binary install may download no source.

pak separately uses a persistent cache for downloaded/built archives and a temporary
download working area. `pak::cache_summary()` reports the persistent `cachepath`;
`pak::cache_list()` lists its files and `pak::cache_list(platform = "source")`
filters source archives when using the default cache settings. Set `R_PKG_CACHE_DIR`
before loading pak to choose another persistent cache base; the summary reports
its resulting package-cache directory. `PKG_PACKAGE_CACHE_DIR` can override the
installation cache directly, but pak 0.11.2's inspection helpers can still report
the default pkgcache location; inspect that explicit override directory directly.
Environment settings propagate into rcommons workers.
The `PKG_CACHE_DIR` temporary working area is a different setting. The package
does not clear the persistent cache automatically. pak provides explicit
`cache_delete()` filters and `cache_clean()` if an administrator chooses to remove
downloads; those do not delete rcommons' installed cache. See the
[pak cache API](https://pak.r-lib.org/reference/cache.html) and
[pak configuration reference](https://pak.r-lib.org/reference/pak-config.html).

Archive important source tarballs and remote commits deliberately, alongside
installed-cache backups. A working download cache is not a retention guarantee.

## 5. Publication, recovery, and long-running sessions

Each cache artifact has installed package contents, identity/provenance metadata,
required dependency metadata, and a completion marker. Shared catalogs are derived
from these complete immutable records rather than one mutable central TSV.

Project mutations run in isolated R workers. This avoids preloading management
dependencies into the analysis process before it selects its project builds.
They prepare a complete new generation containing the library, catalog,
manifest, repository configuration, and dependency table, then publish that
generation. A failure
before publication does not replace the previous complete generation. Readers
ignore unfinished staging directories. Per-project locks serialize concurrent
mutations, and a changed generation is detected before a stale plan commits.

Generations preserve package selection and metadata. Their symlink/junction
libraries share package bytes in the installed cache; explicit copy mode requires
extra storage for each generation. Retain generations needed by running sessions,
rollback, or snapshots; automatic garbage collection is not implemented.

Project-local catalog exports follow private generation commits. If the project
cannot be written, the valid private update remains committed and the operation
warns that its export is stale or missing. `doctor()` includes a `project-catalog`
check. After restoring project write access, run `rcommons::sync_catalog()` to
export the current user's records. For shared working directories, provide each
user write access to their own catalog subdirectory and normal read access to
records they need to inspect. A hidden per-user/runtime catalog lock serializes
concurrent export writers.

Exports use locked, recoverable directory replacement. They do not promise a
single atomic directory swap on every supported platform; the committed private
generation remains authoritative. Two independent private roots used by the same
user for the same project/runtime share one export destination. The last export
wins, and `doctor()` flags a mismatch with the currently selected private root.
Use a deliberate named snapshot when preserving several such environments.

Existing sessions can continue using their previous generation. After a commit,
an active calling session attempts to activate the new generation. Under the
default strict policy, changed or removed packages that are already loaded cause
a warning and `attr(result, "restart_required") = TRUE`. The new generation is
committed, but the calling session retains its old library paths until restart;
do not repeat the package operation just because activation needed a restart.
The next fresh activation selects the newest complete generation.

`snapshot()` refuses to record the current project while the calling session is
still active on an older generation. Restart R, or activate successfully when
there is no loaded-package conflict, before taking the snapshot. `doctor()` also
reports a stale active generation.

Routine operations use metadata and link checks. The historical configuration
flag `verify` is accepted but no longer triggers full audits. For explicit
checks use `cache_verify(packages = c("tibble", "dplyr"))`, `doctor(verify = TRUE)`
or `snapshot(verify = TRUE)`. Admission and new copies retain content checks.
## Consolidate a 9017 cache in place

Version 9018 uses one installed directory named after the package and a
sibling `.rcommons` metadata directory. For example, Rcpp 1.1.2 can live at
`Rcpp/1.1.2/effacef3c0e2/Rcpp` beneath the runtime. The additional
`package` alias is retired. Older caches must already have named payloads.
For an unmigrated 9012 directory, complete the old migration using 9017
before upgrading. The former migration API has been removed.

**On PAS2413**, use the supplied `upgrade_osc_9018.R` from a terminal
with the same R as Ascend RStudio. Start with `preview`, then pause jobs
and sessions and run `apply`. The utility backs up this runtime, the owner’s
private state and group tools, retains the existing enforced profile and
consolidates the shared and owner’s personal caches separately. Give
existing members the supplied `repair_user_9018.R` utility. Each runs it
under their own account before reopening projects.

For other Unix installations, use the following procedure for a single-owner
cache. Back up the cache, project metadata and private libraries first.
Stop readers and writers. Run in a clean process with the same configuration
as the owner. This example shows the PAS2413 paths for reference.

```r
shared <- "/fs/ess/PAS2413/rcommons/cache"
cfg <- list(cache = shared)
plan <- rcommons::cache_consolidate(shared, config = cfg)
table(moved = plan$from != plan$to, alias = plan$remove_alias)
sum(plan$links)
rcommons::cache_consolidate(shared, dry_run = FALSE, config = cfg)
```

Consolidation checks metadata, resolves collisions, retargets links and
manifests in all committed generations under this user's library root,
then renames directories, removes validated aliases and refreshes the
runtime index. Some links briefly point at future paths. Keep everyone
offline until finished. After interruption, resume using the same paths.
Portable TSVs and snapshots retain full identities. Immutable build
records can contain historical paths. Readers derive paths from the current
location. Matching writable project manifests are refreshed. Use
`sync_catalog()` for stale exports after reviewing the project's selection.

Other users and additional private library roots need a separate pass with
their own configuration. After the owner finishes, run the following in
a clean process for each affected private library root.

```r
rcommons::cache_consolidate(shared, config = cfg, relink_only = TRUE)
rcommons::cache_consolidate(shared, config = cfg, relink_only = TRUE,
                            dry_run = FALSE)
```

This pass leaves the shared cache untouched. Check any unmanaged links
or hard-coded absolute paths separately. Existing project directory names
remain unchanged. There is no need to reinstall packages.


Use `catalog()`, `status()`, and `doctor()` to inspect a project, and
`cache_verify()` to check cached content. Project snapshots can restore an earlier
recorded set of artifacts. Keep the exact artifacts while that snapshot or a
running session may need them.

The implementation uses operating-system file locks. Process termination releases
the lock, but its lock file may remain. `project.lock` serializes a user's project
mutations; `.publish.lock` serializes cache publication. These are synchronization
files, not package-version lockfiles. Do not delete a lock file just because it
exists: another process may hold it or have it open. Investigate the owning
process or an actual timeout instead.

## 6. Migrate a blaseRtemplates library

Migrate one representative project first, using a new cache and user/project root. Keep
the original project library, its cache, and existing startup files intact while
validating the replacement.

1. Record the old project's package catalog, R version, operating system, and
   source provenance. Stop package updates for that project while copying its
   installed state.
2. Export a list of the old library's installed packages. Import the **project
   library** or selected known builds into the new cache; do not seed migration
   by blindly choosing latest versions from the entire old group cache.
3. Use `migrate_library()` to create a project from an installed source library,
   or import it and choose exact recorded builds. Inspect the returned catalog
   and diagnose dependencies before activating.
4. Run the analysis in a fresh session under the new profile. Compare package
   identities and a small set of meaningful scientific results, then export a
   snapshot of the validated new environment.
5. Move the remaining projects in batches. Retain old cache artifacts and
   generations until their references and active sessions are accounted for.

An installed package imported into the new cache receives the rcommons content
hash; an old blaseRtemplates hash is not treated as the new identity. Import
preserves the installed files and records their provenance. A package with
missing or incompatible installed metadata is rejected rather than being
silently assigned a compatible runtime.

### Update the tools installation

Run `rcommons::update_rcommons()` in the intended installation, then restart
R. For a local checkout use `rcommons::update_rcommons("~/workspace/rcommons")`.
The default requires Git and access to GitHub. Both routes require installed
tools dependencies and write access to the library. In a shared installation
coordinate the update with users and restart their sessions. Repeat for each R
runtime. Package cache publication permissions are independent.

For the first upgrade from an older version, use the original installation
procedure to install the new build into the tools library. Existing managed
profiles continue to work. On activation each older project with its own copy
of rcommons receives a new generation that omits that package. Other packages
retain their exact cache identities. Previous generations remain available.
If a required cache artifact is missing, restore it before retrying.

### Install from a checkout or upgrade from before 0.1.0.9038

An older updater installs the source directory directly and skips the
vignette build. For the first upgrade, start `R --vanilla` in the checkout
as the tools owner with the intended R executable. Use the existing tools
library for that runtime. The commands below assume its runtime dependencies
are already installed. On a shared server, use the same protected parent
directory and umask as for the tools library.

```r
lib <- file.path("/opt/rcommons/tools", paste0("R-", getRversion()[1, 1:2]))
stopifnot(dir.exists(lib))
build <- paste0(lib, "-build")
dir.create(build, showWarnings = FALSE, mode = "2750")
install.packages(c("knitr", "rmarkdown"), lib = build,
                 repos = "https://cloud.r-project.org")
source("inst/bootstrap/install.R")
install_rcommons(lib)
vignette(package = "rcommons", lib.loc = lib)
```

Keep Pandoc on PATH or set `RSTUDIO_PANDOC` to its directory. The build
library is used only during rendering. Do not add it to startup profiles.
For an offline host, install an archive previously built with `R CMD build`
as in section 2. To omit the guides, skip installing the rendering packages
and use `install_rcommons(lib, build_vignettes = FALSE)` or
`rcommons::update_rcommons(build_vignettes = FALSE)`. This can replace
a previous installation that included guides.

For OSC, run `source("inst/osc/install_group.R")` from the checkout in
a clean R session. The script also supports running from a directory with
one built archive when sourced by absolute path. Set the environment
variable `RCOMMONS_BUILD_VIGNETTES=FALSE` to skip rendering and the guide
check. Use the updater for an existing group installation.

## 7. Update R and the operating environment

Keep R/platform/runtime namespaces separate. Use `runtime_tag` to distinguish
lab builds that share the same R/platform label but differ in system-library or
toolchain assumptions, for example a new operating-system image or BLAS build:

```r
next_stack <- list(runtime_tag = "lab-2027-stack-a")
```

Carry the same tag consistently into the startup configuration. It is an
administrative namespace, not automatic verification of every shared library.
For a new R major/minor version or incompatible platform, build/import compatible
packages into the new runtime namespace. Do not relabel old compiled binaries to
avoid compatibility checks.

Exact `restore()` fails for a foreign runtime or unavailable content identity. It
does not automatically rebuild from package source. When the manifest includes
usable source references, `rebuild()` is the explicit source/version
reconstruction operation:

```r
target <- "/srv/analyses/rebuilt-project"
rcommons::init(target, packages = character(), config = next_stack,
               activate = FALSE)
rcommons::rebuild("validated-environment.rds", project = target,
                  config = next_stack)
```

The new installed contents receive new identities. The function checks requested
package versions and reuses repository configuration saved in the manifest, but
the resulting environment still needs scientific and
runtime validation. It rejects records with insufficient source information;
importing an old installed library alone does not recover its original sources.
For pak installations, provenance is captured for dependencies as well as direct
requests. Available custom repository source-tarball URLs are retained; otherwise
versioned standard-repository references use the saved repository configuration.
Resolved GitHub commits retain their full SHA and actual package name. A bare
package request from a custom repository is not automatically labeled as CRAN.
The pak worker does not install operating-system packages automatically. An
administrator must provision needed compilers and system dependencies in the
target runtime before reconstruction.

Archive source tarballs or reliable remote references as well as installed cache
artifacts for important work. Record external tools and system versions; a
container or system-image snapshot can preserve those layers when required.

### Windows paths and links

Automatic linking uses directory junctions on Windows and symlinks on Unix.
Failure to create the configured link type causes an error; the package does not
silently consume extra disk space by switching to copies. Where links are
unsuitable, explicitly use `link_method = "copy"` and allow enough storage for
each project generation. Test junction creation and deletion on the actual
Windows filesystem, especially for network shares.

The cache and library layouts include runtime, package, project, and content
identifiers. Choose short roots, for example `C:/rc/cache` and `C:/rc/user_project`,
when Windows path-length limits are restrictive. The native Windows CI job also
uses a short temporary root for fixture builds; a Linux test cannot establish
Windows behavior.

## 8. Retention and validation

Cache cleanup is an administrative operation in this release. There is no
automatic cross-user garbage collector. A package may be referenced by another
user, an exported snapshot, or an older still-running generation. Do not delete
it merely because your current catalog does not use it. Back up the immutable
cache and per-user manifests, and inventory references before removing old state.

The supplied CI checks native Linux, macOS, and Windows, Linux R release/oldrel/
devel, the pinned R 4.5.2 lab baseline, minimum R 4.1.3, installed-package code
identity in child processes, compiled
fixtures, concurrent operations, and a two-account Linux permission scenario.
The optional pak job is a separate Linux/macOS/Windows matrix because it requires
live repositories. Shipping
these checks does not establish that a hosted run has occurred.

Before production deployment, run the same checks on the actual lab storage and
test two real lab accounts, interactive RStudio startup, batch jobs, permission
failures, a process interrupted during publication, and recovery with the cache
temporarily unavailable. Network filesystems and local Windows junction behavior
need validation in the environment where they will be used.

## Optional site library

Use a separate directory for each compatible R runtime. Install rcommons,
digest, filelock, fs, pak (>= 0.11.2) and any Git helpers there. Give ordinary
users read and traverse access. Enforce write restrictions with filesystem
permissions. Keep analysis packages in the project.

```r
# Start R with the intended tools library first on the search path.
rcommons::setup_site("/opt/rcommons/cache", path = "Rprofile.proposed")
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

## Upgrade a 9013 group cache to 9014

Pause cache writers and close sessions using the shared tools before replacing
rcommons. Install the 9014 archive in the same tools library. Start a fresh R
session with the group configuration. As the publisher, run this once on OSC
for each runtime that has existing packages.

```r
status <- rcommons::group_status()
stopifnot(status$active, status$publisher_access)
built <- rcommons::cache_reindex(status$shared_cache, verbose = TRUE)
nrow(built)
```

The default write cache in group mode is personal. Pass the shared path
explicitly as above. Users with an existing personal cache can run
`rcommons::cache_reindex()` once for their own runtime. Empty personal caches
need no setup. Existing projects keep their generations. No package moves,
reinstalls or relinking are required.

Each runtime's hidden `.rcommons/CURRENT` file names a generation containing
`packages.tsv` and `dependencies.tsv` and the two file checksums. Relative
targets allow a cache to move. Imports, installations and transfers update
the destination index under the publication lock. Readers combine caches in
priority order and select the latest compatible builds for new projects.
An existing project uses its saved manifest during activation.

Missing or interrupted indexes fall back to scanning artifact metadata.
After manual changes or writes with older rcommons versions, rebuild before
relying on the index. Avoid mixing writer versions. For a full check of
installed bytes, request `rcommons::cache_verify()` separately.

## Interactive project guard on OSC

The 9018 upgrade preserves the PAS2413 group profile, publisher settings
and repositories. Existing members keep their startup configuration.
When configuring manually, supply any custom repository URLs as `repos`.

```r
root <- "/fs/ess/PAS2413/rcommons"
rcommons::setup_group(
  root, cache_policy = "hybrid", publishers = "blas02",
  project_guard = "enforce", base_project = "~/.rcommons/baseproject",
  protected_paths = file.path(dirname(root), c("data/raw", "refdata")),
  overwrite = TRUE
)
```

Keep these guard arguments whenever regenerating the policy. The package
default is `"off"`. Set `"warn"` for a warning without redirection, or
`"enforce"` to redirect. Each member resolves the tilde at startup. The first interactive start
outside a project creates `~/.rcommons/baseproject` using the indexed cache.
This directory and its working subdirectories are available to the fallback
project. Other project roots inside `~/.rcommons` remain protected, as do
caches, tools and paths you explicitly protect. An explicit `base_project`
outside private state still works. To adopt the new default, regenerate
existing profiles with your previous settings and omit `base_project`.
Restart R. Existing projects are left in place.
An unrelated nonempty fallback directory stops startup for review.
Use a clean R session with `--vanilla` for repair.

Enforcement excludes the filesystem root, home, the workspace root,
the base project's parent, private state, caches, tools, the group
installation, and configured trees. Parents of protected trees cannot
serve as project roots either. The workspace and home can contain projects.
Existing symlinks are resolved. Explicit `init()` and `clone()` destination
checks also apply in batch. Noninteractive startup makes no directory
changes and installs no callback. Scheduled jobs and renders should set
their project explicitly if necessary.

Check `rcommons::group_status()` for `project_guard`, `guard_active`,
`base_project` and `protected_paths`. A project-local `.Rprofile` can
supersede the home profile. Source the group loader in that profile if
needed. A terminal, absolute path, parent-relative path, or a command
executed in the same expression as a directory change can still modify
files outside a project. Maintain independent backups and restrict write
access to irreplaceable data.

### Short cache and library paths

New package directories start with 12 hex digits under package/version.
New project library names use 10 digits after the project label. A collision
extends the identifier. Indexed paths preserve the actual directory name.
Full SHA-256 values remain in the metadata, exported catalogs and snapshots.
The older 64- and 32-digit directories continue to work. Avoid running
older writers after a short directory has been created.

Leave live directories in place. For an optional side-by-side copy to a
separate, existing cache root with no namespace for this runtime, use

```r
rcommons::cache_compact(from, to)                  # preview
rcommons::cache_compact(from, to, dry_run = FALSE) # audit and copy
```

Allow space for a second copy. This operation leaves the configured roots,
project libraries and old links alone. Resume partial copies with
`cache_transfer(from, to, verify = TRUE)`. Retain every root still referenced
by a generation. The PAS2413 upgrade uses in-place consolidation instead.

## Group publication policies introduced in 9016

Choose a policy as the owner. Hybrid is the default. Each user still has a
private project library and immutable generations, independent of cache policy.

| Policy | Reads | Destination for new builds |
|:--|:--|:--|
| `hybrid` | Shared first, then personal | Personal |
| `shared` | Shared | Shared, directly during installation |
| `readonly` | Shared | None |

For PAS2413, this configuration gives blas02 automatic publication and
keeps hybrid behavior for students. Configure the group once as the owner
with the matching R module. Preserve any custom repository URLs using
`repos`. Restart sessions after replacing the configuration.

```r
root <- "/fs/ess/PAS2413/rcommons"
rcommons::setup_group(root, cache_policy = "hybrid",
                      publishers = "blas02", project_guard = "enforce",
                      protected_paths = file.path(dirname(root), c("data/raw","refdata")),
                      overwrite = TRUE)
```

The login override uses the operating system account. The `publishers`
argument selects a policy. Actual access depends on filesystem permissions.
A shared writer with insufficient access receives an error. With the default
hybrid policy, omit publishers to keep the owner's new builds private too.
Use `cache_policy = "readonly"` with an optional publisher list to keep all
other users on a curated cache.

To let **every member** publish automatically, first pause all writers.
Every member with write access must be trusted to supply executable R code
to all users, including the owner. The optional OSC utility
`inst/osc/enable_shared_writers.sh` targets the existing PAS2413 Ascend
R 4.6 runtime. Inspect its preview, then use `--apply` as the original
cache owner. It enables group writes on the runtime infrastructure,
including the lock and index. It leaves the hash payloads, cache root,
configuration, tools and home directories alone. Then run

```r
rcommons::setup_group(root, cache_policy = "shared", project_guard = "enforce",
                      protected_paths = file.path(dirname(root), c("data/raw","refdata")),
                      overwrite = TRUE)
```

Changing a policy alone cannot revoke filesystem rights. Restore permissions
separately if retiring multiwriter access. For other installations, use the
equivalent setgid directories, group-writable lock and `.group-writers`
marker in each runtime. Test from a second account before general use.

Shared and readonly policies exclude private builds from ordinary selection.
Before switching, review any personal-only builds needed for future restores.
Use `promote()` on trusted personal copies as an authorized publisher.
Older generations keep their original targets, so retain the personal files.

## Optional site templates

For a Unix site using `/opt/rcommons/cache`, publish a reviewed snapshot
under `/opt/rcommons/templates` and select it as the site default.

```r
root <- "/opt/rcommons"
repo <- "blaserlab/lab-templates"
rcommons::template_update(repo, site = root, default = TRUE)
```

Both site and group stores use owner-managed directories (2750) and
files (0640). Check group ownership, inherited ACLs and traversal access
for ordinary users. The site root must already exist and must not be
group- or world-writable. If the parent of the package cache is unsuitable,
use a protected directory as both `site` and `template_root`. Package
publishers do not acquire template write access. Retain the original cache
policy and publishers when regenerating profiles.

Test the proposal with a reader account. Compare the template commit in
a new project's `.rcommons` file with the published commit. The reader
does not fetch missing revisions. Publish updates from an administrator
session with the site default or repeat the explicit update above.

## Optional group templates

Choose an absolute path to a reviewed Git repository or a GitHub source.
As the owner, publish and select it in one call.

```r
root <- "/fs/ess/PAS2413/rcommons"
repo <- file.path(root, "admin", "lab-templates")
rcommons::template_update(repo, group = root, default = TRUE)
```

Check `rcommons::group_status()$template` in the group session. After committing
reviewed changes to this checkout, the owner runs
`rcommons::template_update()` from a group session. Members need read
access to `templates/` under the group root. They can create new projects
offline without access to the original repository. See
`vignette("templates", package = "rcommons")` for the file format.

## Shared default precedence

Install the updated rcommons package in each runtime's tools library.
The selected source takes precedence over the corresponding setup profile's
`template` setting. No profile or package policy changes are required.
Existing site profiles generated with template support use the parent of
the shared cache unless a separate template root was configured.
Other users restart R to pick up the selection. To revert to the profile
setting, remove the owner-managed `templates/DEFAULT-site` or
`templates/DEFAULT-group` file under the relevant root. This leaves the
snapshots and existing projects intact.
