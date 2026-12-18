test_that("default Linux repositories match portable binary requirements", {
  repos <- rc_test_ns("rc_default_repos")
  binary <- c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  source <- c(CRAN = "https://cloud.r-project.org")
  expect_identical(repos("Linux", "x86_64", "glibc 2.28"), binary)
  expect_identical(repos("Linux", "aarch64", "glibc 2.39"), binary)
  expect_identical(repos("Linux", "arm64", "glibc 2.36.1"), binary)
  expect_identical(repos("Linux", "x86_64", "glibc 2.27"), source)
  expect_identical(repos("Linux", "x86_64", "musl 1.2.5"), source)
  expect_identical(repos("Linux", "x86_64", NA_character_), source)
  expect_identical(repos("Linux", "x86_64", character()), source)
  expect_identical(repos("Linux", "i386", "glibc 2.39"), source)
  expect_identical(repos("Linux", "ppc64le", "glibc 2.39"), source)
})

test_that("native CRAN binary platforms need no Linux detection", {
  repos <- rc_test_ns("rc_default_repos")
  cran <- c(CRAN = "https://cloud.r-project.org")
  # Lazy evaluation proves that getconf is never needed on these platforms.
  expect_identical(repos("Windows", "x86_64", stop("must not inspect glibc")), cran)
  expect_identical(repos("Darwin", "aarch64", stop("must not inspect glibc")), cran)
  expect_identical(repos("FreeBSD", "x86_64", stop("must not inspect glibc")), cran)
})

test_that("explicit repositories are never redirected by defaults", {
  custom <- c(CRAN = "https://packages.example.org/snapshot/2026-01-01",
                Lab = "https://lab.example.org/r")
  expect_identical(commons_config(repos = custom)$repos, custom)
  expect_identical(commons_config(repos = character())$repos, character())
})
