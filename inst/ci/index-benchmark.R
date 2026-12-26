# Run in a clean Rscript process with installed rcommons. Synthetic metadata
# and real directories/symlinks. Fixture construction is outside the timings.
library(rcommons)
base <- tempfile("bench-")
dir.create(base)
cfg <- getFromNamespace("commons_config", "rcommons")(cache = file.path(base, "cache"), library_root = file.path(base, "libs"))
n <- 3000L
name <- sprintf("bench%04d", seq_len(n))
hash <- sprintf("%064x", seq_len(n))
paths <- file.path(cfg$cache, cfg$runtime, name, "1.0.0", hash, name)
for (i in seq_len(n)) {
  stopifnot(dir.create(paths[i], recursive = TRUE))
  writeLines(c(paste("Package:", name[i]), "Version: 1.0.0"), file.path(paths[i], "DESCRIPTION"))
}
r <- data.frame(package = name, version = "1.0.0", hash = hash, runtime = cfg$runtime,
  path = paths, cache = cfg$cache, source = paste0("installed::", name, "@1.0.0"),
  built = "", published = "2026-12-17T00:00:00Z")
d <- do.call(rbind, lapply(c(2L, 3L, 5L), function(k) {
  i <- k:n
  data.frame(parent = name[i], parent_hash = hash[i], package = name[i %/% k],
             op = ">=", version = "1.0.0", field = "Imports")
}))
getFromNamespace("rc_index_write", "rcommons")(cfg, list(records = r, deps = d))
print(system.time(cat1 <- cache_catalog(cfg)))
print(system.time(dep1 <- cache_dependencies(cfg)))
stopifnot(nrow(cat1) == n, nrow(dep1) == nrow(d))
for (i in 1:3) {
  project <- file.path(base, paste0("project", i))
  print(system.time(init(project, config = cfg, activate = FALSE, open = FALSE, verbose = TRUE)))
  tab <- catalog(project, cfg)
  stopifnot(nrow(tab) == n, all(tab$link_mode == "symlink"),
    all(Sys.readlink(file.path(attr(tab, "library"), name)) == paths))
}
# Reuse an immutable manifest as the input to exact restore. Synthetic
# directories do not contain real package payloads for a snapshot audit.
saved <- getFromNamespace("rc_manifest", "rcommons")(project, cfg)
leaf <- name[n]
check <- function(count) {
  tab <- catalog(project, cfg)
  stopifnot(nrow(tab) == count, all(tab$link_mode == "symlink"),
            all(tab$hash == hash[match(tab$package, name)]),
            all(Sys.readlink(file.path(attr(tab,"library"),tab$package)) == tab$path))
}
message("Remove")
print(system.time(rcommons::remove(leaf, project, cfg)))
check(n-1L)
message("Cached installation")
print(system.time(install(leaf, project, config = cfg, version = "1.0.0", hash = hash[n])))
check(n)
message("Rollback")
print(system.time(rollback(project, config = cfg)))
check(n-1L)
message("Exact restore")
print(system.time(restore(saved, project, config = cfg)))
check(n)
message("Refresh from cache")
print(system.time(restore("new", project, config = cfg)))
check(n)
