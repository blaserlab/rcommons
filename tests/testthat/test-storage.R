storage_cleanup <- function(config, envir = parent.frame()) {
  root <- dirname(config$cache[[1L]])
  withr::defer(rc_test_ns("rc_unlink_entry")(root), envir = envir)
  invisible(config)
}

storage_tree_fingerprint <- function(path) {
  files <- list.files(path, recursive = TRUE, full.names = TRUE, all.files = TRUE)
  files <- files[!dir.exists(files)]
  setNames(unname(tools::md5sum(files)), substring(files, nchar(path) + 2L))
}

test_that("cache import is immutable, idempotent, and leaves its source intact", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragebasic", depends = "R (>= 4.1.0)",
                             imports = "stats")
  hash <- rc_test_ns("rc_hash_package")(package)
  source_before <- storage_tree_fingerprint(package)
  old_libraries <- .libPaths()
  record <- cache_import(dirname(package), config = config, source = "fixture:basic")
  expect_equal(nrow(record), 1L)
  expect_identical(record$hash, hash)
  expect_identical(record$source, "fixture:basic")
  expect_identical(storage_tree_fingerprint(package), source_before)
  expect_identical(rc_test_ns(".rc_storage_entry_type")(package), "directory")
  expect_identical(.libPaths(), old_libraries)
  expect_true(file.exists(file.path(dirname(record$path), ".rcommons", "COMPLETE")))
  expect_identical(cache_import(dirname(package), config = config), record)
  expect_identical(cache_catalog(config, verify = TRUE), record)
  expect_true(all(cache_verify(config)$ok))
  dependencies <- cache_dependencies(config)
  expect_setequal(dependencies$package, c("R", "stats"))
  expect_true(all(dependencies$parent == "rcstoragebasic"))
  expect_true(all(dependencies$parent_hash == hash))
  expect_identical(dependencies$op[dependencies$package == "R"], ">=")
  expect_identical(dependencies$version[dependencies$package == "R"], "4.1.0")
  if (.Platform$OS.type != "windows") {
    files <- list.files(dirname(record$path), recursive = TRUE, full.names = TRUE,
                         all.files = TRUE)
    modes <- as.integer(file.info(files)$mode)
    expect_true(all(bitwAnd(modes, strtoi("222", base = 8L)) == 0L))
  }
})

test_that("same-version builds retain distinct content and dependency identities", {
  config <- rc_test_config()
  storage_cleanup(config)
  first <- rc_test_package("rcstoragebuild", imports = "stats", marker = "first")
  second <- rc_test_package("rcstoragebuild", imports = "utils", marker = "second")
  left <- cache_import(dirname(first), config = config)
  right <- cache_import(dirname(second), config = config)
  expect_identical(left$version, right$version)
  expect_false(identical(left$hash, right$hash))
  expect_equal(nrow(cache_catalog(config)), 2L)
  deps <- cache_dependencies(config)
  expect_identical(deps$package[deps$parent_hash == left$hash], "stats")
  expect_identical(deps$package[deps$parent_hash == right$hash], "utils")
  expect_identical(rc_test_ns("rc_hash_package")(first), left$hash)
  expect_identical(rc_test_ns("rc_hash_package")(second), right$hash)
})

test_that("content hashes include relative filenames, but not timestamps", {
  package <- rc_test_package("rcstoragehash")
  old_path <- file.path(package, "same-bytes-old-name")
  new_path <- file.path(package, "same-bytes-new-name")
  writeLines("identical contents", old_path)
  before <- rc_test_ns("rc_hash_package")(package)
  Sys.setFileTime(old_path, Sys.time() - 3600)
  expect_identical(rc_test_ns("rc_hash_package")(package), before)
  expect_true(file.rename(old_path, new_path))
  expect_false(identical(rc_test_ns("rc_hash_package")(package), before))
})

test_that("read-only cache queries and exact reuse do not write anything", {
  config <- rc_test_config()
  storage_cleanup(config)
  expect_equal(nrow(cache_catalog(config)), 0L)
  expect_equal(nrow(cache_dependencies(config)), 0L)
  expect_equal(nrow(cache_verify(config)), 0L)
  expect_false(dir.exists(config$cache))

  package <- rc_test_package("rcstoragereader")
  record <- cache_import(dirname(package), config = config)
  reader <- commons_config(cache = config$cache, library_root = config$library_root,
                            user = "reader", write_cache = FALSE)
  before <- storage_tree_fingerprint(config$cache)
  expect_identical(cache_catalog(reader, verify = TRUE), record)
  expect_true(all(cache_verify(reader)$ok))
  expect_identical(cache_import(dirname(package), config = reader), record)
  expect_identical(storage_tree_fingerprint(config$cache), before)
  other <- rc_test_package("rcstoragemissing")
  expect_error(cache_import(dirname(other), config = reader), "No writable cache")
  expect_identical(storage_tree_fingerprint(config$cache), before)
})

test_that("cache priority deduplicates exact identities and allows relocation", {
  first <- rc_test_config()
  second <- rc_test_config()
  storage_cleanup(first)
  storage_cleanup(second)
  package <- rc_test_package("rcstoragepriority")
  one <- cache_import(dirname(package), config = first)
  two <- cache_import(dirname(package), config = second)
  expect_identical(one$hash, two$hash)
  reader <- commons_config(cache = c(second$cache, first$cache), write_cache = FALSE,
                            library_root = first$library_root)
  expect_equal(nrow(cache_catalog(reader)), 1L)
  expect_identical(cache_catalog(reader)$cache, second$cache)

  # The recorded content remains authoritative after a cache is moved; physical
  # paths are derived from its current container, not stale absolute metadata.
  relocated <- file.path(dirname(first$cache), "relocated-cache")
  expect_true(file.rename(first$cache, relocated))
  moved <- commons_config(cache = relocated, write_cache = FALSE,
                           library_root = first$library_root)
  result <- cache_catalog(moved, verify = TRUE)
  expect_identical(result$hash, one$hash)
  expect_identical(result$cache, relocated)
  expect_true(startsWith(result$path, paste0(relocated, "/")))
})

test_that("incomplete and corrupt final artifacts are never treated as usable", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstorageincomplete")
  hash <- rc_test_ns("rc_hash_package")(package)
  artifact <- file.path(config$write_cache, config$runtime, "rcstorageincomplete",
                         "1.0.0", hash)
  dir.create(file.path(artifact, "package"), recursive = TRUE)
  expect_error(cache_catalog(config), "Incomplete cache artifact")
  expect_error(cache_import(dirname(package), config = config), "Incomplete cache artifact")
  diagnostics <- cache_verify(config)
  expect_equal(nrow(diagnostics), 1L)
  expect_false(diagnostics$ok)
  expect_match(diagnostics$message, "missing COMPLETE")
  expect_identical(rc_test_ns("rc_hash_package")(package), hash)
  rc_test_ns("rc_unlink_entry")(artifact)

  expect_true(file.create(artifact))
  expect_error(cache_catalog(config), "non-directory cache identity entry")
  expect_error(cache_verify(config), "non-directory cache identity entry")
  expect_true(file.remove(artifact))

  record <- cache_import(dirname(package), config = config)
  expect_true(Sys.chmod(record$path, "0755", use_umask = FALSE))
  writeLines("unexpected bytes", file.path(record$path, "corrupt-extra-file"))
  expect_error(cache_catalog(config, verify = TRUE), "Corrupt installed package content")
  expect_false(cache_verify(config)$ok)
  expect_identical(cache_import(dirname(package), config = config)$hash, hash)
  expect_false(cache_verify(config)$ok)
  expect_identical(rc_test_ns("rc_hash_package")(package), hash)
})

test_that("dependency metadata has an independent completion checksum", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragemetadata", imports = "stats")
  record <- cache_import(dirname(package), config = config)
  table <- file.path(dirname(record$path), ".rcommons", "dependencies.tsv")
  expect_true(Sys.chmod(table, "0644", use_umask = FALSE))
  cat("tampered", file = table, append = TRUE)
  expect_identical(cache_catalog(config)$hash, record$hash)
  expect_error(cache_reindex(config = config), "Corrupt cache artifact metadata")
  diagnostics <- cache_verify(config)
  expect_false(diagnostics$ok)
  expect_match(diagnostics$message, "Corrupt cache artifact metadata")
})

test_that("publication failures leave no final partial artifact or changed source", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragefault")
  original <- rc_test_ns("rc_hash_package")(package)
  for (point in c("cache_after_copy", "cache_after_complete", "cache_before_publish")) {
    withr::with_options(list(rcommons.test.fault = local({
      selected <- point
      function(stage) if (identical(stage, selected)) stop("injected publication failure")
    })), {
      expect_error(cache_import(dirname(package), config = config),
                   "injected publication failure")
    })
    expect_identical(rc_test_ns("rc_hash_package")(package), original)
    expect_equal(nrow(cache_catalog(config)), 0L)
    expect_length(list.files(file.path(config$write_cache, config$runtime, ".staging"),
                               all.files = TRUE, no.. = TRUE), 0L)
  }
  record <- cache_import(dirname(package), config = config)
  expect_identical(record$hash, original)
  expect_true(all(cache_verify(config)$ok))
})

test_that("an interruption after atomic publication is recoverable by exact reuse", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragecommitted")
  withr::with_options(list(rcommons.test.fault = function(stage) {
    if (stage == "cache_after_publish") stop("caller interrupted after publication")
  }), expect_error(cache_import(dirname(package), config = config),
                    "caller interrupted after publication"))
  expect_equal(nrow(cache_catalog(config, verify = TRUE)), 1L)
  record <- cache_import(dirname(package), config = config)
  expect_identical(record$hash, rc_test_ns("rc_hash_package")(package))
})

test_that("foreign R and platform builds are rejected before cache creation", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstorageforeign")
  file <- file.path(package, "DESCRIPTION")
  original <- read.dcf(file)
  foreign <- original
  foreign[1L, "Built"] <- sub("^R [^;]+", "R 0.0.0", original[1L, "Built"])
  write.dcf(foreign, file)
  expect_error(cache_import(dirname(package), config = config), "Incompatible R build")
  expect_false(dir.exists(config$cache))
  foreign <- original
  pieces <- strsplit(foreign[1L, "Built"], ";", fixed = TRUE)[[1L]]
  pieces[[2L]] <- " impossible-platform"
  foreign[1L, "Built"] <- paste(pieces, collapse = ";")
  write.dcf(foreign, file)
  expect_error(cache_import(dirname(package), config = config), "Incompatible platform build")
  expect_false(dir.exists(config$cache))
})

test_that("automatic provenance retains a pinned remote source", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstorageremote")
  desc <- as.list(read.dcf(file.path(package, "DESCRIPTION"))[1L, ])
  desc$RemoteType <- "github"
  desc$RemoteUsername <- "example"
  desc$RemoteRepo <- "fixture"
  desc$RemoteRef <- "main"
  desc$RemoteSha <- paste(rep("a", 40L), collapse = "")
  write.dcf(as.data.frame(desc, stringsAsFactors = FALSE), file.path(package, "DESCRIPTION"))
  record <- cache_import(dirname(package), config = config)
  expect_identical(record$source, paste0("github::example/fixture@", desc$RemoteSha))
  cached <- read.dcf(file.path(record$path, "DESCRIPTION"))
  expect_identical(unname(cached[1L, "RemoteSha"]), desc$RemoteSha)
})

test_that("named source references are matched to their packages", {
  config <- rc_test_config()
  storage_cleanup(config)
  first <- rc_test_package("rcstoragesourceone")
  rc_test_package("rcstoragesourcetwo", library = dirname(first))
  refs <- c(rcstoragesourcetwo = "fixture::second@exact", rcstoragesourceone = "fixture::first@exact")
  records <- cache_import(dirname(first), config = config, source = refs)
  actual <- setNames(records$source, records$package)
  expect_identical(unname(actual[names(refs)]), unname(refs))
  infer <- rc_test_ns(".rc_storage_source")
  desc <- c(Package = "unmapped", Version = "1.2.3")
  expect_identical(infer(refs, "unmapped", desc), "installed::unmapped@1.2.3")
})

test_that("links and explicit copies can be removed without changing cache targets", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragelinks")
  record <- cache_import(dirname(package), config = config)
  root <- dirname(config$cache)
  link <- file.path(root, "library with spaces", "rcstoragelinks")
  mode <- rc_test_ns("rc_link_package")(record$path, link)
  expect_identical(mode, if (.Platform$OS.type == "windows") "junction" else "symlink")
  expect_identical(rc_test_ns(".rc_storage_entry_type")(link), "link")
  expect_identical(rc_test_ns("rc_hash_package")(link), record$hash)
  expect_error(rc_test_ns("rc_link_package")(record$path, link), "existing library entry")
  expect_true(rc_test_ns("rc_unlink_entry")(link))
  expect_false(file.exists(link))
  expect_identical(rc_test_ns("rc_hash_package")(record$path), record$hash)

  expect_identical(rc_test_ns("rc_link_package")(record$path, link, method = "copy"),
                    "copy")
  expect_identical(rc_test_ns(".rc_storage_entry_type")(link), "directory")
  expect_identical(rc_test_ns("rc_hash_package")(link), record$hash)
  rc_test_ns("rc_unlink_entry")(dirname(link))
  expect_identical(rc_test_ns("rc_hash_package")(record$path), record$hash)
})

test_that("dangling links and internal package links cannot be mistaken for copies", {
  config <- rc_test_config()
  storage_cleanup(config)
  root <- dirname(config$cache)
  target <- file.path(root, "temporary target")
  dir.create(target)
  writeLines("sentinel", file.path(target, "sentinel"))
  dangling <- file.path(root, "dangling")
  rc_test_ns("rc_link_package")(target, dangling)
  rc_test_ns("rc_unlink_entry")(target)
  expect_identical(rc_test_ns(".rc_storage_entry_type")(dangling), "link")
  expect_error(rc_test_ns("rc_link_package")(root, dangling), "existing library entry")
  expect_true(rc_test_ns("rc_unlink_entry")(dangling))

  package <- rc_test_package("rcstorageexternal")
  outside <- file.path(root, "external target")
  dir.create(outside)
  writeLines("must survive", file.path(outside, "sentinel"))
  inside <- file.path(package, "outside-link")
  rc_test_ns("rc_link_package")(outside, inside)
  withr::defer(rc_test_ns("rc_unlink_entry")(inside))
  expect_error(cache_import(dirname(package), config = config), "internal symbolic link or junction")
  expect_identical(readLines(file.path(outside, "sentinel")), "must survive")
  expect_false(dir.exists(config$cache))
})

test_that("automatic library import diagnoses a dangling package entry", {
  config <- rc_test_config()
  storage_cleanup(config)
  package <- rc_test_package("rcstoragedangling")
  library <- file.path(dirname(config$cache), "source-library")
  dir.create(library)
  entry <- file.path(library, "rcstoragedangling")
  rc_test_ns("rc_link_package")(package, entry)
  rc_test_ns("rc_unlink_entry")(package)
  expect_identical(rc_test_ns(".rc_storage_entry_type")(entry), "link")
  expect_error(cache_import(library, config = config))
  expect_false(dir.exists(config$cache))
  expect_identical(rc_test_ns(".rc_storage_entry_type")(entry), "link")
})

test_that("atomic RDS writes are complete and refuse overwriting a generation", {
  root <- tempfile("atomic-rds-")
  dir.create(root)
  withr::defer(rc_test_ns("rc_unlink_entry")(root))
  path <- file.path(root, "record.rds")
  original <- list(identity = "first", values = seq_len(1000))
  rc_test_ns("rc_atomic_save_rds")(original, path)
  expect_identical(readRDS(path), original)
  expect_error(rc_test_ns("rc_atomic_save_rds")(list(identity = "second"), path),
               "Refusing to overwrite")
  expect_identical(readRDS(path), original)
  expect_identical(list.files(root), "record.rds")
})
