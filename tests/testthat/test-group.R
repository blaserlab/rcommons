test_that("group profile edits preserve surrounding content and reject ambiguity", {
  merge <- rc_test_ns("rc_profile_merge")
  block <- c("# >>> rcommons managed startup >>>", "# rcommons group membership",
             "# <<< rcommons managed startup <<<")
  for (nl in c("\n","\r\n")) {
    text <- paste(c("a <- 1", block, "b <- 2", ""), collapse = nl)
    expect_identical(merge(text, block), text)
    expect_identical(merge(text, NULL), paste(c("a <- 1", "b <- 2", ""), collapse = nl))
    expect_error(merge(paste0(text, text), NULL), "duplicate")
  }
})
test_that("group profiles cannot silently replace personal startup", {
  skip_on_os("windows")
  home <- withr::local_tempdir()
  withr::local_envvar(c(HOME = home, R_PROFILE_USER = ""))
  root <- file.path(home, "group")
  rc_test_ns("rc_group_dir")(root, TRUE)
  path <- file.path(home, ".Rprofile")
  write_profile(path, rc_test_config())
  old <- readLines(path)
  expect_error(join_group(root), "Another managed")
  expect_error(leave_group(), "No unique")
  expect_identical(readLines(path), old)
  Sys.chmod(file.path(root, "tools"), "0770", use_umask = FALSE)
  expect_error(join_group(root), "protected directory")
})
