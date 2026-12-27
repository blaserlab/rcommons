\name{git_workflow}
\alias{git_setup}
\alias{git_status}
\alias{git_add}
\alias{git_unstage}
\alias{git_commit}
\alias{git_restore}
\alias{git_log}
\alias{git_easy_branch}
\alias{git_update_branch}
\alias{git_safe_merge}
\alias{git_branch_delete}
\alias{git_push_all}
\alias{git_finish}
\alias{git_publish}
\alias{git_fork}
\alias{git_checkpoint}
\title{Work on short-lived branches and synchronize Git repositories}
\description{Use the system Git executable for local changes, rebasing,
fast-forward integration and verified publication to approved repositories.
See \code{vignette("git-workflow", package = "rcommons")} for recovery examples.}
\usage{
git_setup(primary = NULL, collaborators = character(), trunk = NULL,
                      project = getwd(), share = FALSE, approve = FALSE, verbose = TRUE)
git_status(fetch = FALSE, project = getwd(), verbose = TRUE)
git_add(files, project = getwd(), verbose = TRUE)
git_unstage(files, project = getwd(), verbose = TRUE)
git_commit(message = NULL, project = getwd(), verbose = TRUE)
git_restore(files, project = getwd(), confirm = FALSE, verbose = TRUE)
git_log(n = 10L, project = getwd(), verbose = TRUE)
git_easy_branch(branch = paste0(Sys.getenv("USER"), "_working"),
                            project = getwd(), verbose = TRUE)
git_update_branch(project = getwd(), verbose = TRUE)
git_safe_merge(branch = NULL, project = getwd(), verbose = TRUE)
git_branch_delete(branch, project = getwd(), verbose = TRUE)
git_push_all(project = getwd(), verbose = TRUE)
git_finish(project = getwd(), verbose = TRUE)
git_publish(repo = NULL, private = TRUE, project = getwd(),
                        confirm = FALSE, verbose = TRUE)
git_fork(repo, confirm = FALSE, verbose = TRUE)
git_checkpoint(tag, message = tag, project = getwd(), config = NULL,
                           retry = FALSE, verbose = TRUE)
}
\arguments{
\item{project}{Directory inside the Git working tree. All paths are relative to its root.}
\item{primary}{Existing remote name, GitHub owner/repository, Git URL or local
directory. NULL previews a shared plan if present, otherwise selects origin
when remotes exist. With no remotes, it can save a local trunk choice.}
\item{collaborators}{Additional destinations in the same formats. Supply the
complete list when changing the local plan.}
\item{trunk}{Local and remote integration branch. The default \code{NULL}
detects the branch. Supply a branch name to override detection.}
\item{share}{Write a new \file{rcommons-git.dcf} proposal using GitHub names.
Stage and commit the file explicitly.}
\item{approve}{Apply the reviewed proposal to this clone.}
\item{verbose}{Print a summary.}
\item{fetch}{Refresh active destinations over the network. The default uses
the last rcommons observations, which may be missing or stale. Excluded
and unverified destinations are listed without contacting them.}
\item{files}{Paths relative to the repository root. Git pathspecs are allowed
except for restore, which uses literal paths. A single \code{"*"} in
\code{git_add} stages all changes including deletions.}
\item{message}{Commit or annotated tag message. Interactive \code{git_commit()}
prompts in the R console. Blank input cancels and leaves the index intact.
Supply an explicit message for scripts.}
\item{confirm}{Explicitly allow discarding unstaged changes or creating a GitHub
fork. For \code{git_publish}, \code{TRUE} approves creation and the push
without prompting. The default asks interactively and stops in scripts.}
\item{n}{Positive number of commits to show.}
\item{branch}{Local branch. By default \code{git_easy_branch()} uses the value of
\env{USER} followed by \code{_working}, falling back to \env{USERNAME}.
Supply a name if neither is set. Use \code{git_easy_branch(NULL)} to report
the current branch without switching. With \code{git_safe_merge(NULL)}, merge
the current branch into trunk.}
\item{repo}{For \code{git_publish}, a GitHub name or \code{owner/name}.
Defaults to the Git root directory name under the authenticated account.
For \code{git_fork}, the GitHub owner/repository to fork.}
\item{private}{Create a private repository by default. Set to \code{FALSE}
to publish the entire history of trunk publicly.}
\item{tag}{New annotated checkpoint tag name.}
\item{config}{Optional rcommons configuration for checking the local library catalog.}
\item{retry}{Resume an incomplete checkpoint with the identical local tag at HEAD.}
}
\details{
Git 2.23 or newer is recommended. \code{git_fork} and \code{git_publish}
require an authenticated GitHub CLI. \code{git_fork} creates a remote fork
without cloning or changing remotes.
\code{git_setup} records approval in local Git configuration. A single remote
without a shared proposal works automatically. Each approved remote must
have a single matching fetch and push URL.

Trunk detection keeps an existing local choice, then checks the primary
remote's locally recorded HEAD, then looks for a unique local \code{main}
or \code{master}. A new repository uses its initial branch name. If the
remote default is missing locally, check it out or choose a local branch
explicitly. If both conventional names remain possible, enter the branch
name to use. Press Enter to cancel. A missing saved trunk requires approval
before replacement. A correction preserves the approved destination list.
For scripts, resolve any ambiguity with an explicit \code{trunk} in
\code{git_setup}. With a verified workflow and no shared proposal,
\code{git_setup(trunk = "master")} retains the approved remotes.
Include all intended remotes when configuring destinations.

\code{git_status()} reports the detected trunk without prompting or saving
configuration. For an unresolved trunk, it skips remote inspection and
returns the previous trunk name if available, otherwise \code{NA}.

\code{git_easy_branch} switches to an existing branch or creates one from
updated trunk. In a new repository on trunk, it first asks whether to stage
all changes from the repository root and commit \code{Initial project setup}.
Review \code{git_status()} and \file{.gitignore} before accepting. The
index is unchanged if you decline. All configured destinations must be
empty before setup. A second prompt asks whether to publish and verify
trunk on those remotes. Declining publication still creates the local
working branch. Both prompts accept \code{y} or \code{yes} and default
to no. Without remotes there is no publication prompt. If publication
fails, the initial commit remains on trunk.

Non-interactive callers must create the first commit explicitly with
\code{git_add} and \code{git_commit}. Publish trunk to empty remotes
with \code{git_push_all} before ordinary updates or integration.
\code{git_easy_branch(NULL)} reports the branch even before the first commit.

\code{git_update_branch} rebases the active working branch
and temporarily stashes tracked and untracked edits. On trunk, divergent
local commits are rebased onto the primary. Use only for unpublished work.
\code{git_safe_merge} requires clean files and leaves trunk checked out.
\code{git_branch_delete} requires the branch to be integrated into trunk.

\code{git_status} lists every Git remote with its role and URL, including
excluded destinations and removed approvals. It never edits the workflow.
\code{git_push_all} and \code{git_finish} check for changes before pushing
or merging. A single automatic destination is recorded locally. With
several remotes and no plan, review the proposed primary and collaborators.
The default candidate is origin when present. A shared proposal still
requires \code{git_setup}. A new remote can be approved for future pushes
or skipped for this run. If a remote was removed or an approved URL
changed, review the full plan again. Declining that review cancels the
operation. Scripts stop if confirmation is required. Git branch tracking
settings are unchanged.

\code{git_push_all} sends only trunk, primary first, without force.
Remote updates are independent. After a partial failure correct the
problem and repeat the push. With remotes, \code{git_finish} merges, pushes, verifies and
then deletes the original local branch.

With no remote, interactive \code{git_finish()} asks before rebasing the
clean working branch onto local trunk, fast-forwarding trunk and deleting
the integrated branch. Press Enter to leave both branches unchanged.
After a local finish, the default message explains how to publish later.
For local scripts, call \code{git_safe_merge()} and then
\code{git_branch_delete()} with the original working branch name.

\code{git_publish()} requires a clean, committed trunk and no remotes.
Review the history and the proposed account, destination and visibility.
Press Enter to cancel or answer \code{yes} to create the repository and add
\code{origin}. The GitHub CLI uses \env{GH_HOST} if set. rcommons checks
that the new remote matches the destination and is empty, then pushes
and verifies trunk alone. If the push fails after creation, check
\code{git remote -v} in the terminal, correct the issue and retry with
\code{git_push_all()} from trunk. Use \code{git_setup()} to connect an
existing repository.

If all approved remotes have no refs, interactive \code{git_finish()}
asks before merging or publishing. Enter \code{y} or \code{yes} to rebase the
working branch on local trunk, fast-forward trunk and publish it to every
listed remote. Press Enter to cancel without changing branches. This also
works after declining publication in \code{git_easy_branch()}. A clean
working tree and an existing local trunk are required. Non-interactive
first publication requires an explicit \code{git_push_all()} from trunk.
Mixed empty and populated remotes, missing remote trunk on a populated
repository and inspection failures stop the operation. If a push or its
verification fails, the working branch is retained.

\code{git_checkpoint} checks the
project catalog and clean synchronized trunk before tagging all destinations.
It does not configure server protections or archive the underlying data.
}
\value{
\code{git_log} returns a data frame. \code{git_easy_branch(NULL)} returns the
current branch. \code{git_fork} returns GitHub CLI output. Other results
are invisible. Setup returns a plan or proposal, status returns a list
with changes, ahead and behind counts and remote details. File operations
return status lines. Commit and merge return commit IDs.
Branch operations return the branch name. Cancelling the initial commit,
\code{git_finish()} or \code{git_publish()} returns \code{NULL} invisibly.
A local finish returns the integrated commit ID. A finish with remotes,
\code{git_publish()}, \code{git_push_all()} and checkpoints return a
verification data frame. For branch pushes, \code{commits_pushed} counts
commits reachable from the verified tip but absent from the previous
remote trunk. This is zero for an unchanged branch, the full reachable
history for a new branch and \code{NA} for failed or skipped pushes.
Declining a required destination review returns \code{NULL} invisibly.
Checkpoint tags have no commit count. A partial push raises an
\code{rcommons_push_error} with a \code{results} data frame.
}
\seealso{\code{\link{clone}}, \code{\link{sync_catalog}}}
