## ----install-choices, eval=FALSE----------------------------------------------
# rcommons::install("patchwork")
# rcommons::install("patchwork", mode = "new")
# rcommons::install("patchwork", mode = "new", upgrade = TRUE)
# rcommons::install("patchwork", mode = "cache", version = "1.3.2")
# rcommons::install(c("patchwork", "ggplot2"), version = c(patchwork = "1.3.2"))

## ----exact-build, eval=FALSE--------------------------------------------------
# row <- subset(rcommons::catalog(), package == "patchwork")
# stopifnot(nrow(row) == 1L)
# rcommons::install("patchwork", project = "~/workspace/test8",
#                   version = row$version, hash = row$hash, mode = "cache")

## ----cache-scopes, eval=FALSE-------------------------------------------------
# rcommons::group_status()
# table(rcommons::cache_catalog(scope = "all")$cache)
# rcommons::cache_catalog(scope = "personal")
# rcommons::cache_catalog(scope = "shared")

## ----publish, eval=FALSE------------------------------------------------------
# rcommons::promote("ggrepel", dry_run = TRUE)
# rcommons::promote("ggrepel")
# rcommons::promote(dry_run = TRUE)

## ----timing, eval=FALSE-------------------------------------------------------
# options(rcommons.timing = TRUE)
# rcommons::install("ggrepel", verbose = TRUE)
# options(rcommons.timing = NULL)

