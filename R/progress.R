# Use stderr so progress survives the installation worker and stays separate
# from return values. Advance only after an item has been processed.
rc_progress <- function(label, items, verbose) {
  total <- length(items)
  if (!verbose || !total) return(function(i = NULL) invisible(NULL))
  start <- proc.time()[["elapsed"]]
  previous <- start
  last <- NULL
  width <- 0L
  function(i = NULL) {
    now <- proc.time()[["elapsed"]]
    done <- if (is.null(i)) total else i - 1L
    filled <- floor(16 * done / total)
    bar <- paste0("[", strrep("=", filled), strrep(" ", 16 - filled), "]")
    if (!is.null(last) && now - previous >= 5)
      message(sprintf("\r%-*s", width, sprintf("%s %s took %.1fs",label,last,now-previous)))
    previous <<- now
    last <<- if (is.null(i)) NULL else items[[i]]
    line <- sprintf("%s %s %d/%d  %.1fs%s", label, bar, done, total, now-start,
                    if (is.null(i)) "" else paste0("  ",last))
    width <<- max(width, nchar(line))
    message(sprintf("\r%-*s",width,line), appendLF=is.null(i))
    flush(stderr())
    invisible(NULL)
  }
}
