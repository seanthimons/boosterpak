#' Check Whether the Project Renv Is Active
#'
#' @param root Project root.
#' @return `TRUE` if the project has renv infrastructure and its library is on
#'   the active library paths.
#' @noRd
is_project_renv_active <- function(root = ".") {
  renv_dir <- file.path(root, "renv")
  activate <- file.path(renv_dir, "activate.R")
  if (!dir.exists(renv_dir) || !file.exists(activate)) {
    return(FALSE)
  }
  lib <- renv::paths$library(project = root)
  any(
    normalizePath(.libPaths(), winslash = "/", mustWork = FALSE) == normalizePath(lib, winslash = "/", mustWork = FALSE)
  )
}

#' Check Whether the Project Has Renv Infrastructure
#'
#' @param root Project root.
#' @return `TRUE` if the project has the `renv` directory and its activation
#'   script.
#' @noRd
has_project_renv <- function(root = ".") {
  renv_dir <- file.path(root, "renv")
  activate <- file.path(renv_dir, "activate.R")
  dir.exists(renv_dir) && file.exists(activate)
}

#' Require an Active Project Renv
#'
#' @param root Project root.
#' @return `TRUE`, invisibly.
#' @noRd
ensure_project_renv <- function(root = ".") {
  if (!is_project_renv_active(root)) {
    cli::cli_abort(
      c(
        "No active project-local renv library was found.",
        "i" = "Run {.code boosterpak::init(renv = 'yes')} to bootstrap the project renv, or run {.code renv::init()} and restart R in the project."
      ),
      call = NULL
    )
  }
  invisible(TRUE)
}

#' Resolve the Package Library Strategy
#'
#' @param library Optional package library strategy.
#' @param config Optional parsed project configuration.
#' @return One of `"renv"` or `"active"`.
#' @noRd
resolve_library_strategy <- function(library = NULL, config = NULL) {
  configured <- (config$settings %||% list())$library %||% "renv"
  strategy <- library %||% configured
  if (!is.character(strategy) || length(strategy) != 1 || is.na(strategy)) {
    cli::cli_abort(
      "{.arg library} must be one of {.val renv} or {.val active}.",
      call = NULL
    )
  }
  match.arg(strategy, c("renv", "active"))
}

#' Find the Active Writable Package Library
#'
#' @return The normalized path to the first writable active package library.
#' @noRd
active_package_library <- function() {
  libraries <- .libPaths()
  writable <- libraries[file.access(libraries, mode = 2) == 0]
  if (length(writable) == 0) {
    cli::cli_abort(
      "No writable library was found in {.code .libPaths()}.",
      call = NULL
    )
  }
  normalizePath(writable[[1]], winslash = "/", mustWork = TRUE)
}

#' Resolve the Package Library Path
#'
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return The normalized package library path.
#' @noRd
package_library <- function(root = ".", library = "renv") {
  library <- resolve_library_strategy(library)
  if (identical(library, "active")) {
    active_package_library()
  } else {
    normalizePath(
      renv::paths$library(project = root),
      winslash = "/",
      mustWork = FALSE
    )
  }
}

#' Ensure the Selected Package Library Is Available
#'
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return `TRUE`, invisibly.
#' @noRd
ensure_package_library <- function(root = ".", library = "renv") {
  library <- resolve_library_strategy(library)
  if (identical(library, "renv")) {
    ensure_project_renv(root)
  } else {
    active_package_library()
  }
  invisible(TRUE)
}

#' Initialize Project Renv
#'
#' @param root Project root.
#' @return The project path, invisibly.
#' @noRd
call_renv_init <- function(root = ".") {
  old <- setwd(root)
  on.exit(setwd(old), add = TRUE)
  renv::init(project = root, bare = TRUE, load = TRUE, restart = FALSE)
}

#' Load Project Renv
#'
#' @param root Project root.
#' @return The project path, invisibly.
#' @noRd
call_renv_load <- function(root = ".") {
  renv::load(project = root, quiet = TRUE)
}

#' Check whether renv's Package Manager handling is on
#'
#' Uses the internal `renv:::renv_ppm_enabled()`, which is not a public API.
#' Any failure reads as "off", so the caller falls back to the generic URL.
#'
#' @return A single logical value.
#' @noRd
renv_ppm_handling_enabled <- function() {
  isTRUE(tryCatch(
    utils::getFromNamespace("renv_ppm_enabled", "renv")(),
    error = function(err) FALSE
  ))
}

#' Snapshot the Project Renv Lockfile
#'
#' @param root Project root.
#' @param packages Optional character vector of package names to snapshot.
#' @param update Whether to update package records in the lockfile.
#' @return The lockfile data, invisibly.
#' @noRd
call_renv_snapshot <- function(root = ".", packages = NULL, update = FALSE) {
  old <- setwd(root)
  on.exit(setwd(old), add = TRUE)
  # On glibc Linux the session repos point at the manylinux binary URL. With
  # renv's Package Manager handling on, renv strips that segment from the
  # lockfile's repository URL itself and keeps each package's repository as a
  # name such as "CRAN". Passing the generic URL instead makes renv record the
  # manylinux URL on every package record, because it no longer matches the
  # URL the package was installed from. Only when that handling is off does
  # renv write the URL as given, so pass the generic one then.
  repos <- getOption("repos")
  if (!is.null(repos) && !renv_ppm_handling_enabled()) {
    repos <- portable_ppm_repos(repos)
  }
  result <- renv::snapshot(
    project = root,
    packages = packages,
    repos = repos,
    prompt = FALSE,
    update = update
  )
  tryCatch(
    normalize_lockfile_platform(root),
    error = function(err) {
      cli::cli_warn(c(
        "Could not remove Linux-specific data from {.file renv.lock}.",
        "i" = conditionMessage(err)
      ))
    }
  )
  invisible(result)
}

#' Remove Linux-Specific Data from Lockfile Package Records
#'
#' A lockfile written on Linux should restore on Windows and macOS like one
#' written elsewhere. Packages installed from portable Linux binaries can carry
#' a `Platform` tag, and a record's `Repository` can be a manylinux URL instead
#' of a repository name. This drops the Linux `Platform` tag and maps a
#' `Repository` URL back to the name of the matching lockfile repository, or to
#' the generic Package Manager URL when no repository matches. It also drops
#' repository records for base and recommended packages whose exact version
#' ships in the R system library: R already provides them, and pak refuses to solve a restore
#' that asks to install them again. The lockfile is rewritten only when a
#' record changes.
#'
#' @param root Project root.
#' @param system Named character vector of base and recommended package
#'   versions in the R system libraries.
#' @return The number of package records that changed, invisibly.
#' @noRd
normalize_lockfile_platform <- function(root = ".", system = system_priority_versions()) {
  path <- file.path(root, "renv.lock")
  if (!file.exists(path)) {
    return(invisible(0L))
  }
  lock <- renv::lockfile_read(file = path, project = root)
  result <- portable_lockfile(lock, system)
  if (result$changed > 0L || result$repositories_changed) {
    old_options <- options(renv.verbose = FALSE)
    on.exit(options(old_options), add = TRUE)
    renv::lockfile_write(result$lock, file = path, project = root)
  }
  invisible(result$changed)
}

#' Make a Lockfile Object Portable
#'
#' The in-memory part of [normalize_lockfile_platform()], also applied by
#' [call_renv_restore()] so a lockfile written by plain `renv::snapshot()`
#' restores without rebuilding R's own packages from archived sources.
#'
#' @param lock A lockfile object from `renv::lockfile_read()`.
#' @param system Named character vector of base and recommended package
#'   versions in the R system libraries.
#' @return A list with the updated `lock`, the number of `changed` package
#'   records, and whether the repositories changed (`repositories_changed`).
#' @noRd
portable_lockfile <- function(lock, system = system_priority_versions()) {
  repositories <- lock$R$Repositories %||% list()
  # renv reads the repositories as a list named by repository.
  repo_names <- names(repositories) %||% character()
  portable_repositories <- lapply(repositories, portable_ppm_repos)
  repositories_changed <- !identical(repositories, portable_repositories)
  if (repositories_changed) {
    lock$R$Repositories <- portable_repositories
  }
  repo_urls <- vapply(repositories, function(url) as.character(url)[[1]], character(1))
  repo_urls <- sub("/+$", "", portable_ppm_repos(repo_urls))

  changed <- 0L
  for (name in names(lock$Packages)) {
    record <- lock$Packages[[name]]
    if (
      identical(record$Source, "Repository") &&
        as.character(record$Version %||% NA)[[1]] %in% system[names(system) == name]
    ) {
      lock$Packages[[name]] <- NULL
      changed <- changed + 1L
      next
    }
    before <- record

    platform <- record$Platform
    if (is.character(platform) && length(platform) == 1 && grepl("linux", platform, ignore.case = TRUE)) {
      record$Platform <- NULL
    }

    repository <- record$Repository
    if (is.character(repository) && length(repository) == 1 && grepl("^https?://", repository)) {
      generic <- portable_ppm_repos(repository)
      matched <- match(sub("/+$", "", generic), repo_urls)
      record$Repository <- if (!is.na(matched) && nzchar(repo_names[[matched]])) {
        repo_names[[matched]]
      } else {
        generic
      }
    }

    if (!identical(record, before)) {
      lock$Packages[[name]] <- record
      changed <- changed + 1L
    }
  }
  list(lock = lock, changed = changed, repositories_changed = repositories_changed)
}

#' Get versions of base and recommended packages in the R system library
#'
#' @return A named character vector of versions. A package installed in more
#'   than one system library appears once per copy.
#' @noRd
system_priority_versions <- function() {
  lib_loc <- unique(c(.Library, .Library.site))
  db <- utils::installed.packages(lib.loc = lib_loc[file.exists(lib_loc)])
  db <- db[db[, "Priority"] %in% c("base", "recommended"), , drop = FALSE]
  stats::setNames(db[, "Version"], db[, "Package"])
}

#' Read installed package metadata for dependency checks
#'
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return A matrix like [utils::installed.packages()].
#' @noRd
installed_package_db <- function(root = ".", library = "renv") {
  lib <- package_library(root, library)
  lib_loc <- unique(c(lib, .Library, .Library.site))
  utils::installed.packages(
    lib.loc = lib_loc[file.exists(lib_loc)],
    fields = c("Depends", "Imports", "LinkingTo")
  )
}

#' Find missing hard dependencies for installed packages
#'
#' @param packages Character vector of package names to validate.
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return Character vector of missing hard dependency package names.
#' @noRd
missing_hard_dependencies <- function(packages, root = ".", library = "renv") {
  if (length(packages) == 0) {
    return(character())
  }
  db <- installed_package_db(root, library)
  present <- intersect(packages, rownames(db))
  if (length(present) == 0) {
    return(character())
  }
  seen <- character()
  queue <- present
  missing <- character()

  while (length(queue) > 0) {
    package <- queue[[1]]
    queue <- queue[-1]
    if (package %in% seen || !package %in% rownames(db)) {
      next
    }
    seen <- c(seen, package)
    deps <- parse_hard_dependencies(db[package, c("Depends", "Imports", "LinkingTo")])
    missing <- union(missing, setdiff(deps, rownames(db)))
    queue <- c(queue, intersect(deps, rownames(db)))
  }

  missing
}

#' Parse hard dependency package names from DESCRIPTION fields
#'
#' @param fields Character vector of DESCRIPTION fields.
#' @return Character vector of package names excluding `R`.
#' @noRd
parse_hard_dependencies <- function(fields) {
  fields <- fields[!is.na(fields) & nzchar(fields)]
  if (length(fields) == 0) {
    return(character())
  }
  deps <- trimws(unlist(strsplit(fields, ",", fixed = TRUE), use.names = FALSE))
  deps <- sub("\\s*\\(.*$", "", deps)
  deps <- deps[nzchar(deps) & deps != "R"]
  unique(deps)
}

#' Ensure installed packages have a complete hard dependency closure
#'
#' @param packages Character vector of package names to validate.
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return Newly installed dependency package names, invisibly.
#' @noRd
ensure_dependency_closure <- function(packages, root = ".", library = "renv") {
  missing <- missing_hard_dependencies(packages, root, library)
  if (length(missing) == 0) {
    return(invisible(character()))
  }
  install_via(missing, root, library)
  remaining <- missing_hard_dependencies(packages, root, library)
  if (length(remaining) > 0) {
    cli::cli_abort(
      "Required package dependencies are still missing after install: {remaining}.",
      call = NULL
    )
  }
  invisible(missing)
}

#' Restore the Project Renv Library
#'
#' @param root Project root.
#' @return The restored package records, invisibly.
#' @noRd
call_renv_restore <- function(root = ".", require_binaries = character()) {
  old <- setwd(root)
  on.exit(setwd(old), add = TRUE)
  configure_boosterpak_repositories(verbose = FALSE)
  configure_boosterpak_install_policy(verbose = FALSE)
  scope_windows_native_tar()
  scope_binary_platforms()
  scope_install_workers()
  lockfile <- renv::lockfile_read(project = ".")
  # In memory only: R's own base and recommended packages would otherwise be
  # requested at their (often archived) exact versions and built from source.
  portable <- portable_lockfile(lockfile)$lock
  require_binaries <- setdiff(
    require_binaries,
    setdiff(names(lockfile$Packages), names(portable$Packages))
  )
  lockfile <- portable
  original_records <- lockfile$Packages
  lockfile$Packages <- pin_github_commits(lockfile$Packages)
  abort_if_offline_with_missing(lockfile$Packages, root)
  dead <- scope_reachable_repos()
  lockfile$R$Repositories <- drop_repos_on_hosts_of(lockfile$R$Repositories, dead)
  # The index repair asks pak for repository metadata, which blocks once the
  # repository set has changed (a dead repo was just dropped) and the cache is
  # cold: pak adds CRAN and Bioconductor hosts of its own. Skip it then.
  if (length(dead) == 0) {
    scope_archived_binary_repos(lockfile$Packages)
    lockfile$Packages <- repair_unreachable_index_urls(lockfile$Packages)
  }
  check_required_binaries(original_records, require_binaries)
  result <- renv::restore(project = root, lockfile = lockfile, prompt = FALSE)
  restore_repository_metadata(root, original_records, lockfile$Packages)
  invisible(result)
}

#' Make GitHub Package Records Restore at Their Locked Commit
#'
#' renv's pak restore path installs `RemotePkgRef` when a record has one, which
#' for a GitHub package is the branch (`user/repo@branch`) and silently
#' discards the locked `RemoteSha`. Dropping `RemotePkgRef` from GitHub records
#' that have a commit makes renv build the reference from the host, repo,
#' subdirectory and `RemoteSha` instead. The lockfile on disk is not changed.
#'
#' @param records The `Packages` element of a lockfile.
#' @return `records`, with `RemotePkgRef` removed from GitHub records that have
#'   a `RemoteSha`.
#' @noRd
pin_github_commits <- function(records) {
  for (name in names(records)) {
    record <- records[[name]]
    sha <- record$RemoteSha
    if (identical(record$RemoteType, "github") && is.character(sha) && length(sha) == 1 && nzchar(sha)) {
      records[[name]]$RemotePkgRef <- NULL
    }
  }
  records
}

#' Route Around Index Entries That Point at Missing Directories
#'
#' Posit Package Manager's Windows binary index lists some packages (the
#' recommended ones, e.g. `foreign`) a second time with a `Path:` directory
#' that does not exist, and pak can pick that entry, which 404s the restore.
#' For each locked repository package, this looks at the index entries for its
#' locked version and probes the `Path:` directories they use. If one is
#' missing, the record is rewritten to the entry's working URL (same version),
#' or kept at its locked version when no entry works. The lockfile on disk
#' is not changed, and any failure to look up the index leaves `records`
#' untouched.
#'
#' @param records The `Packages` element of a lockfile.
#' @param meta Function returning pak's index metadata for package names.
#' @param url_ok Function returning whether a URL can be opened.
#' @param repos Repository URLs; the first is probed to detect being offline.
#' @return `records`, with affected records rewritten to `url` records or
#'   retained at their locked versions.
#' @noRd
repair_unreachable_index_urls <- function(
  records,
  meta = function(packages) {
    rows <- pak::meta_list(packages)
    if (nrow(rows) == 0) {
      pak::meta_update()
      rows <- pak::meta_list(packages)
    }
    rows
  },
  url_ok = url_reachable,
  repos = getOption("repos")
) {
  from_repo <- vapply(records, function(record) identical(record$Source, "Repository"), logical(1))
  # Offline, a failed probe would look like a missing directory; and pak's
  # index update has no timeout and hangs on any dead repository, so only look
  # when every repository answers.
  if (!any(from_repo) || !repos_reachable(repos, url_ok, all = TRUE)) {
    return(records)
  }
  rows <- tryCatch(meta(names(records)[from_repo]), error = function(error) NULL)
  if (is.null(rows) || nrow(rows) == 0) {
    return(records)
  }
  rows <- rows[rows$platform != "source", , drop = FALSE]
  urls <- vapply(
    rows$sources,
    function(source) if (length(source)) source[[1]] else NA_character_,
    character(1)
  )
  # Only entries filed under an extra `Path:` directory, at the locked
  # version, can point nowhere; probe those files themselves.
  nested <- dirname(rows$target) != rows$repodir & !is.na(urls)
  locked <- vapply(
    rows$package,
    function(name) {
      if (is.null(records[[name]]$Version)) NA_character_ else records[[name]]$Version
    },
    character(1)
  )
  nested <- nested & (rows$version == locked) %in% TRUE
  broken <- nested
  broken[nested] <- !vapply(urls[nested], url_ok, logical(1))

  repaired <- character()
  unavailable <- character()
  for (name in names(records)[from_repo]) {
    same <- rows$package == name & rows$version == records[[name]]$Version
    if (!any(broken & same)) {
      next
    }
    candidates <- urls[same & !broken & !is.na(urls)]
    working <- Find(url_ok, candidates)
    if (is.null(working)) {
      unavailable <- c(unavailable, name)
    } else {
      records[[name]] <- list(
        Package = name,
        Version = records[[name]]$Version,
        Source = "URL",
        RemoteType = "url",
        RemoteUrl = working
      )
      repaired <- c(repaired, name)
    }
  }
  if (length(repaired)) {
    cli::cli_inform(c(
      "i" = "Restoring {.pkg {repaired}} from direct URLs: the repository index lists them at a missing directory."
    ))
  }
  if (length(unavailable)) {
    cli::cli_warn(c(
      "Keeping the locked request for {.pkg {unavailable}}: the repository index lists them only at a missing directory.",
      i = "Restore may fail until the repository index is fixed; locked versions will not be dropped."
    ))
  }
  records
}

#' Check Whether Configured Repositories Answer
#'
#' @param repos Repository URLs.
#' @param url_ok Function returning whether a URL can be opened.
#' @param all Require every repository to answer, rather than any one.
#' @return A single logical value. With `all = FALSE`, stops at the first
#'   repository that answers.
#' @noRd
repos_reachable <- function(repos = getOption("repos"), url_ok = url_reachable, all = FALSE) {
  repos <- unique(sub("/+$", "", repos[nzchar(repos) & !grepl("@CRAN@", repos, fixed = TRUE)]))
  if (length(repos) == 0) {
    return(FALSE)
  }
  for (repo in repos) {
    if (url_ok(paste0(repo, "/src/contrib/PACKAGES")) != all) {
      return(!all)
    }
  }
  all
}

#' Drop Lockfile Repositories on a Dead Host
#'
#' renv also reads repositories from the lockfile, which may name the dead
#' mirror at a different path (a dated snapshot, say), so match on host. If
#' every listed repository is dead the list is left as it is.
#'
#' @param listed The lockfile's `R$Repositories`.
#' @param dead URLs of repositories that did not answer.
#' @return `listed`, without entries on the hosts of `dead`.
#' @noRd
drop_repos_on_hosts_of <- function(listed, dead) {
  host <- function(url) sub("^[a-z]+://([^/]+).*$", "\\1", url)
  on_dead <- unlist(lapply(listed, host)) %in% host(dead)
  if (length(dead) == 0 || length(listed) == 0 || all(on_dead)) listed else listed[!on_dead]
}

#' Leave Unreachable Repositories Out of the Restore
#'
#' renv and pak block for minutes on a repository that never answers, so a
#' down mirror (say Package Manager) would stall a restore that the remaining
#' repositories could serve. Repositories that do not answer are removed from
#' `repos` and `renv.config.repos.override` for the calling function, and the
#' options are restored on exit. If none answers, nothing is changed.
#'
#' @param envir Frame whose exit restores the options.
#' @param url_ok Function returning whether a URL can be opened.
#' @return The dropped repository URLs, invisibly.
#' @noRd
scope_reachable_repos <- function(envir = parent.frame(), url_ok = url_reachable) {
  clean <- function(repos) sub("/+$", "", repos)
  urls <- unique(clean(c(getOption("repos"), getOption("renv.config.repos.override"))))
  urls <- urls[nzchar(urls) & !grepl("@CRAN@", urls, fixed = TRUE)]
  alive <- vapply(urls, function(url) url_ok(paste0(url, "/src/contrib/PACKAGES")), logical(1))
  if (all(alive) || !any(alive)) {
    return(invisible(character()))
  }
  dead <- urls[!alive]
  keep <- function(repos) repos[!clean(repos) %in% dead]
  old <- options("repos", "renv.config.repos.override")
  new <- lapply(old, function(repos) if (is.null(repos)) NULL else keep(repos))
  options(new)
  do.call(on.exit, list(bquote(options(.(old))), add = TRUE), envir = envir)
  cli::cli_warn(c(
    "Skipping unreachable {cli::qty(length(dead))}repositor{?y/ies}: {.url {dead}}",
    i = "Packages will be restored from the remaining repositories."
  ))
  invisible(dead)
}

#' Stop Early When Nothing Can Be Fetched
#'
#' With no network, renv's pak restore blocks for minutes without a message.
#' This aborts only when no configured repository answers and a locked
#' package is not already installed at its locked version; one repository
#' being down is fine, since the others can still serve the restore.
#'
#' @param records The `Packages` element of a lockfile.
#' @param root Project root.
#' @param repos Repository URLs.
#' @param url_ok Function returning whether a URL can be opened.
#' @return `NULL`, invisibly.
#' @noRd
abort_if_offline_with_missing <- function(
  records,
  root = ".",
  repos = getOption("repos"),
  url_ok = url_reachable
) {
  libraries <- c(renv::paths$library(project = root), .Library, .Library.site)
  installed <- function(name, version) {
    for (library in libraries) {
      description <- file.path(library, name, "DESCRIPTION")
      found <- if (file.exists(description)) {
        tryCatch(unname(read.dcf(description, "Version")[1, 1]), error = function(error) NA_character_)
      }
      if (identical(found, version)) {
        return(TRUE)
      }
    }
    FALSE
  }
  missing <- names(records)[
    !vapply(
      names(records),
      function(name) {
        installed(name, as.character(records[[name]]$Version))
      },
      logical(1)
    )
  ]
  if (length(missing) == 0 || repos_reachable(repos, url_ok)) {
    return(invisible(NULL))
  }
  cli::cli_abort(
    c(
      "No package repository is reachable, and {length(missing)} locked package{?s} {?is/are} not installed.",
      i = "Check the network connection, then run the restore again."
    ),
    call = NULL
  )
}

#' Check Whether a URL Can Be Opened
#'
#' @param url URL to open.
#' @return `TRUE` if the server answers with a success status.
#' @noRd
url_reachable <- function(url) {
  old <- options(timeout = 10)
  on.exit(options(old), add = TRUE)
  tryCatch(
    {
      connection <- suppressWarnings(url(url, "rb"))
      close(connection)
      TRUE
    },
    error = function(error) FALSE
  )
}

#' Prefer Windows' Native tar for Pak
#'
#' On Windows with Rtools on the PATH, pak's subprocesses run Rtools' GNU tar,
#' which reads a `C:/` archive path as a remote host and fails. pkgdepends then
#' falls back to starting an R process per archive, with no cap. Pointing `TAR`
#' at the built-in `tar.exe` avoids that. renv sets `TAR` to `"internal"` when
#' it is unset, which pkgdepends cannot run, so that counts as unset. Any other
#' `TAR` the user set is left alone, and the prior value is restored on exit.
#' pak reuses its subprocess, so this only helps if it runs before pak starts.
#'
#' @param envir Frame whose exit restores `TAR`.
#' @return The tar path used, or `NULL` when nothing was changed, invisibly.
#' @noRd
scope_windows_native_tar <- function(envir = parent.frame()) {
  old <- Sys.getenv("TAR")
  if (.Platform$OS.type != "windows" || !old %in% c("", "internal")) {
    return(invisible(NULL))
  }
  tar <- file.path(Sys.getenv("SystemRoot", "C:/Windows"), "System32", "tar.exe")
  if (!file.exists(tar)) {
    return(invisible(NULL))
  }
  Sys.setenv(TAR = tar)
  restore <- bquote(if (nzchar(.(old))) Sys.setenv(TAR = .(old)) else Sys.unsetenv("TAR"))
  do.call(on.exit, list(restore, add = TRUE), envir = envir)
  invisible(tar)
}

#' Install Packages with Pak
#'
#' @param packages Character vector of package specifications to install.
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return `packages`, invisibly.
#' @noRd
install_via <- function(packages, root = ".", library = "renv") {
  if (length(packages) == 0) {
    return(invisible(character()))
  }
  old <- setwd(root)
  on.exit(setwd(old), add = TRUE)
  configure_boosterpak_install_policy(verbose = FALSE)
  tryCatch(
    pak_install_packages(packages, package_library(root, library)),
    error = rethrow_github_rate_limit
  )
  invisible(packages)
}

#' Cap pak's parallel install workers for the calling frame
#'
#' pak starts one install worker per logical CPU unless `Ncpus` is set
#' (`?pak-config`), and parallel source builds can exhaust memory. An explicit
#' `Ncpus` is left alone. The option is restored on exit.
#'
#' @param envir Calling frame in which to register option restoration.
#' @param workers Number of workers to use when `Ncpus` is unset.
#' @return NULL, invisibly.
#' @noRd
scope_install_workers <- function(envir = parent.frame(), workers = 2L) {
  # ponytail: fixed cap of 2 trades binary-install speed on big machines for
  # bounded memory; set options(Ncpus = n) to override.
  if (!is.null(getOption("Ncpus"))) {
    return(invisible(NULL))
  }
  old <- options(Ncpus = workers)
  restore <- bquote(options(.(old)))
  do.call(on.exit, list(restore, add = TRUE), envir = envir)
  invisible(NULL)
}

#' Install Packages with Pak into One Library
#'
#' @param packages Character vector of package specifications to install.
#' @param lib Library path to install into.
#' @return The pak installation result, invisibly.
#' @noRd
pak_install_packages <- function(packages, lib) {
  scope_windows_native_tar()
  scope_binary_platforms()
  scope_install_workers()
  invisible(pak::pkg_install(packages, lib = lib, upgrade = FALSE))
}

#' Install Pak with Renv
#'
#' @param root Project root.
#' @return `"pak"`, invisibly.
#' @noRd
install_pak_via_renv <- function(root = ".") {
  old <- setwd(root)
  on.exit(setwd(old), add = TRUE)
  configure_boosterpak_repositories(verbose = FALSE)
  configure_boosterpak_install_policy(verbose = FALSE)
  renv::install("pak", prompt = FALSE)
  invisible("pak")
}

#' Hydrate Packages into the Project Renv Library
#'
#' @param packages Character vector of package names to hydrate.
#' @param root Project root.
#' @return `packages`, invisibly.
#' @noRd
hydrate_via_renv <- function(packages, root = ".") {
  if (length(packages) == 0) {
    return(invisible(character()))
  }
  renv::hydrate(
    project = root,
    packages = packages,
    library = renv::paths$library(project = root),
    prompt = FALSE,
    report = FALSE
  )
  invisible(packages)
}

#' Select Missing Packages with Plain Install Specifications
#'
#' @param packages Character vector of package names.
#' @param install_specs Character vector of corresponding install
#'   specifications.
#' @param missing Character vector of missing package names.
#' @return The missing package names whose install specifications are plain
#'   package names.
#' @noRd
plain_missing_packages <- function(packages, install_specs, missing) {
  missing_specs <- install_specs[packages %in% missing]
  missing_packages <- packages[packages %in% missing]
  missing_packages[missing_specs == missing_packages]
}

#' Find Missing Packages
#'
#' @param packages Character vector of package names.
#' @param root Project root.
#' @param library Package library strategy, either `"renv"` or `"active"`.
#' @return A character vector of packages absent from the selected library.
#' @noRd
missing_packages <- function(packages, root = ".", library = "renv") {
  lib <- package_library(root, library)
  installed <- vapply(
    packages,
    function(package) {
      file.exists(file.path(lib, package, "DESCRIPTION"))
    },
    logical(1),
    USE.NAMES = FALSE
  )
  packages[!installed]
}
