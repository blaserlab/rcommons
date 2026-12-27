# Keep credentials and approval local. A checked-in DCF is only a proposal.
rc_git_root <- function(project) {
  p <- rc_normalize(rc_scalar_text(project, "project"), mustWork = TRUE)
  rc_normalize(rc_git(p, "rev-parse", "--show-toplevel"), mustWork = TRUE)
}

rc_git_name <- function(p, name, kind = "heads") {
  name <- rc_scalar_text(name, "name")
  if (startsWith(name, "-") || name == "HEAD") stop("Invalid Git name.")
  rc_git(p, "check-ref-format", paste0("refs/", kind, "/", name))
  name
}

rc_git_ref <- function(p, ref) {
  x <- rc_git(p, "for-each-ref", "--format=%(refname) %(objectname)", ref)
  hit <- x[startsWith(x, paste0(ref, " "))]
  if (length(hit)) substring(hit[1], nchar(ref) + 2L) else NA_character_
}

rc_git_current <- function(p) {
  # A symbolic HEAD has a branch name even before the first commit.
  x <- rc_git(p, "branch", "--show-current")
  if (!length(x) || !nzchar(x)) stop("Detached HEAD. Finish any rebase or switch to a branch.")
  x
}

rc_git_changes <- function(p) rc_git(p, "status", "--porcelain=v1", "--untracked-files=all")

rc_git_ready <- function(p, clean = FALSE) {
  for (state in c("rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD",
                  "REVERT_HEAD", "sequencer", "BISECT_LOG")) {
    path <- rc_git(p, "rev-parse", "--git-path", state)
    if (file.exists(file.path(p, path)) || (grepl("^/|^[A-Za-z]:", path) && file.exists(path)))
      stop("Unfinished Git operation (", state, "). Resolve or abort it first.")
  }
  if (clean && length(rc_git_changes(p))) stop("Commit or stash all changes first.")
}

rc_git_targets <- function(p, remotes) {
  vapply(remotes, function(r) {
    if (!grepl("^[A-Za-z0-9_][A-Za-z0-9_.-]*$", r)) stop("Invalid remote name.")
    url <- rc_git(p, "remote", "get-url", "--all", r)
    push <- rc_git(p, "remote", "get-url", "--push", "--all", r)
    if (length(url) != 1L || !identical(url, push) ||
        identical(rc_git(p, "config", "--default=false", "--bool", "--get",
                         paste0("remote.", r, ".mirror")), "true"))
      stop("Use one matching fetch and push URL per non-mirror remote: ", r)
    url
  }, character(1), USE.NAMES = FALSE)
}

rc_git_signature <- function(trunk, remotes, urls) {
  rc_manage("rc_git_hash", trunk = trunk, remotes = remotes, urls = urls)
}

rc_git_hash <- function(trunk, remotes, urls) {
  digest::digest(paste(c(trunk, remotes, urls), collapse = "\n"), algo = "sha256", serialize = FALSE)
}

rc_git_settings <- function(p) {
  entries <- rc_git(p, "config", "--local", "--list")
  entry <- entries[startsWith(entries, "rcommons.workflow=")]
  if (length(entry)) {
    fields <- strsplit(sub("^rcommons.workflow=", "", entry), " ", fixed = TRUE)[[1]]
    if (length(entry) != 1L || length(fields) < 3L || any(!nzchar(fields)))
      stop("Invalid local workflow. Review with git_setup().")
    return(list(entry = entry, trunk = fields[2], remotes = fields[-(1:2)], sig = fields[1]))
  }
  # A local choice must never imply approval of a remote.
  local <- entries[startsWith(entries, "rcommons.trunk=")]
  if (length(local) > 1L) stop("Multiple local trunk settings. Review rcommons.trunk.")
  list(entry = entry, trunk = sub("^rcommons.trunk=", "", local), remotes = character())
}

# Use local refs only. Do not infer a trunk from the current working branch.
rc_git_trunks <- function(p, primary, saved) {
  prefix <- if (length(primary)) paste0("refs/remotes/", primary, "/")
  refs <- rc_git(p, "for-each-ref", "--format=%(refname) %(symref)", "refs/heads/",
                 if (length(prefix)) paste0(prefix, "HEAD"))
  heads <- sub("^refs/heads/", "", sub(" .*$", "", refs[startsWith(refs, "refs/heads/")]))
  if (!length(heads)) return(rc_git(p, "branch", "--show-current"))
  if (length(saved) == 1L && saved %in% heads) return(saved)
  if (length(prefix)) {
    key <- paste0(prefix, "HEAD ", prefix)
    default <- substring(refs[startsWith(refs, key)], nchar(key) + 1L)
    if (length(default) == 1L && nzchar(default)) {
      if (default %in% heads) return(default)
      # A known remote default that isn't checked out needs explicit review.
      return(character())
    }
  }
  intersect(c("main", "master"), heads)
}

rc_git_trunk_prompt <- function(question) {
  if (!interactive()) stop(question, " Set trunk explicitly with git_setup(trunk = ...).",
                            call. = FALSE)
  trimws(readline(paste0(question, " [main/master, Enter cancels] ")))
}

rc_git_choose_trunk <- function(choices, saved) {
  reason <- if (length(saved)) paste0("Configured trunk ", saved, " is missing. ") else ""
  if (!length(choices))
    stop(reason, "Cannot identify a local trunk among existing refs. ",
         "Check out the primary default branch or use git_setup(trunk = ...) to select a branch.",
         call. = FALSE)
  if (length(choices) == 2L) {
    choice <- rc_git_trunk_prompt(paste0(reason, "Both main and master exist. Which is trunk?"))
    if (!choice %in% choices) stop("Trunk selection cancelled.", call. = FALSE)
    return(choice)
  }
  if (length(saved) && !identical(choices, saved) &&
      !rc_git_confirm(paste0(reason, "Use ", choices, " as trunk in this clone?")))
    stop("Trunk change cancelled. Kept the previous configuration.", call. = FALSE)
  choices
}

rc_git_save_workflow <- function(p, trunk, remotes, urls) {
  signature <- rc_git_signature(trunk, remotes, urls)
  rc_git(p, "config", "--local", "rcommons.workflow", paste(c(signature, trunk, remotes), collapse = " "))
}

git_setup <- function(primary = NULL, collaborators = character(), trunk = NULL,
                      project = getwd(), share = FALSE, approve = FALSE, verbose = TRUE) {
  p <- rc_git_root(project)
  proposal <- file.path(p, "rcommons-git.dcf")
  from_file <- is.null(primary) && file.exists(proposal)
  if (from_file) {
    d <- read.dcf(proposal, fields = c("Primary", "Collaborators", "Trunk"))
    if (nrow(d) != 1L) stop("Expected one repository plan.")
    primary <- d[1, 1]
    trunk <- d[1, 3]
    collaborators <- if (is.na(d[1, 2])) character() else strsplit(d[1, 2], "[ ,]+")[[1]]
    if (!isTRUE(approve)) {
      if (verbose) {
        message("Review this proposal. Run git_setup(approve = TRUE) to accept it locally.")
        print(d)
      }
      return(invisible(d))
    }
    if (!all(grepl("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", c(primary, collaborators))))
      stop("Shared proposals require GitHub owner/repository names.")
  }
  if (!is.null(trunk)) trunk <- rc_git_name(p, trunk)
  if (!is.character(collaborators) || anyNA(collaborators) || any(!nzchar(collaborators)))
    stop("Supply collaborator names or URLs.")
  known <- rc_git(p, "remote")
  if (is.null(primary) && !length(collaborators) && !share && !is.null(trunk)) {
    # A trunk-only correction must not drop collaborators or approve changed URLs.
    settings <- rc_git_settings(p)
    if (length(settings$entry)) {
      remotes <- settings$remotes
      if (!all(remotes %in% known)) stop("Review removed destinations with git_setup() first.")
      urls <- rc_git_targets(p, remotes)
      if (!identical(rc_git_signature(settings$trunk, remotes, urls), settings$sig))
        stop("Remote URL changed. Review destinations with git_setup() first.")
      rc_git_save_workflow(p, trunk, remotes, urls)
      if (verbose) message("Trunk ", trunk, " | kept destinations ", paste(remotes, collapse = ", "))
      return(invisible(list(trunk = trunk, remotes = remotes)))
    }
  }
  if (is.null(primary) && !length(known) && !length(collaborators) && !share) {
    settings <- rc_git_settings(p)
    if (length(settings$entry)) stop("Review removed destinations with git_status() first.")
    if (is.null(trunk))
      trunk <- rc_git_choose_trunk(rc_git_trunks(p, character(), settings$trunk), settings$trunk)
    rc_git(p, "config", "--local", "rcommons.trunk", trunk)
    if (verbose) message("Local trunk ", trunk)
    return(invisible(list(trunk = trunk, remotes = character())))
  }
  if (is.null(primary)) primary <- "origin"
  specs <- c(rc_scalar_text(primary, "primary"), collaborators)
  github <- grepl("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", specs) & !specs %in% known
  if (from_file && !all(github)) stop("Ambiguous remote names in proposal.")
  if (share && (!all(github) || file.exists(proposal) || isTRUE(nzchar(Sys.readlink(proposal), keepNA=TRUE))))
    stop("Sharing requires GitHub owner/repository names and a new rcommons-git.dcf.")
  remotes <- character()
  for (i in seq_along(specs)) {
    s <- specs[i]
    add <- FALSE
    if (s %in% known) {
      r <- s
    } else {
      url <- if (github[i]) paste0("https://github.com/", s) else if (dir.exists(s))
        rc_normalize(s, mustWork = TRUE) else s
      if (!dir.exists(url) && !grepl("^(https://|ssh://|git@)", url))
        stop("Use an existing remote, GitHub owner/repository, URL or directory.")
      existing <- vapply(known, function(x) rc_git(p, "remote", "get-url", x), character(1))
      key <- function(x) sub("[.]git$", "", sub("^git@github.com:", "https://github.com/", x))
      match_url <- match(key(url), key(existing))
      if (!is.na(match_url)) r <- known[match_url] else {
        r <- if (github[i]) sub("/.*", "", s) else paste0("rc", i)
        if (r %in% known) stop("Remote already points elsewhere: ", r)
        add <- TRUE
      }
    }
    # Resolve ambiguity before adding any requested destinations.
    if (i == 1L && is.null(trunk)) {
      saved <- rc_git_settings(p)$trunk
      choices <- rc_git_trunks(p, r, saved)
      review <- length(choices) > 1L || (length(saved) && !identical(saved, choices))
      if (review) before <- rc_git(p, "config", "--list")
      trunk <- rc_git_choose_trunk(choices, saved)
      if (review && (!identical(rc_git(p, "config", "--list"), before) ||
                     !identical(rc_git_trunks(p, r, saved), choices)))
        stop("Git configuration or branches changed while choosing trunk. Review git_status().")
    }
    if (add) {
      rc_git(p, "remote", "add", r, url)
      known <- c(known, r)
    }
    remotes <- c(remotes, r)
  }
  urls <- rc_git_targets(p, remotes)
  if (anyDuplicated(urls)) stop("Duplicate Git destination.")
  rc_git_save_workflow(p, trunk, remotes, urls)
  if (share) write.dcf(data.frame(Primary = primary, Collaborators = paste(collaborators, collapse = ","),
                                  Trunk = trunk), file = proposal)
  if (verbose) message("Trunk ", trunk, " | primary ", remotes[1], " | push to ", paste(remotes, collapse=", "))
  invisible(list(trunk = trunk, remotes = remotes))
}

# Read local configuration without contacting a remote. Keep the original
# signature format so existing clones retain their approval and fetch cache.
rc_git_inventory <- function(p, resolve = TRUE) {
  settings <- rc_git_settings(p)
  entry <- settings$entry
  known <- rc_git(p, "remote")
  proposal <- !length(entry) && file.exists(file.path(p, "rcommons-git.dcf"))
  saved <- settings$remotes
  primary <- intersect(saved, known)
  if (!length(primary)) primary <- if ("origin" %in% known) "origin" else known
  choices <- rc_git_trunks(p, utils::head(primary, 1L), settings$trunk)
  unresolved <- length(choices) != 1L ||
    (length(settings$trunk) && !identical(settings$trunk, choices))
  trunk <- if (length(settings$trunk)) settings$trunk else if (!unresolved) choices else NA_character_
  errors <- rep("", length(known))
  urls <- vapply(seq_along(known), function(i) {
    tryCatch(rc_git_targets(p, known[i]), error = function(e) {
      errors[i] <<- conditionMessage(e)
      NA_character_
    })
  }, character(1))
  missing <- setdiff(saved, known)
  automatic <- !length(entry) && !proposal && length(known) == 1L
  selected <- if (automatic) known else saved
  targets <- urls[match(selected, known)]
  sig <- if (!is.na(trunk) && !anyNA(targets)) rc_git_signature(trunk, selected, targets)
  changed <- length(entry) && !identical(sig, settings$sig)
  x <- list(p = p, trunk = trunk, known = known, urls = urls, errors = errors,
            selected = selected, missing = missing, extra = setdiff(known, selected),
            changed = changed, proposal = proposal, automatic = automatic, sig = sig,
            entry = entry, choices = choices, unresolved = unresolved)
  if (!resolve || !unresolved) return(x)
  if (proposal || changed)
    stop("Review trunk and destinations with git_setup() before continuing.", call. = FALSE)
  choice <- rc_git_choose_trunk(choices, settings$trunk)
  if (!identical(rc_git_inventory(p, resolve = FALSE), x))
    stop("Git configuration or branches changed while choosing trunk. Review git_status().")
  # Only re-sign a previously verified workflow. Never approve new URLs here.
  if (length(entry)) rc_git_save_workflow(p, choice, saved, targets)
  else rc_git(p, "config", "--local", "rcommons.trunk", choice)
  rc_git_inventory(p, resolve = FALSE)
}

rc_git_plan <- function(p, x = rc_git_inventory(p)) {
  remotes <- x$selected
  if (x$proposal || (!length(remotes) && length(x$known)))
    stop("Review destinations with git_setup() first.")
  if (length(x$missing)) stop("Approved remote removed. Review with git_setup().")
  invalid <- which(nzchar(x$errors) & x$known %in% remotes)
  if (length(invalid)) stop(x$errors[invalid[1]], call. = FALSE)
  if (x$changed) stop("Remote URL changed. Review with git_setup().")
  list(p = p, trunk = x$trunk, remotes = remotes, ref = paste0("refs/heads/", x$trunk),
       cache = if (length(remotes)) paste0("refs/rcommons/", x$sig, "/", remotes) else character(),
       known = x$known)
}

# Redact URL credentials and query strings in the console and status table.
rc_git_display_url <- function(url) {
  network <- grepl("^[[:alpha:]][[:alnum:]+.-]*://", url)
  url[network] <- sub("[?#].*$", "", url[network])
  url <- sub("^([^:]+://)[^/]*@", "\\1", url)
  gsub("[[:cntrl:]]", "?", url)
}

rc_git_review <- function(x) {
  p <- x$p
  if (x$proposal) stop("Review the shared proposal with git_setup() first.")
  if (!length(x$extra) && !x$changed && !x$automatic) return(rc_git_plan(p, x))
  selected <- intersect(x$selected, x$known)
  extra <- x$extra
  if (!length(selected) && length(extra)) {
    selected <- if ("origin" %in% extra) "origin" else extra[1L]
    extra <- setdiff(extra, selected)
  }
  describe <- function(r) paste0(r, "  ", rc_git_display_url(x$urls[match(r, x$known)]))
  invalid <- which(nzchar(x$errors) & x$known %in% selected)
  if (length(invalid)) stop(x$errors[invalid[1L]], call. = FALSE)
  if (anyDuplicated(x$urls[match(selected, x$known)]))
    stop("Remote configuration changed. Duplicate Git destination.")
  if (length(x$missing)) message("Approved remote removed: ", paste(x$missing, collapse = ", "))
  else if (x$changed) message("Approved remote URL changed. Review all destinations.")
  review <- x$changed || (!length(x$entry) && !x$automatic)
  if (review || length(extra)) {
    if (length(selected))
      message("Destinations for ", x$trunk, " (primary first):\n", paste(describe(selected), collapse = "\n"))
    if (review) {
      question <- if (length(selected)) "Approve these destinations for future pushes?" else
        "Clear the previous approval and continue without remotes?"
      if (!rc_git_confirm(question)) {
        message("Cancelled. Kept the previous workflow.")
        return(NULL)
      }
    }
    for (r in extra) {
      i <- match(r, x$known)
      if (nzchar(x$errors[i])) {
        message("Excluded ", r, ". ", x$errors[i])
        next
      }
      message("Additional remote: ", describe(r))
      if (rc_git_confirm(paste0("Include ", r, " in future pushes?"))) {
        selected <- c(selected, r)
      } else message("Skipping ", r, " for this push.")
    }
    if (!identical(rc_git_inventory(p, resolve = FALSE), x))
      stop("Git configuration changed during review. Run git_status() and retry.")
  }
  if (!length(selected)) {
    rc_git(p, "config", "--local", "--unset", "rcommons.workflow")
  } else if (review || x$automatic || !identical(selected, x$selected)) {
    urls <- x$urls[match(selected, x$known)]
    if (anyDuplicated(urls)) stop("Duplicate Git destination.")
    rc_git_save_workflow(p, x$trunk, selected, urls)
  }
  rc_git_plan(p)
}

rc_git_relation <- function(p, x, y) {
  if (anyNA(c(x, y))) return("unknown")
  if (x == y) return("equal")
  n <- strsplit(rc_git(p, "rev-list", "--left-right", "--count", paste0(x, "...", y)), "[[:space:]]+")[[1]]
  if (n[1] == "0") "behind" else if (n[2] == "0") "ahead" else "diverged"
}

rc_git_inspect <- function(plan, fetch = TRUE, strict = TRUE, allow_empty = FALSE) {
  p <- plan$p
  errors <- rep("", length(plan$remotes))
  empty <- rep(FALSE, length(plan$remotes))
  ids <- vapply(seq_along(plan$remotes), function(i) {
    tryCatch({
      if (fetch && allow_empty && !length(rc_git(p, "ls-remote", "--refs", plan$remotes[i]))) {
        empty[i] <<- TRUE
        return(NA_character_)
      }
      if (fetch) rc_git(p, "fetch", "--no-tags", "--no-recurse-submodules", plan$remotes[i],
                        paste0("+", plan$ref, ":", plan$cache[i]))
      rc_git_ref(p, plan$cache[i])
    }, error = function(e) {
      errors[i] <<- conditionMessage(e)
      NA_character_
    })
  }, character(1))
  state <- vapply(ids, function(x) rc_git_relation(p, x, ids[1]), character(1), USE.NAMES = FALSE)
  state[empty] <- "empty"
  out <- data.frame(remote = plan$remotes, commit = ids, vs_primary = state, error = errors)
  bad <- which(!state %in% c("equal", "behind", "empty"))
  if (strict && length(bad)) stop("Check remote ", out$remote[bad[1]], " (", state[bad[1]],
                                  "). ", errors[bad[1]], " Run git_status(fetch = TRUE).")
  out
}

git_status <- function(fetch = FALSE, project = getwd(), verbose = TRUE) {
  p <- rc_git_root(project)
  x <- rc_git_inventory(p, resolve = FALSE)
  fetch <- rc_scalar_flag(fetch, "fetch")
  # Never fetch a newly discovered or redirected destination just to list it.
  active <- if (x$unresolved || x$changed || x$proposal || is.null(x$sig)) character() else x$selected
  if (length(active)) {
    info <- rc_git_inspect(rc_git_plan(p, x), fetch, FALSE, allow_empty = TRUE)
    info$role <- c(if (x$automatic) "automatic" else "primary", rep("collaborator", length(active) - 1L))
  } else {
    info <- data.frame(remote = character(), commit = character(), vs_primary = character(),
                       error = character(), role = character())
  }
  other <- setdiff(union(x$known, x$missing), active)
  if (length(other)) {
    role <- ifelse(other %in% x$missing, "removed",
                   ifelse(other %in% x$selected, "review", "excluded"))
    errors <- x$errors[match(other, x$known)]
    errors[is.na(errors)] <- ""
    info <- rbind(info, data.frame(remote = other, commit = NA_character_,
                                  vs_primary = "unknown", error = errors, role = role))
  }
  info$url <- rc_git_display_url(x$urls[match(info$remote, x$known)])
  info <- info[c("remote", "role", "url", "vs_primary", "commit", "error")]
  local <- if (x$unresolved) NA_character_ else rc_git_ref(p, paste0("refs/heads/", x$trunk))
  branch <- rc_git(p, "branch", "--show-current")
  changes <- rc_git_changes(p)
  head <- rc_git(p, "rev-parse", "--revs-only", "HEAD")
  counts <- if (length(head) && !is.na(local)) {
    as.integer(strsplit(rc_git(p, "rev-list", "--left-right", "--count", paste0(head, "...", local)), "[[:space:]]+")[[1]])
  } else c(NA_integer_, NA_integer_)
  result <- list(branch = branch, ahead = counts[1], behind = counts[2], trunk = x$trunk, local = local, changes = changes,
                 vs_primary = rc_git_relation(p, local, info$commit[1]), remotes = info, fetched = fetch)
  if (verbose) {
    if (x$unresolved) {
      message("Branch ", paste(branch, collapse=""), " | ",
              if (!is.na(x$trunk)) paste0("Configured trunk ", x$trunk, " is missing. ")
              else if (length(x$choices) == 2L) "Both main and master exist. "
              else "No local trunk identified. ",
              "Review with git_setup(trunk = ...).")
    } else {
      message("Branch ", paste(branch, collapse=""), " | ", x$trunk, " vs primary: ", result$vs_primary,
              if (!fetch) " (cached)" else "")
      if (!anyNA(counts))
        message("Working branch vs trunk: ", counts[1], " ahead, ", counts[2], " behind")
    }
    if (length(changes)) message(paste(changes, collapse="\n")) else message("Working tree clean.")
    if (nrow(info)) {
      display <- info
      display$commit <- substr(display$commit, 1L, 10L)
      if (!any(nzchar(display$error))) display$error <- NULL
      print(display, row.names = FALSE)
    }
    if (x$proposal) message("Review the shared proposal with git_setup().")
    else if (x$changed || length(x$extra))
      message("Review destinations with git_setup() or at the next push.")
  }
  invisible(result)
}

rc_git_paths <- function(files) {
  if (!is.character(files) || !length(files) || anyNA(files) || any(!nzchar(files)))
    stop("Supply one or more paths relative to the repository root.")
  files
}

git_add <- function(files, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  files <- rc_git_paths(files)
  if (identical(files, "*")) rc_git(p, "add", "--all", "--", ".") else
    rc_git(p, "add", "--", files)
  if (verbose) message("Staged changes for ", paste(files, collapse = ", "))
  invisible(rc_git_changes(p))
}

git_unstage <- function(files, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  files <- rc_git_paths(files)
  if (length(rc_git(p, "rev-parse", "--revs-only", "HEAD")))
    rc_git(p, "restore", "--staged", "--", files) else
    rc_git(p, "rm", "--cached", "-r", "--", files)
  if (verbose) message("Unstaged changes for ", paste(files, collapse = ", "))
  invisible(rc_git_changes(p))
}

rc_git_prompt <- function() {
  if (!interactive()) stop("Supply a commit message in non-interactive sessions.", call. = FALSE)
  readline("Commit message (blank to cancel): ")
}

git_commit <- function(message = NULL, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  if (is.null(message)) message <- rc_git_prompt()
  if (is.character(message) && length(message) == 1L && !is.na(message) && !nzchar(trimws(message)))
    stop("Commit cancelled. Staged changes are unchanged.", call. = FALSE)
  rc_git(p, "commit", "-m", rc_scalar_text(message, "message"))
  id <- rc_git(p, "rev-parse", "HEAD")
  if (verbose) base::message("Committed ", substr(id, 1L, 12L))
  invisible(id)
}

git_restore <- function(files, project = getwd(), confirm = FALSE, verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  if (!isTRUE(confirm)) stop("Discard unstaged edits only with confirm = TRUE.")
  p <- rc_git_root(project)
  rc_git_ready(p)
  rc_git(p, "--literal-pathspecs", "restore", "--worktree", "--", rc_git_paths(files))
  if (verbose) message("Restored working files for ", paste(files, collapse = ", "))
  invisible(rc_git_changes(p))
}

git_log <- function(n = 10L, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  if (!is.numeric(n) || length(n) != 1L || !is.finite(n) || n < 1 || n > .Machine$integer.max || n != floor(n))
    stop("n must be a positive integer.")
  x <- rc_git(rc_git_root(project), "log", "-n", as.character(as.integer(n)),
              "--format=%H%x09%aI%x09%an%x09%s")
  if (verbose) message("Read ", length(x), " commits.")
  data.frame(commit = sub("\t.*", "", x), date = sub("^[^\t]*\t([^\t]*).*", "\\1", x),
             author = sub("^([^\t]*\t){2}([^\t]*).*", "\\2", x),
             subject = sub("^([^\t]*\t){3}", "", x))
}

# Preserve the exact stash across failures. Never pop a pre-existing stash.
rc_git_save <- function(p) {
  if (!length(rc_git_changes(p))) return(NULL)
  old <- rc_git_ref(p, "refs/stash")
  rc_git(p, "stash", "push", "--include-untracked", "-m", "rcommons update")
  id <- rc_git_ref(p, "refs/stash")
  if (is.na(id) || identical(old, id)) stop("Could not save local changes.")
  id
}

rc_git_reapply <- function(p, id) {
  if (is.null(id)) return(invisible(NULL))
  rc_git(p, "stash", "apply", "--index", id)
  if (identical(rc_git_ref(p, "refs/stash"), id)) rc_git(p, "stash", "drop", "stash@{0}")
}

rc_git_refresh <- function(plan, create = NULL, remote = rc_git_inspect(plan)) {
  p <- plan$p
  rc_git_ready(p)
  branch <- rc_git_current(p)
  trunk <- plan$trunk
  local <- rc_git_ref(p, plan$ref)
  if (is.na(local)) stop("Create or check out local trunk ", trunk, " first.")
  target <- if (nrow(remote)) remote$commit[1] else local
  direction <- rc_git_relation(p, local, target)
  if (direction == "diverged" && branch != trunk)
    stop("Local trunk diverged. Review it and run git_update_branch() on ", trunk, " first.")
  id <- rc_git_save(p)
  tryCatch({
    rc_git_ready(p, TRUE)
    if (direction == "behind") {
      if (branch != trunk) rc_git(p, "switch", trunk)
      rc_git(p, "merge", "--ff-only", target)
    } else if (direction == "diverged") {
      rc_git(p, "-c", "rebase.updateRefs=false", "rebase", target)
    }
    if (!is.null(create)) {
      rc_git(p, "switch", "-c", create, plan$ref)
    } else if (branch != trunk) {
      if (rc_git_current(p) != branch) rc_git(p, "switch", branch)
      rc_git(p, "-c", "rebase.updateRefs=false", "rebase", plan$ref)
    }
  }, error = function(e) {
    stop(conditionMessage(e), "\nCheck git status. For a rebase, resolve and stage files, then run ",
         "git rebase --continue or git rebase --abort.",
         if (!is.null(id)) paste0("\nAfter returning to ", branch,
           ", recover saved edits with git stash apply --index ", id), call. = FALSE)
  })
  tryCatch(rc_git_reapply(p, id), error = function(e)
    stop("Stash restoration incomplete. Inspect git status before retrying. Saved stash ", id,
         "\n", conditionMessage(e), call. = FALSE))
  invisible(rc_git_current(p))
}

rc_git_confirm <- function(question) {
  if (!interactive())
    stop("Confirmation required. Run this step interactively. ", question, call. = FALSE)
  tolower(trimws(readline(paste0(question, " [y/N] ")))) %in% c("y", "yes")
}

rc_git_check_empty_remotes <- function(plan) {
  for (remote in plan$remotes) {
    if (length(rc_git(plan$p, "ls-remote", "--refs", remote)))
      stop("Remote ", remote, " is not empty. Inspect its history before proceeding.",
           call. = FALSE)
  }
}

# An unborn HEAD can also be an orphan in a repository with existing history.
# Only offer a first commit on the configured trunk of a new repository.
rc_git_first_branch <- function(plan, branch, verbose) {
  p <- plan$p
  trunk <- plan$trunk
  if (branch == trunk || startsWith(branch, paste0(trunk, "/")) ||
      startsWith(trunk, paste0(branch, "/")))
    stop("Choose a working branch distinct from ", trunk, ".", call. = FALSE)
  check_new <- function() {
    if (rc_git_current(p) != trunk ||
        length(rc_git(p, "for-each-ref", "--count=1", "--format=%(refname)")))
      stop("Automatic setup requires a new repository on ", trunk,
           " with no existing refs. Check the branch and repository history.", call. = FALSE)
  }
  check_new()
  changes <- rc_git_changes(p)
  if (!length(changes))
    stop("No files to commit. Save project files or check .gitignore first.", call. = FALSE)
  message("No commits exist on ", trunk, ". An initial commit is required before creating ",
          branch, ".")
  message(paste(utils::head(changes, 10L), collapse = "\n"))
  if (length(changes) > 10L)
    message("... and ", length(changes) - 10L, " more. Review all files with git_status().")
  if (!rc_git_confirm("Stage all project files and create an initial commit?")) {
    if (verbose) message("Cancelled. No changes staged or committed.")
    return(invisible(NULL))
  }
  # Do not start unrelated history or silently approve changed destinations.
  if (!identical(rc_git_plan(p), plan)) stop("Git configuration changed. Review it again.")
  rc_git_check_empty_remotes(plan)
  check_new()
  rc_git_ready(p)
  if (!identical(rc_git_changes(p), changes)) stop("Project files changed. Review them again.")
  git_add("*", project = p, verbose = verbose)
  id <- git_commit("Initial project setup", project = p, verbose = verbose)
  # After switching to a working branch, HEAD no longer identifies a
  # nonstandard initial branch in a repository without a saved workflow.
  if (!trunk %in% c("main", "master") && !length(rc_git_settings(p)$entry))
    rc_git(p, "config", "--local", "rcommons.trunk", trunk)

  if (length(plan$remotes)) {
    question <- paste0("Publish ", trunk, " to ", paste(plan$remotes, collapse = ", "), "?")
    if (rc_git_confirm(question)) {
      if (!identical(rc_git_plan(p), plan) || !identical(rc_git_ref(p, plan$ref), id))
        stop("Git configuration or trunk changed. Review before publishing.")
      rc_git_check_empty_remotes(plan)
      git_push_all(project = p, verbose = verbose)
    } else if (verbose) {
      message("Kept the commit local. Use git_finish() when ready to publish, ",
              "or run git_push_all() from ", trunk, " before updating.")
    }
  }
  # A normal refresh would try to fetch a branch that may still be unpublished.
  if (rc_git_current(p) != trunk || !identical(rc_git_ref(p, plan$ref), id))
    stop("Branch changed during setup. Review git_status() before switching.")
  rc_git(p, "switch", "-c", branch, plan$ref)
  if (verbose) message("Created and switched to ", branch)
  invisible(branch)
}

git_easy_branch <- function(branch = paste0(Sys.getenv("USER"), "_working"),
                            project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  if (missing(branch) && !nzchar(trimws(Sys.getenv("USER")))) {
    user <- Sys.getenv("USERNAME")
    if (!nzchar(trimws(user))) stop("Set USER or supply a branch name.", call. = FALSE)
    branch <- paste0(user, "_working")
  }
  if (is.null(branch)) return(rc_git_current(p))
  rc_git_ready(p)
  branch <- rc_git_name(p, branch)
  if (!is.na(rc_git_ref(p, paste0("refs/heads/", branch)))) {
    rc_git(p, "switch", branch)
    if (verbose) message("Switched to ", branch)
    return(invisible(branch))
  }
  plan <- rc_git_plan(p)
  if (!length(rc_git(p, "rev-parse", "--revs-only", "HEAD")))
    return(rc_git_first_branch(plan, branch, verbose))
  rc_git_refresh(plan, branch)
  if (verbose) message("Created and switched to ", branch)
  invisible(branch)
}

git_update_branch <- function(project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  branch <- rc_git_refresh(rc_git_plan(rc_git_root(project)))
  if (verbose) message("Updated ", branch)
  invisible(branch)
}

git_safe_merge <- function(branch = NULL, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  rc_git_ready(p, TRUE)
  plan <- rc_git_plan(p)
  if (is.null(branch)) branch <- rc_git_current(p)
  branch <- rc_git_name(p, branch)
  if (branch == plan$trunk || is.na(rc_git_ref(p, paste0("refs/heads/", branch))))
    stop("Select an existing working branch distinct from trunk.")
  if (rc_git_current(p) != branch) rc_git(p, "switch", branch)
  rc_git_integrate(plan, branch, verbose)
}

rc_git_integrate <- function(plan, branch, verbose, remote = rc_git_inspect(plan)) {
  p <- plan$p
  rc_git_refresh(plan, remote = remote)
  rc_git_ready(p, TRUE)
  rc_git(p, "switch", plan$trunk)
  rc_git(p, "merge", "--ff-only", paste0("refs/heads/", branch))
  if (verbose) message("Integrated ", branch, " into ", plan$trunk)
  invisible(rc_git(p, "rev-parse", "HEAD"))
}

git_branch_delete <- function(branch, project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  rc_git_ready(p)
  plan <- rc_git_plan(p)
  branch <- rc_git_name(p, branch)
  if (branch == plan$trunk || rc_git_current(p) != plan$trunk)
    stop("Delete only working branches from trunk.")
  if (!rc_git_relation(p, rc_git_ref(p, paste0("refs/heads/", branch)),
                       rc_git_ref(p, plan$ref)) %in% c("equal", "behind"))
    stop("Branch is missing or has unmerged commits. Keeping it.")
  rc_git(p, "branch", "-d", "--", branch)
  if (verbose) message("Deleted local branch ", branch)
  invisible(branch)
}

rc_git_remote_id <- function(p, remote, ref) {
  x <- rc_git(p, "ls-remote", "--refs", remote, ref)
  x <- x[endsWith(x, paste0("\t", ref))]
  if (length(x)) sub("\t.*", "", x[1]) else NA_character_
}

rc_git_publish <- function(plan, id, ref, verbose) {
  result <- data.frame(remote = plan$remotes, verified = FALSE, error = "Skipped")
  branch <- startsWith(ref, "refs/heads/")
  if (branch) result$commits_pushed <- NA_integer_
  for (i in seq_along(plan$remotes)) {
    r <- plan$remotes[i]
    result$error[i] <- tryCatch({
      before <- rc_git_remote_id(plan$p, r, ref)
      count <- 0L
      if (!identical(before, id)) {
        if (branch) {
          range <- if (is.na(before)) id else paste0(before, "..", id)
          count <- as.integer(rc_git(plan$p, "rev-list", "--count", range))
        }
        rc_git(plan$p, "-c", "push.followTags=false", "push", "--no-recurse-submodules",
               r, paste0(id, ":", ref))
      }
      if (!identical(rc_git_remote_id(plan$p, r, ref), id)) stop("Verification failed.")
      result$verified[i] <- TRUE
      if (branch) result$commits_pushed[i] <- count
      ""
    }, error = conditionMessage)
    if (verbose) {
      if (!result$verified[i]) message(r, " failed: ", result$error[i])
      else if (branch) {
        n <- result$commits_pushed[i]
        message(r, " verified, ", n, if (n == 1L) " commit pushed" else " commits pushed")
      } else message(r, " verified")
    }
    if (!result$verified[i] && i == 1L) break
  }
  if (!all(result$verified)) {
    msg <- paste0("Incomplete push. Verified: ", paste(result$remote[result$verified], collapse=", "),
                  ". Unverified: ", paste(result$remote[!result$verified], collapse=", "),
                  ". Fix access or divergence and retry. ", paste(result$error, collapse=" "))
    stop(errorCondition(msg, class = "rcommons_push_error", results = result))
  }
  invisible(result)
}

git_push_all <- function(project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  rc_git_ready(p, TRUE)
  x <- rc_git_inventory(p)
  if (!length(x$known) && !length(x$missing)) stop("Configure a remote first.")
  if (rc_git_current(p) != x$trunk) stop("Switch to trunk before pushing.")
  id <- rc_git_ref(p, paste0("refs/heads/", x$trunk))
  if (is.na(id)) stop("Create an initial commit before pushing.", call. = FALSE)
  plan <- rc_git_review(x)
  if (is.null(plan)) return(invisible(NULL))
  if (!length(plan$remotes)) stop("Configure a remote first.")
  rc_git_push_current(plan, id, verbose)
}

rc_git_push_current <- function(plan, id, verbose) {
  p <- plan$p
  rc_git_ready(p, TRUE)
  if (!identical(rc_git_plan(p), plan) || rc_git_current(p) != plan$trunk ||
      !identical(rc_git_ref(p, plan$ref), id))
    stop("Git configuration or trunk changed. Review git_status() before pushing.")
  info <- rc_git_inspect(plan, allow_empty = TRUE)
  if (info$vs_primary[1] != "empty" && !rc_git_relation(p, id, info$commit[1]) %in% c("equal", "ahead"))
    stop("Update trunk with git_update_branch() before pushing.")
  rc_git_push_verified(plan, id, verbose)
}

rc_git_push_verified <- function(plan, id, verbose) {
  result <- rc_git_publish(plan, id, plan$ref, verbose)
  final <- rc_git_inspect(plan)
  if (!all(final$commit == id)) stop("Remote changed during verification. Inspect git_status(fetch = TRUE).")
  invisible(result)
}

git_finish <- function(project = getwd(), verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  branch <- rc_git_current(p)
  x <- rc_git_inventory(p)
  rc_git_ready(p, TRUE)
  branch <- rc_git_name(p, branch)
  work_ref <- paste0("refs/heads/", branch)
  work <- rc_git_ref(p, work_ref)
  trunk <- rc_git_ref(p, paste0("refs/heads/", x$trunk))
  if (branch == x$trunk || is.na(work))
    stop("Select an existing working branch distinct from trunk.")
  if (is.na(trunk)) stop("Create or check out local trunk ", x$trunk, " first.")
  plan <- rc_git_review(x)
  if (is.null(plan)) return(invisible(NULL))
  local_only <- !length(plan$remotes)
  if (x$changed || length(x$extra)) {
    rc_git_ready(p, TRUE)
    if (plan$trunk != x$trunk || rc_git_current(p) != branch ||
        !identical(rc_git_ref(p, work_ref), work) || !identical(rc_git_ref(p, plan$ref), trunk))
      stop("Branches changed. Review git_status() before finishing.")
  }

  # Inspect before touching either branch. A missing trunk or failed fetch
  # on a populated remote is never permission to start a new history.
  remote <- rc_git_inspect(plan, allow_empty = TRUE)
  empty <- remote$vs_primary == "empty"
  if (any(empty) && !all(empty))
    stop("Only some remotes are empty. Review all destinations before finishing.", call. = FALSE)
  first <- !local_only && all(empty)
  if (local_only || first) {
    if (local_only) {
      message("No remote repository configured.")
      question <- paste0("Merge ", branch, " into ", plan$trunk, " and finish locally?")
    } else {
      destinations <- paste(plan$remotes, collapse = ", ")
      message(if (length(empty) == 1L) "Empty remote: " else "Empty remotes: ", destinations)
      question <- paste0("Merge ", branch, " into ", plan$trunk, " and publish ",
                         plan$trunk, " to ", destinations, "?")
    }
    if (!rc_git_confirm(question)) {
      if (verbose) message("Cancelled. Kept the local branches unchanged.")
      return(invisible(NULL))
    }
    rc_git_ready(p, TRUE)
    if (!identical(rc_git_plan(p), plan) || rc_git_current(p) != branch ||
        !identical(rc_git_ref(p, work_ref), work) || !identical(rc_git_ref(p, plan$ref), trunk))
      stop("Git configuration or branches changed. Review git_status() before finishing.")
    if (first) rc_git_check_empty_remotes(plan)
    # There is no upstream commit to fetch. Rebase onto the local trunk.
    remote <- remote[FALSE, , drop = FALSE]
  }
  id <- rc_git_integrate(plan, branch, verbose, remote)
  if (local_only || first) {
    rc_git_ready(p, TRUE)
    if (!identical(rc_git_plan(p), plan) || rc_git_current(p) != plan$trunk ||
        !identical(rc_git_ref(p, plan$ref), id) || !identical(rc_git_ref(p, work_ref), id))
      stop("Git configuration or branches changed. Keeping the working branch.")
    if (local_only) {
      result <- id
    } else {
      rc_git_check_empty_remotes(plan)
      result <- rc_git_push_verified(plan, id, verbose)
    }
  } else {
    result <- rc_git_push_current(plan, id, verbose)
  }
  if (!identical(rc_git(p, "rev-parse", "HEAD"), id) ||
      !identical(rc_git_ref(p, work_ref), id))
    stop("Branch moved. Keeping the working branch.")
  git_branch_delete(branch, p, verbose = verbose)
  if (local_only && verbose)
    message("Project history is stored locally.\n",
            "Run rcommons::git_publish() from ", plan$trunk,
            " to create a private GitHub repository and push ", plan$trunk, ".")
  invisible(result)
}

# Keep GitHub creation separate from Git transport. gh adds origin but
# never pushes. Use the same single-ref publication and verification as finish.
rc_git_gh <- function(...) rc_command("gh", c(...))

rc_git_publish_ready <- function(p) {
  if (length(rc_git(p, "remote")))
    stop("This repository already has a remote. Review git_status() and use git_push_all().",
         call. = FALSE)
  rc_git_ready(p, TRUE)
  plan <- rc_git_plan(p)
  if (rc_git_current(p) != plan$trunk)
    stop("Finish your working branch with git_finish() or switch to ", plan$trunk,
         " before publishing.", call. = FALSE)
  id <- rc_git_ref(p, plan$ref)
  if (is.na(id)) stop("Create an initial commit before publishing.", call. = FALSE)
  list(plan = plan, id = id)
}

rc_git_origin_matches <- function(url, host, repo) {
  expected <- paste0(c("https://", "ssh://git@", "git@"), host, c("/", "/", ":"), repo)
  tolower(url) %in% tolower(c(expected, paste0(expected, ".git")))
}

git_publish <- function(repo = NULL, private = TRUE, project = getwd(),
                        confirm = FALSE, verbose = TRUE) {
  private <- rc_scalar_flag(private, "private")
  confirm <- rc_scalar_flag(confirm, "confirm")
  verbose <- rc_scalar_flag(verbose, "verbose")
  p <- rc_git_root(project)
  if (is.null(repo)) repo <- basename(p)
  repo <- rc_scalar_text(repo, "repo")
  if (!grepl("^([A-Za-z0-9][A-Za-z0-9-]*/)?[A-Za-z0-9_.][A-Za-z0-9_.-]*$", repo) ||
      basename(repo) %in% c(".", "..") ||
      endsWith(tolower(repo), ".git"))
    stop("Supply a GitHub repository name or owner/name.", call. = FALSE)
  before <- rc_git_publish_ready(p)
  if (!confirm && !interactive())
    stop("Run git_publish() interactively or explicitly set confirm = TRUE.", call. = FALSE)
  host <- Sys.getenv("GH_HOST", "github.com")
  login <- tryCatch(rc_git_gh("api", "user", "--hostname", host, "--jq", ".login"),
    error = function(e) stop("Install the GitHub CLI and authenticate with gh auth login. ",
                             conditionMessage(e), call. = FALSE))
  if (length(login) != 1L || !grepl("^[A-Za-z0-9][A-Za-z0-9-]*$", login))
    stop("Could not identify the authenticated GitHub account.", call. = FALSE)
  if (!grepl("/", repo, fixed = TRUE)) repo <- paste0(login, "/", repo)
  visibility <- if (private) "private" else "public"
  trunk <- before$plan$trunk
  if (!confirm) {
    question <- paste0("Create ", visibility, " repository ", host, "/", repo,
                       " as ", login, " and push the history of ", trunk, "?")
    if (!rc_git_confirm(question)) {
      if (verbose) message("Cancelled. No repository created.")
      return(invisible(NULL))
    }
  }
  if (!identical(rc_git_publish_ready(p), before))
    stop("Local repository changed. Review git_status() before publishing.", call. = FALSE)
  if (verbose) message("Creating ", visibility, " repository ", host, "/", repo)
  rc_git_gh("repo", "create", repo, paste0("--", visibility), "--source", p, "--remote", "origin")

  # Never send commits to a different destination, including a rewritten push URL.
  plan <- rc_git_plan(p)
  if (!identical(plan$remotes, "origin") || !identical(plan$trunk, trunk) ||
      !rc_git_origin_matches(rc_git_targets(p, "origin"), host, repo))
    stop("Unexpected GitHub destination. Inspect origin before pushing.", call. = FALSE)
  rc_git_check_empty_remotes(plan)
  rc_git_ready(p, TRUE)
  if (rc_git_current(p) != trunk || !identical(rc_git_ref(p, plan$ref), before$id))
    stop("Trunk changed after repository creation. Review git_status() before pushing.")
  result <- withCallingHandlers(rc_git_push_verified(plan, before$id, verbose),
    error = function(e) message("Created ", host, "/", repo, " and kept origin. ",
                                "Check the destination and resolve the error, then retry with ",
                                "rcommons::git_push_all() from ", trunk, "."))
  if (verbose) message("Published ", trunk, " to https://", host, "/", repo)
  invisible(result)
}

git_fork <- function(repo, confirm = FALSE, verbose = TRUE) {
  verbose <- rc_scalar_flag(verbose, "verbose")
  repo <- rc_scalar_text(repo, "repo")
  if (!grepl("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", repo)) stop("Specify GitHub owner/repository.")
  if (!isTRUE(confirm)) stop("Creating a GitHub fork requires confirm = TRUE.")
  if (verbose) message("Requesting a GitHub fork of ", repo)
  rc_command("gh", c("repo", "fork", repo, "--clone=false", "--remote=false"))
}

git_checkpoint <- function(tag, message = tag, project = getwd(), config = NULL,
                           retry = FALSE, verbose = TRUE) {
  p <- rc_git_root(project)
  rc_git_ready(p, TRUE)
  plan <- rc_git_plan(p)
  tag <- rc_git_name(p, tag, "tags")
  ref <- paste0("refs/tags/", tag)
  if (!length(plan$remotes) || rc_git_current(p) != plan$trunk)
    stop("Checkpoints require trunk and configured remotes.")
  head <- rc_git_ref(p, plan$ref)
  if (!all(rc_git_inspect(plan)$commit == head)) stop("Synchronize all trunks first.")
  paths <- rc_project_paths(p, rc_config(config))
  check <- rc_manage("rc_project_catalog_check", paths = paths)
  if (!check$ok) stop(check$message)
  rc_git(p, "ls-files", "--error-unmatch", "--", paths$project_catalog, paths$project_dependencies)
  id <- rc_git_ref(p, ref)
  remote <- vapply(plan$remotes, function(r) rc_git_remote_id(p, r, ref), character(1))
  if (isTRUE(retry)) {
    if (is.na(id) || rc_git(p, "cat-file", "-t", id) != "tag" ||
        rc_git(p, "rev-parse", paste0(id, "^{}")) != head || any(!is.na(remote) & remote != id))
      stop("Retry requires the original annotated tag at HEAD and no conflicting tags.")
  } else {
    if (!is.na(id) || any(!is.na(remote))) stop("Tag already exists. Choose a new name.")
    rc_git(p, "tag", "-a", tag, "-m", rc_scalar_text(message, "message"), head)
    id <- rc_git_ref(p, ref)
  }
  rc_git_publish(plan, id, ref, verbose)
}
