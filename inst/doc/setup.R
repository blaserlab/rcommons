## ----osc-indexed-install, eval=FALSE------------------------------------------
# stopifnot(packageVersion("rcommons") == "0.1.0.9015",
#           rcommons::group_status()$active)
# x <- subset(rcommons::cache_catalog(), package == "patchwork")
# stopifnot(nrow(x) >= 1L)
# rcommons::install("patchwork", mode = "cache",
#                   version = x$version[1], hash = x$hash[1], verbose = TRUE)

