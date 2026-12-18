test_that("source records preserve custom repositories and exact GitHub commits", {
  library <- tempfile("source-records-")
  dir.create(library)
  make_description <- function(name, extra = character()) {
    dir.create(file.path(library, name))
    write.dcf(as.data.frame(as.list(c(Package = name, Version = "1.2.3", extra))),
              file.path(library, name, "DESCRIPTION"))
  }
  make_description("rcCustom", c(Repository = "https://lab.example.org"))
  make_description("rcBinary", c(Repository = "https://lab.example.org"))
  make_description("rcCran", c(Repository = "CRAN"))
  make_description("rcGithub", c(RemoteType = "github", RemoteUsername = "owner",
    RemoteRepo = "different-repo-name", RemoteSha = paste(rep("a", 40), collapse = "")))
  metadata <- data.frame(package = c("rcCustom", "rcBinary", "rcCran", "rcGithub"),
    ref = c("rcCustom", "standard::rcBinary", "rcCran", "owner/different-repo-name"))
  metadata$sources <- list("https://lab.example.org/src/contrib/rcCustom_1.2.3.tar.gz",
    "https://lab.example.org/bin/windows/contrib/4.5/rcBinary_1.2.3.zip",
    "https://cloud.r-project.org/src/contrib/rcCran_1.2.3.tar.gz", character())
  refs <- rc_test_ns("rc_source_refs")(library, metadata$package, metadata)
  expect_identical(unname(refs["rcCustom"]),
    "rcCustom=url::https://lab.example.org/src/contrib/rcCustom_1.2.3.tar.gz")
  expect_identical(unname(refs["rcBinary"]), "standard::rcBinary@1.2.3")
  expect_identical(unname(refs["rcCran"]), "cran::rcCran@1.2.3")
  expect_identical(unname(refs["rcGithub"]),
    paste0("rcGithub=github::owner/different-repo-name@", paste(rep("a", 40), collapse = "")))

  # PPM Linux binaries deliberately use src/contrib URLs. Saving one as a
  # source-tarball reference would make later reconstruction platform-bound.
  metadata$platform <- c("source", "x86_64-pc-linux-gnu-manylinux-2.28", "source", "source")
  metadata$sources[[2L]] <- "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest/src/contrib/rcBinary_1.2.3.tar.gz"
  refs <- rc_test_ns("rc_source_refs")(library, metadata$package, metadata)
  expect_identical(unname(refs["rcBinary"]), "standard::rcBinary@1.2.3")
  expect_identical(unname(refs["rcCustom"]),
    "rcCustom=url::https://lab.example.org/src/contrib/rcCustom_1.2.3.tar.gz")
})

test_that("snapshots retain configured repository origins", {
  cfg <- rc_test_config(repos = c(Lab = "https://lab.example.org"))
  p <- rc_test_project(cfg)
  expect_identical(snapshot(p, config = cfg)$repositories, cfg$repos)
})

test_that("unknown installed sources are not silently rebuilt from CRAN", {
  cfg <- rc_test_config(); lib <- tempfile(); dir.create(lib)
  rc_cache_fixture(cfg, lib, "rcUnknownOrigin", "1.0.0")
  p <- rc_test_project(cfg, packages = "rcUnknownOrigin")
  saved <- snapshot(p, config = cfg)
  expect_match(saved$records$source, "^installed::rcUnknownOrigin@1.0.0$")
  expect_error(rebuild(saved, p, config = cfg), "Source reconstruction is unavailable")
  expect_identical(snapshot(p, config = cfg)$generation, saved$generation)
})
