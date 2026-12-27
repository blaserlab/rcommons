# All transfers stay inside temporary directories.
rc_new_worktree <- function(env = parent.frame(), name = "working tree") {
  skip_if_not(nzchar(Sys.which("git")))
  d <- withr::local_tempdir(.local_envir = env)
  withr::local_envvar(c(GIT_CONFIG_GLOBAL = file.path(d, "none"), GIT_CONFIG_NOSYSTEM = "1",
    GIT_AUTHOR_NAME = "Test Writer", GIT_AUTHOR_EMAIL = "writer@example.org",
    GIT_COMMITTER_NAME = "Test Writer", GIT_COMMITTER_EMAIL = "writer@example.org",
    GIT_ALLOW_PROTOCOL = "file"), .local_envir = env)
  p <- file.path(d, name)
  run <- rc_test_ns("rc_command")
  run("git", c("init", "-q", p))
  g <- function(...) rc_test_ns("rc_git")(p, ...)
  # The temporary path plus the workflow signature and ref lock can exceed 260.
  if (.Platform$OS.type == "windows") g("config", "--local", "core.longpaths", "true")
  g("symbolic-ref", "HEAD", "refs/heads/main")
  writeLines("first", file.path(p, "one"))
  withr::local_dir(p, .local_envir = env)
  list(g = g, p = p, d = d, run = run)
}

rc_empty_remote <- function(z, name = "origin") {
  dest <- file.path(z$d, name)
  z$run("git", c("init", "--bare", "-q", dest))
  z$g("remote", "add", name, dest)
}

rc_collaboration <- function(env = parent.frame(), remotes = TRUE) {
  z <- rc_new_worktree(env)
  p <- z$p
  g <- z$g
  git_add("*", p)
  git_unstage("one", p)
  stopifnot(!length(g("diff", "--cached", "--name-only")))
  git_add("*", p)
  git_commit("initial test", p)
  if (remotes) {
    for (r in c("lab", "student")) {
      z$run("git", c("clone", "--bare", p, file.path(z$d, r)))
      g("remote", "add", r, file.path(z$d, r))
    }
    git_setup("lab", "student", project = p, verbose = FALSE)
  }
  z
}

test_that("legacy master works through verbose status, branch creation and local finish", {
  z <- rc_collaboration(remotes = FALSE)
  z$g("branch", "-m", "master")
  expect_message(status <- git_status(), "Branch master .*master vs primary")
  expect_identical(status$trunk, "master")
  expect_equal(status$ahead, 0L)
  expect_identical(git_easy_branch("work"), "work")
  z$g("commit", "--allow-empty", "-m", "analysis")
  expect_message(status <- git_status(), "Branch work .*master vs primary")
  expect_identical(status$ahead, 1L)
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    expect_match(question, "Merge work into master", fixed = TRUE)
    TRUE
  }, .package = "rcommons")
  id <- z$g("rev-parse", "work")
  expect_identical(git_finish(), id)
  expect_identical(z$g("branch", "--format=%(refname:short)"), "master")
})

test_that("primary HEAD beats local names and explicit setup beats primary HEAD", {
  z <- rc_collaboration(remotes = FALSE)
  g <- z$g
  g("branch", "master")
  g("branch", "release/stable")
  g("remote", "add", "lab", file.path(z$d, "lab"))
  g("update-ref", "refs/remotes/lab/release/stable", "HEAD")
  g("symbolic-ref", "refs/remotes/lab/HEAD", "refs/remotes/lab/release/stable")
  expect_message(invisible(capture.output(status <- git_status())), "release/stable vs primary")
  expect_identical(status$trunk, "release/stable")
  g("remote", "add", "origin", file.path(z$d, "other"))
  expect_identical(git_setup("lab", "origin")$trunk, "release/stable")
  expect_identical(git_setup(trunk = "master")$remotes, c("lab", "origin"))
  expect_identical(git_setup("lab", "origin")$trunk, "master")
  expect_identical(git_status(verbose = FALSE)$trunk, "master")
  g("remote", "set-url", "origin", file.path(z$d, "redirect"))
  expect_error(git_setup(trunk = "main"), "URL changed")
})

test_that("status never chooses between main and master and a choice survives switching", {
  z <- rc_collaboration(remotes = FALSE)
  z$g("branch", "master")
  before <- z$g("config", "--local", "--list")
  expect_message(status <- git_status(), "Both main and master")
  expect_true(is.na(status$trunk))
  if (!interactive()) expect_error(git_easy_branch("work"), "git_setup")
  answer <- ""
  testthat::local_mocked_bindings(rc_git_trunk_prompt = function(question) answer,
                                  .package = "rcommons")
  expect_error(git_easy_branch("work"), "cancelled")
  expect_error(git_setup("lab/counts"), "cancelled")
  expect_identical(z$g("config", "--local", "--list"), before)
  expect_identical(git_easy_branch(NULL), "main")
  answer <- "master"
  expect_identical(git_easy_branch("work"), "work")
  expect_identical(git_status(verbose = FALSE)$trunk, "master")
  expect_identical(git_setup(trunk = "main")$trunk, "main")
  expect_identical(git_status(verbose = FALSE)$trunk, "main")
})

test_that("a master clone without remote HEAD supports fetch, update and push", {
  z <- rc_collaboration(remotes = FALSE)
  g <- z$g
  g("branch", "-m", "master")
  rc_empty_remote(z)
  g("push", "origin", "master")
  expect_message(invisible(capture.output(status <- git_status(fetch = TRUE))),
                 "master vs primary: equal")
  expect_identical(status$remotes$role, "automatic")
  expect_identical(git_update_branch(verbose = FALSE), "master")
  g("commit", "--allow-empty", "-m", "update")
  expect_identical(git_push_all()$commits_pushed, 1L)
  expect_match(g("config", "rcommons.workflow"), " master origin$")
  expect_identical(g("ls-remote", "--refs", "origin"), paste0(g("rev-parse", "master"), "\trefs/heads/master"))
})

test_that("a missing saved trunk requires confirmation and preserves approved remotes", {
  z <- rc_collaboration(remotes = FALSE)
  g <- z$g
  rc_empty_remote(z, "origin")
  rc_empty_remote(z, "student")
  git_setup("origin", "student")
  old <- g("config", "rcommons.workflow")
  g("branch", "-m", "master")
  g("push", "origin", "master")
  g("push", "student", "master")
  expect_message(invisible(capture.output(status <- git_status(fetch = TRUE))), "trunk main is missing")
  expect_true(all(is.na(status$remotes$commit)))
  accept <- FALSE
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    expect_match(question, "Use master as trunk")
    accept
  }, .package = "rcommons")
  expect_error(git_easy_branch("work"), "cancelled")
  expect_identical(g("config", "rcommons.workflow"), old)
  expect_identical(git_easy_branch(NULL), "master")
  accept <- TRUE
  expect_identical(git_easy_branch("work"), "work")
  expect_match(g("config", "rcommons.workflow"), " master origin student$")
  expect_identical(git_status(verbose = FALSE)$remotes$role, c("primary", "collaborator"))
  g("commit", "--allow-empty", "-m", "legacy update")
  expect_true(all(git_finish(verbose = FALSE)$verified))
  for (r in c("origin", "student"))
    expect_identical(g("ls-remote", "--refs", r), paste0(g("rev-parse", "master"), "\trefs/heads/master"))
})

test_that("a new repository keeps its nonstandard initial branch", {
  z <- rc_new_worktree()
  z$g("symbolic-ref", "HEAD", "refs/heads/develop")
  expect_message(status <- git_status(), "Branch develop .*develop vs primary")
  expect_identical(status$trunk, "develop")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) TRUE, .package = "rcommons")
  expect_identical(git_easy_branch("work"), "work")
  expect_identical(git_status(verbose = FALSE)$trunk, "develop")
  git_finish(verbose = FALSE)
  expect_identical(git_easy_branch(NULL), "develop")
})

test_that("unborn trunk queries, scripts and cancellation leave the index untouched", {
  z <- rc_new_worktree()
  expect_identical(git_easy_branch(NULL), "main")
  expect_error(git_easy_branch("main"), "distinct")
  if (!interactive()) expect_error(git_easy_branch("work"), "interactively")
  expect_length(z$g("ls-files"), 0L)
  git_add("one")
  writeLines("unstaged", "one")
  writeLines("untracked", "two")
  before <- z$g("status", "--porcelain")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) FALSE, .package = "rcommons")
  expect_null(git_easy_branch("work"))
  expect_identical(z$g("status", "--porcelain"), before)
  expect_identical(z$g("show", ":one"), "first")
  expect_length(z$g("rev-parse", "--revs-only", "HEAD"), 0L)
})

test_that("first branch commits the project once and respects ignore rules", {
  z <- rc_new_worktree()
  withr::local_envvar(c(USER = "sam"))
  writeLines("private", ".gitignore")
  writeLines("secret", "private")
  dir.create("analysis")
  writeLines("result", "analysis/two")
  questions <- character()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    questions <<- c(questions, question)
    TRUE
  }, .package = "rcommons")
  expect_identical(git_easy_branch(project = "analysis", verbose = FALSE), "sam_working")
  expect_identical(git_easy_branch(NULL), "sam_working")
  expect_identical(z$g("log", "--format=%s", "main"), "Initial project setup")
  expect_setequal(z$g("ls-tree", "-r", "--name-only", "HEAD"), c("one", ".gitignore", "analysis/two"))
  expect_identical(z$g("rev-parse", "main"), z$g("rev-parse", "HEAD"))
  expect_identical(git_easy_branch("main"), "main")
  expect_identical(git_easy_branch("other"), "other")
  expect_length(questions, 1L)
  expect_match(questions, "Stage all")
})

test_that("first branch requires files and a new repository on trunk", {
  z <- rc_new_worktree()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) stop("unexpected prompt"),
                                  .package = "rcommons")
  file.remove("one")
  expect_error(git_easy_branch("work"), "No files")
  z$g("symbolic-ref", "HEAD", "refs/heads/orphan")
  expect_error(git_easy_branch("work"), "No files")
  z$g("symbolic-ref", "HEAD", "refs/heads/main")
  writeLines("first", "one")
  git_add("one")
  git_commit("existing history")
  z$g("branch", "-m", "other")
  z$g("symbolic-ref", "HEAD", "refs/heads/main")
  expect_error(git_easy_branch("work"), "existing refs")
})

test_that("first branch can decline publication and keep working locally", {
  z <- rc_new_worktree()
  rc_empty_remote(z)
  questions <- character()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    questions <<- c(questions, question)
    length(questions) != 2L
  }, .package = "rcommons")
  expect_identical(git_easy_branch("work"), "work")
  expect_length(questions, 2L)
  expect_match(questions[2L], "Publish main to origin")
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
  expect_identical(z$g("rev-parse", "main"), z$g("rev-parse", "HEAD"))

  writeLines("analysis", "one")
  git_add("one")
  id <- git_commit("First analysis")
  result <- git_finish(verbose = FALSE)
  expect_length(questions, 3L)
  expect_match(questions[3L], "Merge work into main and publish main to origin", fixed = TRUE)
  expect_true(all(result$verified))
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(z$g("rev-parse", "main"), id)
  expect_identical(z$g("branch", "--format=%(refname:short)"), "main")
  expect_identical(z$g("ls-remote", "--refs", "origin"), paste0(id, "\trefs/heads/main"))
})

rc_unpublished_work <- function(env = parent.frame(), trunk = "main") {
  z <- rc_new_worktree(env)
  z$g("symbolic-ref", "HEAD", paste0("refs/heads/", trunk))
  git_add("one")
  git_commit("Initial project setup")
  z$g("switch", "-c", "work")
  writeLines("analysis", "one")
  git_add("one")
  git_commit("First analysis")
  z
}

test_that("local finish integrates work and explains how to publish later", {
  z <- rc_unpublished_work()
  id <- z$g("rev-parse", "work")
  testthat::local_mocked_bindings(
    rc_git_confirm = function(question) {
      expect_identical(question, "Merge work into main and finish locally?")
      TRUE
    },
    rc_git_gh = function(...) stop("unexpected GitHub call"), .package = "rcommons")
  log <- capture.output(result <- git_finish(), type = "message")
  expect_true(any(grepl("No remote repository configured", log, fixed = TRUE)))
  expect_true(any(grepl("rcommons::git_publish() from main", log, fixed = TRUE)))
  expect_identical(result, id)
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(z$g("rev-parse", "main"), id)
  expect_identical(z$g("branch", "--format=%(refname:short)"), "main")
  expect_length(z$g("remote"), 0L)
})

test_that("local finish preserves work on cancellation or changed configuration", {
  z <- rc_unpublished_work()
  before <- z$g("show-ref")
  writeLines("unfinished", "one")
  expect_error(git_finish(), "Commit or stash")
  expect_identical(readLines("one"), "unfinished")
  z$g("restore", "one")
  if (!interactive()) expect_error(git_finish(), "interactively")
  approve <- FALSE
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    if (approve) z$g("remote", "add", "origin", z$d)
    approve
  }, .package = "rcommons")
  expect_null(git_finish())
  expect_length(z$g("remote"), 0L)
  approve <- TRUE
  expect_error(git_finish(), "configuration or branches changed")
  expect_identical(git_easy_branch(NULL), "work")
  expect_identical(z$g("show-ref"), before)
})

test_that("git_publish creates a private origin and verifies only main", {
  z <- rc_new_worktree(name = "test2")
  withr::local_envvar(c(GH_HOST = "github.com"))
  git_add("one")
  id <- git_commit("initial")
  z$g("branch", "other")
  z$g("tag", "local")
  dir.create("analysis")
  created <- NULL
  real_git <- rc_test_ns("rc_git")
  testthat::local_mocked_bindings(
    rc_git_gh = function(...) {
      args <- c(...)
      if (args[1] == "api") {
        expect_identical(args, c("api", "user", "--hostname", "github.com", "--jq", ".login"))
        return("sam")
      }
      created <<- args
      rc_empty_remote(z)
    },
    # Simulate the URL reported by gh. Real transfers use the temporary bare repo.
    rc_git = function(project, ...) {
      if (identical(c(...)[1:2], c("remote", "get-url"))) return("git@github.com:sam/test2.git")
      real_git(project, ...)
    }, .package = "rcommons")
  result <- git_publish(project = "analysis", confirm = TRUE)
  expect_identical(created, c("repo", "create", "sam/test2", "--private", "--source",
                              normalizePath(z$p, winslash = "/"), "--remote", "origin"))
  expect_identical(result$remote, "origin")
  expect_true(result$verified)
  expect_identical(z$g("ls-remote", "--refs", "origin"), paste0(id, "\trefs/heads/main"))
  expect_error(git_publish(confirm = TRUE), "already has a remote")
})

test_that("git_publish keeps origin for a verified retry after a failed push", {
  z <- rc_new_worktree(name = "counts")
  withr::local_envvar(c(GH_HOST = "github.com"))
  git_add("one")
  id <- git_commit("initial")
  fail <- TRUE
  real_git <- rc_test_ns("rc_git")
  testthat::local_mocked_bindings(
    rc_git_gh = function(...) {
      if (c(...)[1] == "api") return("sam")
      rc_empty_remote(z)
    },
    rc_git = function(project, ...) {
      args <- c(...)
      if (identical(args[1:2], c("remote", "get-url"))) return("https://github.com/sam/counts")
      if (fail && "push" %in% args) stop("push rejected")
      real_git(project, ...)
    }, .package = "rcommons")
  log <- capture.output(
    expect_error(git_publish(confirm = TRUE), class = "rcommons_push_error"),
    type = "message")
  expect_true(any(grepl("rcommons::git_push_all()", log, fixed = TRUE)))
  expect_identical(z$g("remote"), "origin")
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
  fail <- FALSE
  expect_true(git_push_all()$verified)
  expect_identical(z$g("ls-remote", "--refs", "origin"), paste0(id, "\trefs/heads/main"))
})

test_that("git_publish checks local state before calling GitHub", {
  z <- rc_new_worktree(name = "test2")
  testthat::local_mocked_bindings(rc_git_gh = function(...) stop("unexpected GitHub call"),
                                  .package = "rcommons")
  expect_error(git_publish("../test2"), "owner/name")
  expect_error(git_publish(confirm = TRUE), "Commit or stash")
  file.remove("one")
  expect_error(git_publish(confirm = TRUE), "initial commit")
  z$g("commit", "--allow-empty", "-m", "initial")
  if (!interactive()) expect_error(git_publish(), "confirm = TRUE")
  z$g("switch", "-c", "work")
  expect_error(git_publish(confirm = TRUE), "git_finish")
  z$g("remote", "add", "lab", z$d)
  expect_error(git_publish(confirm = TRUE), "already has a remote")
  expect_identical(z$g("remote"), "lab")
})

test_that("git_publish asks before creation and protects against redirection", {
  z <- rc_collaboration(remotes = FALSE)
  withr::local_envvar(c(GH_HOST = "github.com"))
  publish <- git_publish
  environment(publish) <- list2env(list(interactive = function() TRUE), parent = environment(publish))
  mode <- "cancel"
  testthat::local_mocked_bindings(
    rc_git_confirm = function(question) {
      expect_match(question, "public repository github.com/lab/counts as sam", fixed = TRUE)
      FALSE
    },
    rc_git_gh = function(...) {
      if (mode == "auth") stop("signed out")
      if (c(...)[1L] == "api") return("sam")
      expect_identical(c(...)[1:4], c("repo", "create", "lab/counts", "--public"))
      if (mode == "create") stop("already exists")
      z$g("remote", "add", "origin", "https://github.com/other/counts.git")
    }, .package = "rcommons")
  expect_null(publish("lab/counts", private = FALSE))
  expect_length(z$g("remote"), 0L)
  mode <- "auth"
  expect_error(git_publish("counts", confirm = TRUE), "gh auth login")
  mode <- "create"
  expect_error(git_publish("lab/counts", private = FALSE, confirm = TRUE), "already exists")
  expect_length(z$g("remote"), 0L)
  mode <- "redirect"
  expect_error(git_publish("lab/counts", private = FALSE, confirm = TRUE), "Unexpected GitHub")
  expect_identical(z$g("rev-parse", "HEAD"), z$g("rev-parse", "main"))
})

test_that("first finish requires a clean branch and explicit approval", {
  z <- rc_unpublished_work()
  rc_empty_remote(z)
  writeLines("unfinished", "one")
  expect_error(git_finish(), "Commit or stash")
  expect_identical(readLines("one"), "unfinished")
  z$g("restore", "one")
  before <- z$g("show-ref")
  if (!interactive()) expect_error(git_finish(), "interactively")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) FALSE, .package = "rcommons")
  expect_null(git_finish())
  expect_identical(git_easy_branch(NULL), "work")
  expect_identical(z$g("show-ref"), before)
  expect_length(z$g("status", "--porcelain"), 0L)
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
})

test_that("first finish verifies every approved empty remote and uses custom trunk", {
  z <- rc_unpublished_work(trunk = "stable")
  rc_empty_remote(z, "lab")
  rc_empty_remote(z, "student")
  git_setup("lab", "student", trunk = "stable")
  id <- z$g("rev-parse", "work")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    expect_match(question, "publish stable to lab, student", fixed = TRUE)
    TRUE
  }, .package = "rcommons")
  result <- git_finish()
  expect_identical(result$remote, c("lab", "student"))
  expect_identical(result$verified, c(TRUE, TRUE))
  expect_identical(git_easy_branch(NULL), "stable")
  expect_identical(z$g("branch", "--format=%(refname:short)"), "stable")
  for (r in result$remote)
    expect_identical(z$g("ls-remote", "--refs", r), paste0(id, "\trefs/heads/stable"))
})

test_that("first finish refuses mixed destinations without merging", {
  z <- rc_unpublished_work()
  rc_empty_remote(z, "lab")
  rc_empty_remote(z, "student")
  git_setup("lab", "student")
  z$g("push", "lab", "main")
  before <- z$g("rev-parse", "main")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) stop("unexpected prompt"),
                                  .package = "rcommons")
  expect_error(git_finish(), "Only some remotes are empty")
  expect_identical(git_easy_branch(NULL), "work")
  expect_identical(z$g("rev-parse", "main"), before)
  expect_length(z$g("ls-remote", "--refs", "student"), 0L)
})

test_that("first finish rechecks remote state after confirmation", {
  z <- rc_unpublished_work()
  rc_empty_remote(z)
  before <- z$g("rev-parse", "main")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    z$g("push", "origin", "main:refs/tags/other")
    TRUE
  }, .package = "rcommons")
  expect_error(git_finish(), "not empty")
  expect_identical(git_easy_branch(NULL), "work")
  expect_identical(z$g("rev-parse", "main"), before)
  expect_identical(z$g("ls-remote", "--refs", "origin"), paste0(before, "\trefs/tags/other"))
  expect_error(git_finish(), "Check remote")
})

test_that("first finish keeps the working branch on publication failure", {
  z <- rc_unpublished_work()
  rc_empty_remote(z)
  id <- z$g("rev-parse", "work")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) TRUE,
    rc_git_publish = function(...) stop("simulated push failure"), .package = "rcommons")
  expect_error(git_finish(), "simulated push failure")
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(z$g("rev-parse", "main"), id)
  expect_identical(z$g("rev-parse", "work"), id)
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
})

test_that("published trunk finishes normally without a first publication prompt", {
  z <- rc_unpublished_work()
  rc_empty_remote(z)
  z$g("push", "origin", "main")
  id <- z$g("rev-parse", "work")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) stop("unexpected prompt"),
                                  .package = "rcommons")
  expect_true(all(git_finish()$verified))
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(z$g("ls-remote", "--refs", "origin"), paste0(id, "\trefs/heads/main"))
})

test_that("first branch publishes only approved trunk to all empty destinations", {
  z <- rc_new_worktree()
  z$g("symbolic-ref", "HEAD", "refs/heads/trunk")
  rc_empty_remote(z, "lab")
  rc_empty_remote(z, "student")
  git_setup("lab", "student", trunk = "trunk")
  questions <- character()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    questions <<- c(questions, question)
    TRUE
  }, .package = "rcommons")
  expect_identical(git_easy_branch("work"), "work")
  expect_length(questions, 2L)
  expect_match(questions[2L], "Publish trunk to lab, student")
  for (remote in c("lab", "student"))
    expect_identical(z$g("ls-remote", "--refs", remote),
                     paste0(z$g("rev-parse", "HEAD"), "\trefs/heads/trunk"))
})

test_that("first branch refuses existing remote history before staging", {
  z <- rc_new_worktree()
  rc_empty_remote(z)
  seed <- file.path(z$d, "seed")
  z$run("git", c("init", "-q", seed))
  z$run("git", c("-C", seed, "commit", "--allow-empty", "-qm", "existing"))
  z$run("git", c("-C", seed, "push", z$g("remote", "get-url", "origin"), "HEAD:refs/heads/other"))
  testthat::local_mocked_bindings(rc_git_confirm = function(question) TRUE, .package = "rcommons")
  expect_error(git_easy_branch("work"), "origin is not empty")
  expect_length(z$g("ls-files"), 0L)
  expect_length(z$g("rev-parse", "--revs-only", "HEAD"), 0L)
})

test_that("first branch stops on trunk if the approved destination changes", {
  z <- rc_new_worktree()
  rc_empty_remote(z)
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    if (startsWith(question, "Publish")) z$g("remote", "remove", "origin")
    TRUE
  }, .package = "rcommons")
  expect_error(git_easy_branch("work"), "configuration.*changed")
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(z$g("log", "--format=%s"), "Initial project setup")
})

test_that("daily commands keep working, staged and committed files distinct", {
  z <- rc_collaboration()
  expect_equal(git_log()$subject, "initial test")
  expect_equal(git_log()$author, "Test Writer")
  expect_true(all(is.na(git_status(verbose = FALSE)$remotes$commit)))
  writeLines("second", "one")
  git_add("one")
  writeLines("third", "one")
  expect_identical(z$g("show", ":one"), "second")
  expect_error(git_restore("one"), "confirm")
  git_restore("one", confirm = TRUE)
  expect_equal(readLines("one"), "second")
  git_unstage("one")
  expect_length(z$g("diff", "--cached", "--name-only"), 0L)
  git_easy_branch("writer")
  expect_equal(readLines("one"), "second")
  expect_error(git_safe_merge(), "Commit")
  git_add("*")
  git_commit("on branch")
  expect_error(git_push_all(), "trunk")
  expect_equal(git_status(verbose = FALSE)$ahead, 1)
  expect_true(all(git_finish(verbose = FALSE)$verified))
  expect_identical(git_easy_branch(NULL), "main")
  expect_false("writer" %in% z$g("branch", "--format=%(refname:short)"))
  expect_equal(git_status(TRUE, verbose = FALSE)$remotes$vs_primary, rep("equal", 2))
  expect_error(git_branch_delete("main"), "trunk")
})

test_that("working branches are personal and explicit NULL only reports the branch", {
  rc_collaboration(remotes = FALSE)
  withr::local_envvar(c(USER = "sam", USERNAME = "other"))
  expect_identical(git_easy_branch(NULL), "main")
  expect_identical(git_easy_branch(), "sam_working")
  expect_identical(git_easy_branch("main"), "main")
  expect_identical(git_easy_branch(), "sam_working")
  expect_identical(git_easy_branch(NULL), "sam_working")
  Sys.unsetenv("USER")
  expect_identical(git_easy_branch(), "other_working")
  Sys.unsetenv("USERNAME")
  expect_error(git_easy_branch(), "supply a branch")
  expect_identical(git_easy_branch("main"), "main")
  Sys.setenv(USER = "bad name")
  expect_error(git_easy_branch())
  expect_identical(git_easy_branch(NULL), "main")
})

test_that("interactive commits use the prompt and cancellation preserves the index", {
  z <- rc_collaboration(remotes = FALSE)
  writeLines("staged", "one")
  git_add("one")
  if (!interactive()) expect_error(git_commit(), "Supply a commit message")
  expect_error(git_commit("  "), "cancelled")
  answer <- ""
  testthat::local_mocked_bindings(rc_git_prompt = function() answer, .package = "rcommons")
  expect_error(git_commit(), "cancelled")
  expect_identical(z$g("show", ":one"), "staged")
  expect_identical(git_log(1)$subject, "initial test")
  answer <- "Use the staged changes"
  git_commit()
  expect_identical(git_log(1)$subject, answer)
  expect_false("git_diff" %in% getNamespaceExports("rcommons"))
})

test_that("rebasing on another investigator preserves index, stash and untracked files", {
  z <- rc_collaboration()
  g <- z$g
  writeLines("unrelated", "old")
  g("stash", "push", "-u")
  old <- g("rev-parse", "refs/stash")
  git_easy_branch("writer")
  writeLines("work", "new")
  git_add("*")
  git_commit("local")
  other <- file.path(z$d, "other")
  z$run("git", c("clone", file.path(z$d, "lab"), other))
  writeLines("new", file.path(other, "theirs"))
  git_add("*", other)
  git_commit("other", other)
  git_push_all(other, verbose = FALSE)
  writeLines("staged", "one")
  git_add("one")
  writeLines("unstaged", "one")
  writeLines("untracked", "untracked")
  git_update_branch()
  expect_equal(g("show", ":one"), "staged")
  expect_equal(readLines("one"), "unstaged")
  expect_equal(readLines("untracked"), "untracked")
  expect_equal(g("rev-parse", "refs/stash"), old)
  expect_equal(g("rev-parse", "HEAD^"), g("rev-parse", "main"))
  expect_equal(git_log()$subject, c("local", "other", "initial test"))
  expect_equal(git_status(verbose = FALSE)$remotes$vs_primary, c("equal", "behind"))
})

test_that("push discovers a second remote and counts commits independently", {
  z <- rc_collaboration(remotes = FALSE)
  g <- z$g
  rc_empty_remote(z)
  git_setup("origin", verbose = FALSE)
  rc_empty_remote(z, "upstream")
  g("push", "upstream", "main")
  g("config", "branch.main.remote", "upstream")
  g("commit", "--allow-empty", "-m", "new")
  g("push", "origin", "main")
  old <- g("config", "rcommons.workflow")
  status <- git_status(fetch = TRUE, verbose = FALSE)$remotes
  expect_identical(status$remote, c("origin", "upstream"))
  expect_identical(status$role, c("primary", "excluded"))
  expect_true(is.na(status$commit[2]))
  expect_identical(g("config", "rcommons.workflow"), old)
  questions <- character()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    questions <<- c(questions, question)
    TRUE
  }, .package = "rcommons")
  log <- capture.output(result <- git_push_all(), type = "message")
  expect_true(any(grepl("origin verified, 0 commits pushed", log, fixed = TRUE)))
  expect_true(any(grepl("upstream verified, 1 commit pushed", log, fixed = TRUE)))
  expect_identical(result$commits_pushed, c(0L, 1L))
  expect_identical(result$remote, c("origin", "upstream"))
  expect_true(all(result$verified))
  expect_identical(g("config", "branch.main.remote"), "upstream")
  expect_match(g("config", "rcommons.workflow"), " main origin upstream$")
  expect_silent(again <- git_push_all(verbose = FALSE))
  expect_identical(again$commits_pushed, c(0L, 0L))
  expect_identical(questions, "Include upstream in future pushes?")
})

test_that("finish reviews a new destination once before merging and pushing", {
  z <- rc_unpublished_work()
  rc_empty_remote(z)
  z$g("push", "origin", "main")
  git_setup("origin", verbose = FALSE)
  rc_empty_remote(z, "student")
  z$g("push", "student", "main")
  z$g("commit", "--allow-empty", "-m", "second change")
  questions <- character()
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    expect_identical(git_easy_branch(NULL), "work")
    questions <<- c(questions, question)
    TRUE
  }, .package = "rcommons")
  result <- git_finish(verbose = FALSE)
  expect_identical(questions, "Include student in future pushes?")
  expect_identical(result$commits_pushed, c(2L, 2L))
  expect_identical(z$g("branch", "--format=%(refname:short)"), "main")
  for (r in c("origin", "student"))
    expect_identical(z$g("ls-remote", "--refs", r), paste0(z$g("rev-parse", "main"), "\trefs/heads/main"))
})

test_that("declining an extra destination keeps it visible and offline", {
  z <- rc_collaboration(remotes = FALSE)
  rc_empty_remote(z)
  git_setup("origin", verbose = FALSE)
  z$g("remote", "add", "extra", "https://user:secret@example.invalid/repo.git?token=private")
  old <- z$g("config", "rcommons.workflow")
  s <- git_status(fetch = TRUE, verbose = FALSE)$remotes
  expect_identical(s$role, c("primary", "excluded"))
  expect_identical(s$url[2L], "https://example.invalid/repo.git")
  expect_identical(s$error[2L], "")
  if (!interactive()) expect_error(git_push_all(), "interactively")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) FALSE, .package = "rcommons")
  log <- capture.output(result <- git_push_all(), type = "message")
  expect_false(any(grepl("secret|private", log)))
  expect_identical(result$remote, "origin")
  expect_identical(result$commits_pushed, 1L)
  expect_identical(z$g("config", "rcommons.workflow"), old)
})

test_that("removed and redirected remotes require renewed approval", {
  z <- rc_collaboration(remotes = FALSE)
  rc_empty_remote(z)
  rc_empty_remote(z, "other")
  git_setup("origin", "other", verbose = FALSE)
  old <- z$g("config", "rcommons.workflow")
  url <- z$g("remote", "get-url", "other")
  z$g("remote", "remove", "other")
  expect_identical(git_status(verbose = FALSE)$remotes$role, c("review", "removed"))
  accept <- FALSE
  testthat::local_mocked_bindings(rc_git_confirm = function(question) accept, .package = "rcommons")
  expect_null(git_push_all())
  expect_identical(z$g("config", "rcommons.workflow"), old)
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
  accept <- TRUE
  expect_identical(git_push_all()$remote, "origin")
  z$g("remote", "set-url", "origin", url)
  expect_identical(git_status(fetch = TRUE, verbose = FALSE)$remotes$role, "review")
  accept <- FALSE
  expect_null(git_push_all())
  expect_length(z$g("ls-remote", "--refs", "origin"), 0L)
  accept <- TRUE
  expect_identical(git_push_all()$commits_pushed, 1L)
  expect_identical(git_status(verbose = FALSE)$remotes$role, "primary")
})

test_that("changing a destination during review cancels before integration", {
  z <- rc_unpublished_work()
  url <- file.path(z$d, "lab#1")
  z$g("remote", "add", "origin", url)
  git_setup("origin", verbose = FALSE)
  expect_identical(git_status(verbose = FALSE)$remotes$url, url)
  z$g("remote", "add", "student", file.path(z$d, "student"))
  old <- z$g("config", "rcommons.workflow")
  refs <- z$g("show-ref")
  testthat::local_mocked_bindings(rc_git_confirm = function(question) {
    z$g("remote", "set-url", "student", file.path(z$d, "redirect"))
    TRUE
  }, .package = "rcommons")
  expect_error(git_finish(), "configuration changed during review")
  expect_identical(z$g("config", "rcommons.workflow"), old)
  expect_identical(z$g("show-ref"), refs)
  expect_identical(git_easy_branch(NULL), "work")
})

test_that("a new multi-remote plan requires approval and rejects divergent histories", {
  z <- rc_collaboration(remotes = FALSE)
  g <- z$g
  rc_empty_remote(z, "fork")
  rc_empty_remote(z)
  g("switch", "-c", "other")
  g("commit", "--allow-empty", "-m", "other change")
  g("push", "fork", "HEAD:refs/heads/main")
  g("switch", "main")
  g("commit", "--allow-empty", "-m", "lab change")
  g("push", "origin", "main")
  g("commit", "--allow-empty", "-m", "still local")
  before <- g("ls-remote", "--refs", "origin")
  expect_true(all(git_status(verbose = FALSE)$remotes$role == "excluded"))
  accept <- FALSE
  testthat::local_mocked_bindings(rc_git_confirm = function(question) accept, .package = "rcommons")
  expect_null(git_push_all())
  expect_false(any(startsWith(g("config", "--local", "--list"), "rcommons.workflow=")))
  accept <- TRUE
  expect_error(git_push_all(), "fork .*diverged")
  expect_identical(g("ls-remote", "--refs", "origin"), before)
  expect_match(g("config", "rcommons.workflow"), " main origin fork$")
})

test_that("a rejected second push preserves the branch and can be retried", {
  skip_on_os("windows")
  z <- rc_collaboration()
  hook <- file.path(z$d, "student", "hooks", "pre-receive")
  writeLines(c("#!/bin/sh", "exit 1"), hook)
  Sys.chmod(hook, "0755")
  git_easy_branch("writer")
  writeLines("work", "one")
  git_add("*")
  git_commit("local")
  problem <- tryCatch(git_finish(verbose = FALSE), rcommons_push_error = identity)
  expect_identical(problem$results$verified, c(TRUE, FALSE))
  expect_identical(problem$results$commits_pushed, c(1L, NA_integer_))
  expect_equal(z$g("rev-parse", "writer"), z$g("rev-parse", "main"))
  unlink(hook)
  expect_true(all(git_push_all(verbose = FALSE)$verified))
  git_branch_delete("writer")
})

test_that("unique collaborator history and changed push destinations block publication", {
  z <- rc_collaboration()
  g <- z$g
  writeLines("student", "one")
  git_add("*")
  git_commit("other")
  g("push", "student", "main")
  expect_error(git_push_all(verbose = FALSE), "ahead")
  expect_error(git_update_branch(), "ahead")
  g("remote", "set-url", "--push", "student", file.path(z$d, "lab"))
  expect_error(git_push_all(), "matching")
  g("config", "--unset", "remote.student.pushurl")
  g("remote", "set-url", "student", g("remote", "get-url", "lab"))
  expect_error(git_push_all(), "changed")
  expect_error(git_fork("example/fork"), "confirm")
})

test_that("tracked proposals require explicit approval and cannot redirect a configured clone", {
  z <- rc_collaboration()
  z$g("config", "--unset", "rcommons.workflow")
  git_setup("owner/demo", "student2/demo", share = TRUE, verbose = FALSE)
  z$g("config", "--unset", "rcommons.workflow")
  pending <- git_status(fetch = TRUE, verbose = FALSE)$remotes
  expect_setequal(pending$remote, c("lab", "student", "owner", "student2"))
  expect_true(all(pending$role == "excluded"))
  expect_true(all(is.na(pending$commit)))
  expect_message(invisible(utils::capture.output(git_setup())), "Review")
  expect_silent(plan <- git_setup(verbose = FALSE))
  expect_equal(unname(plan[1, "Primary"]), "owner/demo")
  git_setup(approve = TRUE, verbose = FALSE)
  writeLines(c("Primary: other/demo", "Trunk: main"), "rcommons-git.dcf")
  info <- git_status(verbose = FALSE)$remotes
  expect_equal(info$remote, c("owner", "student2", "lab", "student"))
  expect_equal(info$role, c("primary", "collaborator", "excluded", "excluded"))
})

test_that("checkpoint uses the catalog and refuses tag replacement", {
  z <- rc_collaboration()
  cfg <- rc_test_config()
  init(z$p, packages = character(), config = cfg, activate = FALSE, open = FALSE,
       template = NULL, git = FALSE)
  git_add("*")
  git_commit("catalog")
  git_push_all(verbose = FALSE)
  expect_true(all(git_checkpoint("v1", config = cfg, verbose = FALSE)$verified))
  expect_error(git_checkpoint("v1", config = cfg), "exists")
  expect_true(all(git_checkpoint("v1", config = cfg, retry = TRUE, verbose = FALSE)$verified))
})

test_that("a real rebase conflict keeps the stash and stops further operations", {
  z <- rc_collaboration()
  g <- z$g
  git_easy_branch("writer")
  writeLines("local", "one")
  git_add("*")
  git_commit("local")
  g("switch", "main")
  writeLines("competing change", "one")
  git_add("*")
  git_commit("competing")
  git_push_all(verbose = FALSE)
  git_easy_branch("writer")
  writeLines("save me", "notes")
  expect_error(git_update_branch(), "git stash apply --index")
  expect_error(git_safe_merge(), "Unfinished")
  expect_equal(g("show", "stash@{0}^3:notes"), "save me")
  g("rebase", "--abort")
  g("stash", "apply", "--index", "stash@{0}")
  expect_equal(readLines("notes"), "save me")
  expect_equal(readLines("one"), "local")
})

test_that("first publication to a single empty remote needs no collaboration setup", {
  z <- rc_collaboration()
  z$g("config", "--unset", "rcommons.workflow")
  z$g("remote", "remove", "lab")
  z$g("remote", "remove", "student")
  rc_empty_remote(z)
  expect_identical(git_status(verbose = FALSE)$remotes$role, "automatic")
  expect_true(git_push_all(verbose = FALSE)$verified)
  expect_match(z$g("config", "rcommons.workflow"), " main origin$")
  expect_equal(git_status(TRUE, verbose = FALSE)$vs_primary, "equal")
})
