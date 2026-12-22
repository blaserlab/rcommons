# rcommons

rcommons is a user-centered R computational environment.  It provides package binary caching, a dependency catalog, and an interface for initializing projects and packages using custom templates.  It is designed for the small research group.  rcommons aims to conserve computational resources, improve reproducibility, and enhance the user experience while remaining in the background.  rcommons will never ask you to synchronize your project dependencies with another user -- it leaves that up to you.

Suppose you and Sam are revising a manuscript. Sam is regenerating the
figures you submitted last year. You want to try a newer version of a
plotting package to address a reviewer's comments. Can you both work
on the same analysis without changing each other's R packages?

With rcommons, **each person has a separate R library for each project**.
You can share the code through Git and reuse packages installed on the
same server. When you are ready to compare figures, either of you can
reproduce the other's package selection.

| What does rcommons maintain? | How do you use it? |
|:--|:--|
| A **cache** of installed packages | Reuse an installed package across projects and, on a shared server, across users. The cache can hold many builds of the same package. |
| A **project library** | Choose which build of each package R will load for your analysis. The library usually contains symbolic links to the cache. |
| A **catalog** | Record the packages, versions and build identifiers in your project library. Commit the catalog alongside the code when you want to share that selection. |

## Set up rcommons

Choose the guide that describes where you work. If your lab already
maintains a group installation, you only need to join it.

| Who manages the installation? | Where to start |
|:--|:--|
| I manage my own packages. | [Personal setup](vignettes/setup-personal.Rmd) explains how to install rcommons and run `setup_personal()`. |
| Someone in my lab has already set up rcommons. | Go to **Join the group** in [Group setup](vignettes/setup-group.Rmd) and run the script your colleague provides. |
| I maintain a shared server or cluster directory for my lab. | [Group setup](vignettes/setup-group.Rmd) explains how to use `setup_group()` and decide who can add packages to the laboratory cache. |
| I administer R for everyone on a server. | [Site setup](vignettes/setup-site.Rmd) explains how to use `setup_site()` to prepare and test a site profile. |

## What happens when I open a project?

When you open an RStudio project, R starts in the project directory.
In a personal installation, R reads the instructions for starting
rcommons from `~/.Rprofile`. For a group member, the same file directs
R to the laboratory's settings. A site administrator can enable rcommons
for everyone through `Rprofile.site`, which runs before the user profile.

rcommons looks for a `.Rproj` file or a `.rcommons` marker in the starting
directory or its parents. It puts your project library first on
`.libPaths()`, the list of directories R searches when you load a package.

The first time you open a project, rcommons can create your library
from compatible packages already in the cache. After that, opening the
project or switching Git branches leaves your package selection alone.
You decide when to update a package or restore a colleague's catalog.

## Try it in a new project

After setup, restart R normally. The example assumes Git is installed. Suppose you are preparing a figure
comparing blood counts in three treatment groups. Create a new project
and check that rcommons created the RStudio project file.

```r
# set the path to the new project
p <- "~/workspace/blood_counts"

# initialize the new project
rcommons::init(p, template = NULL, activate = FALSE, open = FALSE)

# confirm that it initialized
file.exists(file.path(p, "blood_counts.Rproj"))
#> [1] TRUE
```

Open `blood_counts.Rproj` using **File → Open Project**. In the new
console, check which library R will search first.

```r
s <- rcommons::startup_status(verbose = FALSE)
basename(s$active_project)
#> [1] "blood_counts"
identical(.libPaths()[1], s$project_library)
#> [1] TRUE
```

You decide to use a color palette from RColorBrewer. Install the
package once from the console.

```r
rcommons::install("RColorBrewer")
"RColorBrewer" %in% rcommons::catalog()$package
#> [1] TRUE
```

By default, rcommons prefers the latest compatible build in the cache.
If Sam already installed RColorBrewer in the laboratory cache, you can
usually use it immediately. If a package or dependency is missing and
your policy allows installation, rcommons asks pak to install it from
the configured repositories.

In your analysis script, load the package as usual.

```r
library(RColorBrewer)
brewer.pal(3, "Dark2")
#> [1] "#1B9E77" "#D95F02" "#7570B3"
```

### Can Sam use a package I installed?

That depends on where you installed it. In a group installation, run
`rcommons::group_status()$cache_policy` to see which policy applies to you.

| Policy | Where does rcommons look? | Where do new builds go? |
|:--|:--|:--|
| `"hybrid"` (group default) | Laboratory and personal caches | Your personal cache |
| `"shared"` | Laboratory cache | The laboratory cache |
| `"readonly"` (site default) | Laboratory cache | A publisher must add missing builds. |

Both `setup_site()` and `setup_group()` accept `cache_policy` and
`publishers`. At startup, users designated as publishers use `"shared"` and everyone else
uses the selected policy. Publishers also need filesystem write access.
To restrict publication to specific users, choose `"readonly"` or `"hybrid"`
and grant write access only to those users.

A package in your personal cache is available to your other projects.
A package in the laboratory cache is also available to Sam. In either
case, Sam decides whether to use it in an existing analysis.

## Reproduce a colleague's analysis

After a successful library change, rcommons updates your catalog under
`library_catalogs/`. Commit the TSV files with the analysis code.
The local `manifest.rds` contains machine-specific information and
should stay out of Git.

Suppose the figure looks different when Sam runs your script. After
Sam commits a catalog and you pull that commit, run `rcommons::catalogs()`
to find Sam's login. If the login is `sam`, you can select the same
packages Sam used. **By default, this replaces your entire package
selection for the project.**

```r
rcommons::restore("sam")
```

Restart R if a loaded package changed, then rerun the figure script.
An exact restore requires a compatible R environment and access to the
recorded builds. Git carries the catalog. The installed packages remain
in the cache.

| What would you like to do? | Command |
|:--|:--|
| Inspect your current package selection | `rcommons::catalog()` |
| Find available builds and their hashes | `rcommons::cache_catalog()` |
| Restore Sam's selection from an earlier commit | `rcommons::restore("sam", ref = "HEAD~5")` |
| Return to your previous library | `rcommons::rollback()` |
| Identify packages used in saved scripts and reports | `rcommons::scan_dependencies(full = TRUE)` |

For a collaborator outside the lab, `rcommons::restore("minimal")` in
a fresh, initialized checkout installs the packages detected in the code
and their required dependencies. This is a convenient way to get started
when the laboratory cache is unavailable. The versions may differ from
the ones used to prepare the manuscript.

## Collaborate through Git

Use system Git from R to work on a short-lived branch. In a clone with
one remote and an existing main branch, you can start here.

```r
rcommons::git_easy_branch("sam")
# Edit and save the analysis.
rcommons::git_status()
rcommons::git_add("R/analysis.R")
rcommons::git_diff(staged = TRUE)
rcommons::git_commit("Adjust counts for the number of images")
rcommons::git_finish()
```

`git_finish()` rebases the committed work, advances trunk, pushes to
the configured repositories and deletes the working branch after verification.
[Working together with Git](vignettes/git-workflow.Rmd) explains how to
use a lab repository and a student fork, check for differences and recover
from interrupted updates.

## Learn more

[Using rcommons in RStudio](vignettes/getting-started.Rmd) covers
installing a specific build, updating packages, restoring catalogs and
troubleshooting startup. [Creating and customizing Git templates](vignettes/templates.Rmd)
shows how to give new analyses and R data packages a common layout.

For maintainers, see the [administration guide](inst/ADMINISTRATION.md)
and [instructions for testing an installation](inst/ci/README.md).
