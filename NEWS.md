# rcommons 0.1.0.9040

* Git commands recognize existing `master` and `main` repositories.
  `git_setup()` now defaults to `trunk = NULL`. An existing choice takes
  precedence over the primary remote's locally recorded default branch.
  New repositories keep their initial branch name.
* When the saved trunk is missing, rcommons asks before correcting it.
  If both conventional names are possible, choose one explicitly.
* Fixed the default `git_status()` display. Status reports an unresolved
  trunk without prompting or changing configuration.

# rcommons 0.1.0.9039

* `git_status()` lists all Git remotes, including excluded destinations,
  and flags removed or changed approvals. Fetching skips unapproved URLs.
* `git_finish()` and `git_push_all()` offer to include new destinations.
  A changed URL or removed destination requires renewed approval before
  merging or pushing. Approval stays local to the clone.
* Verified branch pushes report `commits_pushed` for each destination,
  including zero when the branch was already current.

# rcommons 0.1.0.9038

* `update_rcommons()` builds a source archive by default, checks for the
  rendered guides before installation and verifies the installed vignette
  index. Use `build_vignettes = FALSE` to skip rendering.
* First installations from a checkout use the same installer. Personal,
  group, site and OSC setup keep rendering tools out of project libraries.
  The OSC installer also accepts a single versioned source archive.

# rcommons 0.1.0.9037

* In a project with no remote, `git_finish()` now asks before merging
  locally. It removes the integrated working branch and explains how to
  publish later. Press Enter to keep both branches unchanged.
* New `git_publish()` creates a GitHub repository, adds `origin` and
  verifies the push of main. It defaults to a private repository named
  after the project directory and refuses to replace an existing remote.

# rcommons 0.1.0.9036

* If you kept the initial commit local, `git_finish()` now asks before
  merging and publishing to empty remotes. Press Enter to leave the branches
  unchanged. The working branch is kept until all pushes are verified.
* A remote with tags or other refs counts as nonempty, even without trunk.
  Mixed empty and populated destinations require review before finishing.

# rcommons 0.1.0.9035

* In a new repository, `git_easy_branch()` offers to stage the project and
  create the first commit on trunk. A separate prompt offers to publish
  trunk to empty remotes. Both prompts default to no.
* `git_easy_branch(NULL)` reports the branch name even before the first
  commit. Non-interactive calls never create an initial commit automatically.

# rcommons 0.1.0.9034

* Use `discard(dry_run = TRUE)` to preview external changes and `discard()`
  to recreate the current recorded selection from verified cache builds.
  The original library remains on disk. Startup now offers both choices.
* `git_commit()` prompts for a message at the console. Scripts must pass a
  message. Blank input cancels the commit and preserves staged changes.
* **Breaking change**. `git_easy_branch()` now creates or switches to
  `<login>_working`. Use `git_easy_branch(NULL)` to query the current branch.
* Removed `git_diff()`. Review changes in RStudio's Git pane or a diff viewer.

# rcommons 0.1.0.9033

* Interactive startup now highlights external installations below the project
  summary. The notice shows the package count and separate commands to preview
  and adopt the changes. It remains a message even with `options(warn = 2)`.

# rcommons 0.1.0.9032

* Activation reports packages installed outside rcommons. Managed updates
  stop before switching generations when external installs need attention.
* Preview additions and replacements with `adopt(dry_run = TRUE)`. Use
  `adopt()` to validate the complete selection, reuse identical cached builds
  and publish new builds under the configured cache policy.

# rcommons 0.1.0.9031

* On Unix, repeated installs can reuse GitHub dependencies whose installed
  metadata matches the exact commit and repository resolved by pak. Direct
  GitHub requests still go through pak. Changed commits and incomplete
  identities remain eligible for a fresh installation.

# rcommons 0.1.0.9030

* Unix installs now offer cached repository dependencies by package name and
  exact planned version within the active runtime. Imported builds with
  `repository:RSPM::`, `installed::` or URL provenance are eligible without
  reimporting them. The current project's matching build takes precedence.
* Pass cache matches to pak as exact dependency constraints. Explicit roots
  and remote dependencies retain their requested sources.

# rcommons 0.1.0.9029

* On Unix, GitHub installs can now reuse cached repository dependencies
  at the versions pak selected, including when the GitHub request specifies
  a commit. pak still installs the requested GitHub package.
* Keep pak's `_cache` working directory out of package validation and the
  committed project library. A successful pak plan is saved before checking
  the staged library, so `cache_resume()` can repeat validation without
  rerunning pak. Unexpected entries are reported by name and block publication.

# rcommons 0.1.0.9028

* Omit `cache` in `setup_site()` to update selected settings from the
  installed site profile. Use `from` for a saved profile or to change
  the cache path. The default output remains `Rprofile.site.proposed`.
  The reader checks the generated block without executing startup code.

# rcommons 0.1.0.9027

* `setup_site()`, `setup_group()` and `setup_personal()` accept
  `bioc_version` to select a Bioconductor release per R series. Startup
  and isolated workers apply the same pin before pak loads. Existing
  profiles keep their previous behavior.
* `startup_status()` reports the configured release and the session and
  worker values of `R_BIOC_VERSION`. A changed pin requires finishing a
  pending installation under its original configuration.

# rcommons 0.1.0.9026

* `install()` now runs pak in the next private project generation. After
  pak succeeds, `cache_resume()` can finish caching and commit that generation
  across R restarts. Completed links are reused without hashing their payloads.
  Use `cache_resume(discard = TRUE)` to abandon an unfinished installation.

# rcommons 0.1.0.9025

* Run cache queries and maintenance, project diagnostics and snapshots in
  isolated R processes. Inspecting the cache before a cache install no longer
  loads digest, filelock or fs into the project session.
* Keep generation and namespace checks tied to the calling session. A real
  conflict between loaded packages and a new generation still requires a restart.
* Isolate template locking and validation and Git workflow hashing as well.

# rcommons 0.1.0.9021

* Use `update_rcommons()` to update the tools library from GitHub or a local checkout.
* Project libraries exclude rcommons. Activation repairs legacy selections
  and restoration skips the old rcommons entry.
* Breaking change. `activate()`, `startup()`, `write_profile()` and
  `commons_config()` are internal. Use the setup functions for profiles,
  fresh sessions to switch projects and named lists for advanced configuration.

* `template_update(default = TRUE)` publishes and selects a group or site
  template without regenerating profiles. Other sessions pick it up at
  their next startup.

* With `project_guard = "enforce"`, interactive sessions outside a project
  now start in `~/.rcommons/baseproject` by default. Existing profiles keep
  their configured path until regenerated.

* Add shared offline Git templates to `setup_site()`. Administrators can
  publish a reviewed revision with `template_update(repo, site = root)`.
  `startup_status()` reports the active template and shared root.

* Use `~/.rcommons/user_project` for private libraries in personal, group
  and site installations. Personal builds share `~/.rcommons/cache`.
  Regenerate older group profiles to pick up the new path. Existing
  files stay in place.
* Default to `verbose = TRUE` across public functions, including Git commands.
  Pass `verbose = FALSE` per call. The `rcommons.verbose` option no longer
  controls defaults.

* Add optional system Git commands for staging, committing, rebasing,
  verified pushes to multiple repositories and annotated checkpoints.

* Add `cache_policy` and `publishers` to `setup_site()`. Site profiles default
  to read-only access and group profiles continue to default to hybrid access.

# rcommons 0.1.0.9019

* Create projects and packages directly from local or GitHub templates in init().
* Record source, revision and kind. Keep generated Git history independent.
* Add setup_group(template = ...) and template_update() for offline group use.
* Keep existing projects, trusted function providers and package caches intact.

# rcommons 0.1.0.9018

* Add cache_consolidate() with preview, collision extension, in-place
  directory renames, exact alias removal and per-user generation repair.
* Require named payloads and separate metadata. Retire cache_migrate()
  and legacy payload recognition. Retain complete SHA-256 identities.
* Preserve the 9017 interactive guard and cache policies.

# rcommons 0.1.0.9017

* Add opt-in project guard modes, protected destinations, a per-user
  base project, interactive prompt checks and group status diagnostics.
* Support compact cache and project directories with collision extension.
  Continue reading older generations and full SHA-256 build identities.
* Print abbreviated hash columns, accept unique prefixes in install(),
  and provide cache_compact() for optional side-by-side migration.

# rcommons 0.1.0.9016

* Add hybrid, shared and readonly group policies and per-login publisher
  overrides. Keep legacy personal_cache settings compatible.
* Add promote(), physical cache scopes, timing diagnostics and an optional
  PAS2413 group-writer utility. Preserve personal builds and generations.

# rcommons 0.1.0.9015

* Use install() with mode = "auto", "new" or "cache". Replace exported
  link() with install(mode = "cache"). Replace source = "pak" with
  mode = "new" and source = "cache" with mode = "auto".
* Add version and hash arguments, including named vectors for multiple roots.
* Resolve project changes against indexed requirements. Match exact restores
  in one pass and reuse compatible repository dependencies during pak staging.
* Show concise interactive installation summaries and optional itemized output.
* Extend the 3,000-package benchmark to cached installation, removal,
  rollback and two restore modes.

# rcommons 0.1.0.9014

* Add paired runtime indexes with relative link targets, incremental batch
  updates, recovery after interruption and explicit cache_reindex().
* Select compatible builds in memory during init(), batch Unix symlink
  creation and preserve existing project generations.
* Include a synthetic 3,000-package benchmark under inst/ci.

# rcommons 0.1.0.9013

* Use the package name as the installed directory. Store administrative files
  in .rcommons under each build hash. Preserve old links during Unix migration.
* Use metadata for ordinary operations. Add package selection to cache_verify()
  and explicit content checks for snapshot(), doctor() and cache_transfer().
* Reuse the dependency table during commit. Reject ambiguous preloaded
  namespaces from different physical locations without scanning both trees.
* Add migration recovery tests and an installed tidyverse attachment check.

# rcommons 0.1.0.9012

* Add cache_transfer() with source and destination verification, dry runs and reuse of matching installed builds.

# rcommons 0.1.0.9011

* Restore readable runtime names for new project libraries and exported catalogs. Continue opening pre-existing hashed libraries in place.

* Add group setup, tested home-profile enrollment, status and removal.
* Include project provisioning and shared R installation scripts for OSC.
* Extend the setup vignette with the PAS2413 workflow.

# rcommons 0.1.0.9010

* Add a setup guide for personal and shared installations alongside the RStudio workflow guide.
* Report progress across public operations and stream verification and linking from workers.
* Accept an external project or package creator in `init()` through `template`, `kind` and `template_args`.

# rcommons 0.1.0.9009

* Show elapsed time and package progress for caching, verification and linking.
* Reuse dependency records during selection and batch filesystem metadata reads.
* Recheck a newly created lock file if another writer wins the creation race.
* Rewrite the introductory vignette around common RStudio workflows.

# rcommons 0.1.0.9008

* After failed binary downloads on the default public Posit Linux repository,
  fetch matching sources from Posit or CRAN, including the CRAN archive.
  Supply verified names and versions via a temporary repository to avoid
  explicit URL conflicts with transitive dependencies.

# rcommons 0.1.0.9007

* Replace failed Posit Linux binary pins with exact source tarball references
  when using the default repository. Keep other pins and custom repositories intact.

# rcommons 0.1.0.9006

* When pak reports failed repository binary downloads in automatic mode,
  retry the affected packages together from source once. Keep the selected
  versions and original repositories. Preserve both errors if recovery fails.

# rcommons 0.1.0.9005

* Keep each user's private library active across branch changes. Startup
  leaves an existing user catalog alone and asks no reconciliation questions.
* Export portable per-user TSV catalogs. Restore a colleague's environment
  from the working tree or Git history, refresh packages or install a minimal set.
* Scan R code incrementally and record direct requirements for collaborators.
* Set up Git on explicit init, support cloning and optional GitHub creation,
  and show the active branch at each interactive prompt.

# rcommons 0.1.0.9004

* Check installed native files and namespace declarations when a package
  with NeedsCompilation set has a blank Built platform. Retry incompatible
  repository binaries from source once at the planned version.
* Preserve valid staged packages across dependency failures. Report retained
  entries and keep the current project generation unchanged on failure.
* Fetch missing dependencies of cached roots during installation. Automatic
  initialization can skip incomplete dependency trees without using the network.
* Show project, library and cache paths on interactive startup.

# rcommons 0.1.0.9003

* Interactive RStudio initialization with activation opens the project in
  the current session. Use `open = FALSE` for library-only activation.
* Interactive installations show pak progress and confirm cache reuse or
  population and the actual link or copy mode after a successful commit.

# rcommons 0.1.0.9002

* Configure a curated site library with `commons_config(site_library = ...)`.
  Project packages take precedence in the session. Clean management workers
  prefer the site library and retain the exact loaded rcommons build.
* Installation can locate project-only pak after bootstrap lookup fails.
  `startup_status()$pak_worker` checks the same lookup in a fresh R process.
* Default initialization skips tools supplied by the site when choosing cache
  roots. Explicit selections and required dependencies remain reproducible.

# rcommons 0.1.0.9001

* Concurrent first-time writers now tolerate another writer creating a shared
  lock parent between the directory existence check and creation. A deterministic
  regression covers this race and preserves errors for unusable parent paths.

* `init()` now creates a normal RStudio `.Rproj` file, preserves existing
  project settings, and repairs missing project scaffolding without refreshing
  an initialized library. Project-specific `.Rprofile` files remain excluded.
* New libraries default to a clearly named `user_project` directory and use a
  compact runtime label. Full compatibility identities remain in cache paths
  and manifests. Existing explicit roots and initialized legacy layouts are
  reused; ambiguous duplicate layouts fail with a diagnostic.
* Every library commit exports a readable package catalog, dependency table,
  and exact restore manifest to a per-user, per-runtime directory inside the
  project. Exports use recoverable bundle replacement and an export lock.
  `sync_catalog()` repairs missing or stale copies; `doctor()` checks them.
  A failed export warns without invalidating a successful private commit.
* `startup_status()` reports profile-selection candidates, observed managed
  profile execution, startup errors, configured and active library paths, and
  project discovery without changing settings. New generated profiles report
  successful interactive startup and support `rcommons.startup.quiet`.
* Default pak installation prefers compatible binaries, including when a
  newer source release exists. Required source fallback remains available.
  `type = "source"` explicitly requests a source build; `upgrade = TRUE`
  explicitly favors newest repository versions. Cache-first selection and
  exact user-specified versions/sources retain their meanings.
  Binary preferences are checked against the complete dependency graph,
  including cases where pak would favor source to reduce dependency count.
  The resolved repository versions are retained through installation, and
  explicitly requested recommended packages are installed into staging.
* Compatible glibc Linux systems use the portable Posit Package Manager
  binary repository by default. Native Windows and macOS use CRAN. Explicit
  repositories are preserved, and site-profile defaults resolve on the host
  that starts R. Installation requires pak 0.11.2 or later.
* Added regression coverage for home-profile discovery and precedence,
  binary/source selection, real project creation, legacy layout reuse,
  project exports, interrupted export recovery, and read-only sharing.
  Catalog rows and their library paths now come from the same selected
  generation even when another session commits during the read.

# rcommons 0.1.0.9000

Initial Linux pilot candidate, developed from the requirements and audit of
blaseRtemplates. Native Windows/macOS and actual multiuser-server execution
remain deployment gates; the included CI workflow runs those checks.

* Cache-first package selection compares numeric versions, refreshes the full
  required dependency closure by default, and validates the complete proposed
  environment. The explicit opt-out preserves dependency content identities.
* Installed artifacts have SHA256 content identities, immutable per-build
  dependency tables, checksummed metadata, staged publication, and OS-backed
  locks. Compatible shared and personal caches can be searched together.
* Each user, normalized project path, and R/platform runtime has independent
  library generations and readable catalogs. Updates commit complete generations
  and retain old ones for running sessions and explicit rollback.
* Exact snapshots and restore require matching cached artifacts; explicit
  source-based rebuild checks recorded versions and creates new build identities.
* One generated profile works at user or site scope, resolves unspecified paths
  for the current user, activates nested and noninteractive project sessions,
  and creates no project .Rprofile. Quarto integration is deferred.
* Project mutations and pak installs run in isolated R workers. Strict sessions
  retain their old library if already-loaded packages prevent activation of a
  newly committed generation, and report that a restart is required.
* Profiles preserve unrelated content and existing-file backups. Strict startup
  errors terminate even interactive R; R --vanilla provides a repair session.
* Native Linux, Windows, and macOS CI includes installed-artifact identity checks,
  local pak integration, dependency/restore/failure regressions, fresh-process
  startup, concurrency, and real Linux accounts. A separate opt-in job exercises
  live repository installation.
