# Run in a clean Rscript --vanilla process with tidyverse and a compatible
# installed tibble available. Exercise the namespace-parent lookup in .onAttach.
stopifnot(.Platform$OS.type == "unix", !"tibble" %in% loadedNamespaces())
local({
  root <- tempfile("rcommons-tidyverse-")
  dir.create(root)
  on.exit(get("rc_unlink_entry", asNamespace("rcommons"))(root))
  cfg <- utils::getFromNamespace('commons_config', 'rcommons')(cache=file.path(root,"cache"))
  lib <- file.path(root,"library")
  dir.create(lib)
  x <- rcommons::cache_import(dirname(find.package("tibble")), "tibble", cfg)
  stopifnot(file.symlink(x$path,file.path(lib,"tibble")))
  # The importer may have loaded tibble through fs. Start an independent R.
  script <- file.path(root,"probe.R")
  writeLines(c('a <- commandArgs(TRUE)', '.libPaths(c(a[1L], .libPaths()))',
    'loadNamespace("tibble")',
    'stopifnot(identical(getNamespaceInfo("tibble","path"),a[2L]))',
    'library(tidyverse)',
    'result <- mtcars |> group_by(cyl) |> summarize(mean_mpg=mean(mpg),n=n())',
    'stopifnot(identical(result$n,c(11L,7L,14L)))','print(result)'), script)
  stopifnot(system2(file.path(R.home("bin"),"Rscript"),
    c("--vanilla", shQuote(c(script,lib,x$path)))) == 0L)
})
