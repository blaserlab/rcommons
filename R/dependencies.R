rc_empty_dependencies <- function() {
  data.frame(parent = character(), parent_hash = character(), package = character(),
             op = character(), version = character(), field = character(),
             stringsAsFactors = FALSE)
}

rc_parse_dependencies <- function(desc, parent = NULL, parent_hash = "") {
  if (is.matrix(desc) || is.data.frame(desc)) desc <- unlist(desc[1L, ], use.names = TRUE)
  if (is.null(parent)) parent <- unname(desc[["Package"]])
  rows <- list()
  for (field in c("Depends", "Imports", "LinkingTo")) {
    value <- desc[field]
    if (!length(value) || is.na(value) || !nzchar(trimws(value))) next
    entries <- trimws(strsplit(value, ",", fixed = TRUE)[[1L]])
    for (entry in entries) {
      pattern <- "^([A-Za-z][A-Za-z0-9.]*)(?:[[:space:]]*\\([[:space:]]*(>=|<=|==|!=|>|<|=)[[:space:]]*([^()[:space:]]+)[[:space:]]*\\))?$"
      parts <- regmatches(entry, regexec(pattern, entry, perl = TRUE))[[1L]]
      if (length(parts) != 4L)
        stop("Malformed ", field, " requirement for ", parent, ": ", entry, call. = FALSE)
      if (nzchar(parts[4L])) tryCatch(package_version(parts[4L]), error = function(e)
        stop("Invalid dependency version in ", entry, call. = FALSE))
      rows[[length(rows) + 1L]] <- data.frame(parent = parent, parent_hash = parent_hash,
        package = parts[2L], op = parts[3L], version = parts[4L], field = field,
        stringsAsFactors = FALSE)
    }
  }
  if (length(rows)) unique(do.call(rbind, rows)) else rc_empty_dependencies()
}

rc_version_ok <- function(actual, op, wanted) {
  if (!nzchar(op) || !length(wanted) || !nzchar(wanted[1L])) return(TRUE)
  a <- package_version(actual); b <- package_version(wanted)
  switch(op, `>=` = a >= b, `<=` = a <= b, `>` = a > b, `<` = a < b,
         `=` = a == b, `==` = a == b, `!=` = a != b,
         stop("Unsupported version operator: ", op, call. = FALSE))
}

rc_sort_records <- function(records) {
  if (!nrow(records)) return(records)
  # Higher package versions precede later build timestamps. Cache ordering only
  # breaks a tie between identical installed artifacts.
  index <- order(package_version(records$version), records$published, records$hash,
                 decreasing = TRUE, na.last = TRUE)
  records[index, , drop = FALSE]
}

rc_system_versions <- function() {
  ip <- utils::installed.packages(lib.loc = .Library, noCache = TRUE)
  stats::setNames(c(as.character(getRversion()), as.character(getNamespaceVersion("rcommons")),
                    ip[, "Version"]), c("R", "rcommons", ip[, "Package"]))
}

rc_dependencies_for <- function(records) {
  if (!nrow(records)) return(rc_empty_dependencies())
  result <- lapply(seq_len(nrow(records)), function(i) rc_record_dependencies(records[i, , drop = FALSE]))
  if (length(result)) do.call(rbind, result) else rc_empty_dependencies()
}

rc_invalid <- function(records, req, systems, partial) {
  versions <- c(stats::setNames(records$version, records$package), systems)
  actual <- unname(versions[req$package])
  check <- !partial | req$package == "R" | req$package %in% records$package
  invalid <- check & is.na(actual)
  for (op in unique(req$op[nzchar(req$op)])) {
    i <- which(check & !is.na(actual) & req$op == op)
    if (length(i)) invalid[i] <- !rc_version_ok(actual[i], op, req$version[i])
  }
  which(invalid)
}

rc_validate_set <- function(records, allow_missing = FALSE,
                            requirements = rc_dependencies_for(records),
                            systems = rc_system_versions()) {
  if (anyDuplicated(records$package)) stop("A library cannot contain multiple builds of a package.", call. = FALSE)
  versions <- c(stats::setNames(records$version, records$package), systems)
  problems <- character()
  for (i in rc_invalid(records, requirements, systems, allow_missing)) {
    req <- requirements[i, , drop = FALSE]
    if (allow_missing && req$package != "R" && !req$package %in% records$package) next
    actual <- unname(versions[req$package])
    if (is.na(actual)) {
      if (!allow_missing) problems <- c(problems, paste0(req$parent, " requires missing ", req$package,
        if (nzchar(req$op)) paste0(" (", req$op, " ", req$version, ")") else ""))
    } else if (!rc_version_ok(actual, req$op, req$version)) {
      problems <- c(problems, paste0(req$parent, " requires ", req$package, " ", req$op, " ",
                                    req$version, "; proposed version is ", actual))
    }
  }
  if (length(problems)) stop(paste(c("Incompatible package set:", unique(problems)), collapse = "\n"), call. = FALSE)
  invisible(requirements)
}

rc_check_cycles <- function(records, deps = rc_dependencies_for(records)) {
  cycle <- rc_cycle(records, deps)
  if (length(cycle)) stop("Dependency cycle in selected builds: ",
                           paste(cycle, collapse = " -> "), call. = FALSE)
  invisible(NULL)
}

# Remove leaves in batches, without recursive R calls.
rc_cycle <- function(records, deps) {
  nodes <- records$package
  repeat {
    parents <- unique(deps$parent[deps$package %in% nodes])
    if (!length(parents)) return(character())
    if (length(parents) == length(nodes)) break
    nodes <- parents
  }
  edges <- deps[deps$package %in% nodes, , drop = FALSE]
  path <- character()
  node <- nodes[1L]
  while (!node %in% path) {
    path <- c(path, node)
    node <- edges$package[match(node, edges$parent)]
  }
  c(path[match(node, path):length(path)], node)
}

rc_merge_records <- function(current, selected, clean = FALSE) {
  if (clean) return(selected[order(selected$package), , drop = FALSE])
  all <- rbind(current[!current$package %in% selected$package, , drop = FALSE], selected)
  all[order(all$package), , drop = FALSE]
}
