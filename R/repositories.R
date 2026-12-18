rc_glibc_version <- function() {
  executable <- unname(Sys.which("getconf"))
  if (!nzchar(executable)) return(NA_character_)
  value <- tryCatch(suppressWarnings(system2(executable, "GNU_LIBC_VERSION",
    stdout = TRUE, stderr = FALSE)), error = function(e) character())
  if (length(value) != 1L || !is.null(attr(value, "status"))) return(NA_character_)
  trimws(value)
}

rc_default_repos <- function(os = Sys.info()[["sysname"]], arch = R.version$arch,
                               libc = rc_glibc_version()) {
  # Detect only what the portable repository actually guarantees. In
  # particular, a Linux kernel does not establish glibc (Alpine uses musl),
  # and the R architecture may differ from that of the operating system.
  compatible <- identical(os, "Linux") &&
    arch %in% c("x86_64", "aarch64", "arm64")
  if (compatible) {
    version <- if (length(libc) == 1L && !is.na(libc))
      regmatches(libc, regexec("^glibc ([0-9]+[.][0-9]+(?:[.][0-9]+)?)$", libc,
                                perl = TRUE))[[1L]] else character()
    compatible <- length(version) == 2L && package_version(version[[2L]]) >= "2.28"
  }
  if (compatible) {
    c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  } else {
    c(CRAN = "https://cloud.r-project.org")
  }
}
