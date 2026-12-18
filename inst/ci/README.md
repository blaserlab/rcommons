# CI and installed-artifact verification

The GitHub workflow runs package checks and the complete installed-package test
suite on native Linux, macOS, and Windows for R release. Linux also covers
oldrel-1, devel, a pinned lab baseline (4.5.2 on Ubuntu 22.04), and the declared
minimum R version (4.1.3). All ordinary tests use
tiny local package fixtures; they do not download packages. Preparing a CI runner
does install the package's development dependencies.

The workflow source is included in this directory as `R-CMD-check.yaml` because
an R source tarball normally excludes `.github`. In a Git repository, copy it to
`.github/workflows/R-CMD-check.yaml` to enable it. No hosted run is implied by
shipping the workflow.

Run the same installed-artifact test locally from the source package:

```sh
Rscript inst/ci/check-installed.R . /absolute/path/outside/source/ci-artifacts
```

This builds a tarball including the evaluated HTML vignette, installs that exact
tarball with `--install-tests` into a separate library, and starts a fresh R
process. The process verifies the loaded namespace's exact
installed path, the MD5 checksums of its installed code/metadata files, and the
source tarball checksum before running tests. The test suite also checks package
identity in independent subprocesses. A shared version number is insufficient.
The command writes its build identity and logs beside the installation. It also
writes `test-summary.csv` with one row per test case and atomic result columns,
and prints counts of cases, passed/failed assertions, skipped cases, warning
results, and error cases. Failures still produce a nonzero exit status after
writing the summary. The verified tarball is suitable as the documented source
deliverable; it is not rebuilt after these identity checks.

Package checks, including the evaluated vignette, can also be run with:

```r
rcmdcheck::rcmdcheck(args = c("--no-manual", "--as-cran"))
```

## Actual Linux accounts

On a disposable Linux machine with passwordless sudo, after the installed-artifact
test:

```sh
bash inst/ci/multiuser.sh /absolute/path/to/ci-artifacts/identity.rds
```

This test creates temporary publisher and consumer accounts. It verifies that a
consumer can initialize and run a shared project from a cache the consumer cannot
write, that user libraries are separate, and that removing a consumer's library
entry preserves the publisher's project and cached files.

A second phase creates a temporary shared writer group for both accounts. Only
cache container directories, the staging parent, and the publication lock become
group-writable; published artifact trees remain read-only. With `umask 0002`, the
second account publishes a new package and version. The first account then
publishes a distinct same-version build into a container created by the second
account and uses the second account's original build in its own project. Checks
confirm all earlier cached file hashes remain unchanged, newly published
artifacts are sealed, and each user's project keeps its own selected builds.
This phase tests real ownership/group inheritance sequentially; the ordinary
regression suite separately tests process contention.

The temporary accounts, writer group, and files are removed on exit. A machine
without the required privileges returns a nonzero exit status; the workflow
requires this test on Linux release. Supplying this native gate does not imply
that it has already run.

This does not substitute for validation of your actual network filesystem,
RStudio Server configuration, or institution's identity and ACL management.

## Optional network smoke test

The separate `pak-smoke` job runs on Linux, Windows, and macOS on published
releases or an explicit workflow dispatch with `network_smoke` enabled. It
installs `cli` and `crayon` through the real pak backend in disposable directories,
verifies that the downloaded binary's native-library bytes match the installed
immutable artifact, and exercises cache reuse, exact restoration, project
catalog synchronization, and loading in a clean R process. It records the
resolved binary plan in `pak-binary-plan.tsv`. Ordinary pull requests do not
depend on live package repositories; synthetic repositories exercise binary
preference and necessary source fallback in the main suite on every CI host.

To run it after the installed-artifact test:

```sh
RCOMMONS_NETWORK_TESTS=true RCOMMONS_CI_ARTIFACTS=/absolute/path/to/ci-artifacts \
  Rscript inst/ci/pak-smoke.R
```
