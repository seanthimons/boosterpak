fake_installed_db <- function(versions, base = character()) {
  packages <- names(versions)
  db <- matrix(
    NA_character_,
    nrow = length(packages),
    ncol = 6,
    dimnames = list(
      packages,
      c("Package", "Version", "Priority", "Depends", "Imports", "LinkingTo")
    )
  )
  db[, "Package"] <- packages
  db[, "Version"] <- unname(versions)
  db[intersect(packages, base), "Priority"] <- "base"
  db["boosterpak", "Imports"] <- "cli, pak, renv, utils"
  db
}

write_upgrade_lock <- function(root) {
  lock <- list(
    R = list(
      Version = "0.0.1",
      Repositories = list(list(Name = "CRAN", URL = "https://cran.rstudio.com/"))
    ),
    Packages = list(
      renv = list(Package = "renv", Version = "1.2.3", Source = "Repository"),
      pak = list(Package = "pak", Version = "0.9.5", Source = "Repository"),
      boosterpak = list(Package = "boosterpak", Version = "0.9.2", Source = "Repository"),
      cli = list(Package = "cli", Version = "3.6.5", Source = "Repository"),
      utils = list(Package = "utils", Version = "4.0.0", Source = "Repository")
    )
  )
  jsonlite::write_json(lock, file.path(root, "renv.lock"), auto_unbox = TRUE, pretty = TRUE)
}

upgrade_installed_versions <- function() {
  c(renv = "1.3.1", pak = "0.11.1", boosterpak = "0.9.2", cli = "3.6.6", utils = "4.6.1")
}

test_that("upgrade_project dry run previews lockfile changes without touching files", {
  withr::local_options(list(
    repos = c(CRAN = "https://cran.rstudio.com/"),
    renv.config.repos.override = NULL,
    renv.config.pak.enabled = FALSE,
    renv.config.ppm.enabled = FALSE,
    install.packages.compile.from.source = "interactive",
    install.packages.check.source = "yes",
    boosterpak.configure_repositories = TRUE,
    boosterpak.default_cran_mirrors = character(),
    boosterpak.configure_install_policy = TRUE
  ))
  withr::local_envvar(
    RENV_CONFIG_REPOS_OVERRIDE = NA,
    BOOSTERPAK_DEFAULT_CRAN_MIRRORS = NA,
    BOOSTERPAK_CONFIGURE_INSTALL_POLICY = NA
  )
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  write_upgrade_lock(root)
  dir.create(file.path(root, "renv"), showWarnings = FALSE)
  writeLines("# old activate", file.path(root, "renv", "activate.R"))
  lock_before <- readLines(file.path(root, "renv.lock"), warn = FALSE)
  before <- list.files(root, all.files = TRUE, recursive = TRUE, no.. = TRUE)

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") character(),
    installed_package_db = function(root = ".", library = "renv") {
      fake_installed_db(upgrade_installed_versions(), base = "utils")
    },
    .package = "boosterpak"
  )

  report <- upgrade_project(root, dry_run = TRUE, verbose = FALSE)

  expect_true(report$dry_run)
  expect_true(any(grepl("R version: 0.0.1 -> ", report$preview, fixed = TRUE)))
  expect_true(any(grepl(
    "CRAN repository: https://cran.rstudio.com/ -> https://packagemanager.posit.co/cran/latest",
    report$preview,
    fixed = TRUE
  )))
  expect_true(any(grepl("  renv: 1.2.3 -> 1.3.1", report$preview, fixed = TRUE)))
  expect_true(any(grepl("  pak: 0.9.5 -> 0.11.1", report$preview, fixed = TRUE)))
  expect_false(any(grepl("boosterpak:", report$preview, fixed = TRUE)))
  expect_true(any(grepl("  cli: 3.6.5 -> 3.6.6", report$preview, fixed = TRUE)))
  expect_false(any(grepl("utils", report$preview, fixed = TRUE)))
  expect_true(any(grepl("would snapshot workflow packages", report$actions, fixed = TRUE)))
  expect_true(any(grepl("renv/activate.R", report$paths, fixed = TRUE)))
  expect_true(any(grepl("renv.lock", report$paths, fixed = TRUE)))
  expect_equal(
    list.files(root, all.files = TRUE, recursive = TRUE, no.. = TRUE),
    before
  )
  expect_equal(readLines(file.path(root, "renv.lock"), warn = FALSE), lock_before)
  expect_equal(readLines(file.path(root, "renv", "activate.R"), warn = FALSE), "# old activate")
})

test_that("upgrade_project dry run prints the preview and touched files by default", {
  withr::local_options(list(
    repos = c(CRAN = "https://cran.rstudio.com/"),
    boosterpak.configure_repositories = FALSE,
    boosterpak.configure_install_policy = FALSE
  ))
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  write_upgrade_lock(root)

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") character(),
    installed_package_db = function(root = ".", library = "renv") {
      fake_installed_db(upgrade_installed_versions(), base = "utils")
    },
    .package = "boosterpak"
  )

  expect_message(upgrade_project(root, dry_run = TRUE), "Lockfile preview")
  expect_message(upgrade_project(root, dry_run = TRUE), "Files a real run would touch")
  expect_message(upgrade_project(root, dry_run = TRUE), "git diff")
})

test_that("upgrade_project dry run reports snapshot = FALSE without a lockfile preview", {
  withr::local_options(list(
    boosterpak.configure_repositories = FALSE,
    boosterpak.configure_install_policy = FALSE
  ))
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  write_upgrade_lock(root)

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") character(),
    installed_package_db = function(root = ".", library = "renv") {
      stop("installed packages must not be read when snapshot = FALSE")
    },
    .package = "boosterpak"
  )

  report <- upgrade_project(root, dry_run = TRUE, snapshot = FALSE, verbose = FALSE)

  expect_true(any(grepl("snapshot = FALSE", report$skipped, fixed = TRUE)))
  expect_length(report$preview, 0)
  expect_false(any(grepl("renv.lock", report$paths, fixed = TRUE)))
})

test_that("upgrade_project snapshot = FALSE leaves renv.lock unwritten", {
  withr::local_options(list(
    boosterpak.configure_repositories = FALSE,
    boosterpak.configure_install_policy = FALSE
  ))
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  snapshot_calls <- 0L
  ensured <- NULL

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") character(),
    ensure_dependency_closure = function(packages, root = ".", library = "renv") {
      ensured <<- packages
      invisible(character())
    },
    call_renv_snapshot = function(root = ".", packages = NULL, update = FALSE) {
      snapshot_calls <<- snapshot_calls + 1L
    },
    .package = "boosterpak"
  )

  report <- upgrade_project(root, snapshot = FALSE, verbose = FALSE)

  expect_equal(snapshot_calls, 0L)
  expect_equal(ensured, c("renv", "pak", "boosterpak"))
  expect_true(any(grepl("renv.lock not written: snapshot = FALSE", report$skipped, fixed = TRUE)))
  expect_false(any(grepl("renv.lock", report$paths, fixed = TRUE)))
})

test_that("upgrade_project reports renv.lock and activate.R as touched after a snapshot", {
  withr::local_options(list(
    boosterpak.configure_repositories = FALSE,
    boosterpak.configure_install_policy = FALSE
  ))
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  dir.create(file.path(root, "renv"), showWarnings = FALSE)
  writeLines("# old activate", file.path(root, "renv", "activate.R"))

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") character(),
    ensure_dependency_closure = function(packages, root = ".", library = "renv") {
      invisible(character())
    },
    call_renv_snapshot = function(root = ".", packages = NULL, update = FALSE) {
      writeLines("# new activate", file.path(root, "renv", "activate.R"))
    },
    .package = "boosterpak"
  )

  report <- upgrade_project(root, verbose = FALSE)

  expect_true(any(grepl("renv.lock", report$paths, fixed = TRUE)))
  expect_true(any(grepl("renv/activate.R", report$paths, fixed = TRUE)))
  expect_true(any(grepl("updated renv/activate.R", report$actions, fixed = TRUE)))
})

test_that("upgrade_project validates snapshot", {
  root <- withr::local_tempdir()

  expect_error(
    upgrade_project(root, snapshot = NA, verbose = FALSE),
    "snapshot must be TRUE or FALSE"
  )
  expect_error(
    upgrade_project(root, snapshot = "no", verbose = FALSE),
    "snapshot must be TRUE or FALSE"
  )
})

test_that("upgrade_project aborts without boosters.toml and does not write", {
  root <- withr::local_tempdir()

  expect_error(upgrade_project(root, verbose = FALSE), "repairs existing boosterpak projects")
  expect_length(list.files(root, all.files = TRUE, no.. = TRUE), 0)
})

test_that("lockfile preview helpers read both lockfile repository layouts", {
  expect_equal(
    boosterpak:::lockfile_cran_url(list(
      R = list(
        Repositories = list(
          list(Name = "CRAN", URL = "https://cran.rstudio.com"),
          list(Name = "BioCsoft", URL = "https://bioc.example")
        )
      )
    )),
    "https://cran.rstudio.com"
  )
  expect_equal(
    boosterpak:::lockfile_cran_url(list(R = list(Repositories = list(CRAN = "https://legacy.example")))),
    "https://legacy.example"
  )
  expect_true(is.na(boosterpak:::lockfile_cran_url(list())))
  expect_equal(
    boosterpak:::lockfile_change_line("R version", "4.5.1", "4.5.1"),
    "R version: 4.5.1 (unchanged)"
  )
  expect_equal(
    boosterpak:::lockfile_change_line("R version", NA_character_, "4.6.1"),
    "R version: (none) -> 4.6.1"
  )
  expect_equal(
    boosterpak:::lockfile_package_change("pak", "0.9.5", NA_character_),
    "pak: 0.9.5 -> (will be installed)"
  )
  expect_equal(
    boosterpak:::lockfile_package_change("pak", NA_character_, "0.11.1"),
    "pak: not in lockfile -> 0.11.1"
  )
})

test_that("installed hard closure skips base packages and keeps missing dependencies", {
  db <- fake_installed_db(
    c(boosterpak = "0.9.2", cli = "3.6.6", renv = "1.3.1", utils = "4.6.1"),
    base = "utils"
  )

  closure <- boosterpak:::installed_hard_closure(c("renv", "boosterpak", "missingpkg"), db)

  # pak is a dependency that is not installed in this fake library; it is kept
  # so the preview can report it.
  expect_setequal(closure, c("renv", "boosterpak", "cli", "pak", "missingpkg"))
})

test_that("rate-limit detection matches GitHub limit wording only", {
  rate_limited <- c(
    "GitHub API rate limit exceeded for 203.0.113.7",
    "API rate limit exceeded",
    "GitHub: HTTP 429 Too Many Requests",
    "GET https://api.github.com/repos/x/y: HTTP 403 Forbidden on GitHub"
  )
  for (message in rate_limited) {
    expect_true(boosterpak:::is_github_rate_limit_error(message), info = message)
  }

  not_rate_limited <- c(
    "package 'nopkg' was not found",
    "HTTP 403 Forbidden",
    "network unreachable",
    "CRAN mirror rate limit reached, try again later",
    ""
  )
  for (message in not_rate_limited) {
    expect_false(boosterpak:::is_github_rate_limit_error(message), info = message)
  }
})

test_that("a bare GitHub 403 is hedged rather than stated as a rate limit", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)

  message <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(
      simpleError("GET https://api.github.com/repos/x/y: HTTP 403 Forbidden")
    ),
    error = conditionMessage
  )

  expect_match(message, "GitHub may have rate-limited or refused the request.", fixed = TRUE)
  expect_false(grepl("GitHub rate limit reached.", message, fixed = TRUE))
  expect_match(message, "GITHUB_PAT", fixed = TRUE)
})

test_that("rate-limit detection reads the parent conditions", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)
  # A plain condition, unlike rlang_error, does not fold the parent text into
  # conditionMessage(), so the rate-limit text is reachable only through $parent.
  wrapped <- structure(
    class = c("error", "condition"),
    list(
      message = "Failed to install workflow packages.",
      call = NULL,
      parent = simpleError("GitHub API rate limit exceeded for 203.0.113.7")
    )
  )
  expect_equal(conditionMessage(wrapped), "Failed to install workflow packages.")
  expect_equal(
    boosterpak:::condition_chain_messages(wrapped),
    c(
      "Failed to install workflow packages.",
      "GitHub API rate limit exceeded for 203.0.113.7"
    )
  )

  message <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(wrapped),
    error = conditionMessage
  )

  expect_match(message, "Failed to install workflow packages.", fixed = TRUE)
  expect_match(message, "GitHub rate limit reached.", fixed = TRUE)
  expect_true(boosterpak:::is_github_rate_limit_error(
    boosterpak:::condition_chain_messages(wrapped)[[2]]
  ))
})

test_that("the hint gives PowerShell and POSIX token commands", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)

  hint <- boosterpak:::github_rate_limit_hint("rate limit")

  expect_match(hint, "export GITHUB_PAT=$(gh auth token)", fixed = TRUE)
  expect_match(hint, "$env:GITHUB_PAT = gh auth token", fixed = TRUE)
})

test_that("rate-limit hint never prints a token value", {
  secret <- "ghp_TESTONLYSECRETVALUE123"
  withr::local_envvar(GITHUB_PAT = secret, GITHUB_TOKEN = NA)

  message <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(simpleError("API rate limit exceeded")),
    error = conditionMessage
  )

  expect_match(message, "API rate limit exceeded", fixed = TRUE)
  expect_match(message, "GitHub rate limit reached.", fixed = TRUE)
  expect_match(message, "already set", fixed = TRUE)
  expect_match(message, "gh auth token", fixed = TRUE)
  expect_false(grepl(secret, message, fixed = TRUE))
})

test_that("rate-limit hint reports when no token is set", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)

  message <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(simpleError("HTTP 429 Too Many Requests from GitHub")),
    error = conditionMessage
  )

  expect_match(message, "No GitHub token is set", fixed = TRUE)
})

test_that("rate-limit rethrow passes other errors through and does not repeat the hint", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)

  other <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(simpleError("network unreachable")),
    error = conditionMessage
  )
  expect_equal(other, "network unreachable")

  once <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(simpleError("API rate limit exceeded")),
    error = conditionMessage
  )
  twice <- tryCatch(
    boosterpak:::rethrow_github_rate_limit(simpleError(once)),
    error = conditionMessage
  )
  expect_equal(twice, once)
  expect_equal(lengths(regmatches(twice, gregexpr("GitHub rate limit reached.", twice, fixed = TRUE))), 1L)
})

test_that("install_via adds the rate-limit hint and keeps other failures unchanged", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)
  root <- withr::local_tempdir()
  installed_specs <- NULL

  local_mocked_bindings(
    configure_boosterpak_install_policy = function(verbose = TRUE) invisible(character()),
    package_library = function(root = ".", library = "renv") file.path(root, "lib"),
    pak_install_packages = function(packages, lib) {
      installed_specs <<- packages
      stop("GitHub API rate limit exceeded", call. = FALSE)
    },
    .package = "boosterpak"
  )

  expect_error(
    boosterpak:::install_via("seanthimons/boosterpak", root),
    "GitHub rate limit reached"
  )
  expect_equal(installed_specs, "seanthimons/boosterpak")

  local_mocked_bindings(
    pak_install_packages = function(packages, lib) stop("network unreachable", call. = FALSE),
    .package = "boosterpak"
  )
  error <- tryCatch(
    boosterpak:::install_via("cli", root),
    error = conditionMessage
  )
  expect_equal(error, "network unreachable")
})

test_that("workflow install reports the rate-limit hint in the rescue warnings", {
  withr::local_envvar(GITHUB_PAT = NA, GITHUB_TOKEN = NA)
  withr::local_options(list(
    boosterpak.configure_repositories = FALSE,
    boosterpak.configure_install_policy = FALSE
  ))
  root <- withr::local_tempdir()
  boosterpak:::write_default_config(root)
  report <- boosterpak:::.rescue_report(root, dry_run = FALSE)

  local_mocked_bindings(
    has_project_renv = function(root = ".") TRUE,
    .rescue_has_package = function(package) TRUE,
    is_project_renv_active = function(root = ".") TRUE,
    missing_packages = function(packages, root = ".") "boosterpak",
    hydrate_via_renv = function(packages, root = ".") invisible(packages),
    self_install_spec = function(desc = NULL) "seanthimons/boosterpak",
    configure_boosterpak_install_policy = function(verbose = TRUE) invisible(character()),
    pak_install_packages = function(packages, lib) {
      stop("GitHub API rate limit exceeded for 203.0.113.7", call. = FALSE)
    },
    .package = "boosterpak"
  )

  report <- boosterpak:::.rescue_workflow_packages(root, FALSE, report)

  expect_true(any(grepl("workflow package install skipped", report$warnings, fixed = TRUE)))
  expect_true(any(grepl("GitHub API rate limit exceeded", report$warnings, fixed = TRUE)))
  expect_true(any(grepl("GitHub rate limit reached.", report$warnings, fixed = TRUE)))
})

test_that("lockfile preview shows the generic Package Manager CRAN URL for manylinux repos", {
  root <- withr::local_tempdir()
  write_upgrade_lock(root)
  manylinux <- c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")

  local_mocked_bindings(
    installed_package_db = function(root = ".", library = "renv") {
      fake_installed_db(upgrade_installed_versions(), base = "utils")
    },
    .package = "boosterpak"
  )

  preview <- workflow_lockfile_preview(
    root,
    c("renv", "pak", "boosterpak"),
    repos = manylinux
  )

  expect_true(any(grepl(
    "CRAN repository: https://cran.rstudio.com/ -> https://packagemanager.posit.co/cran/latest",
    preview$lines,
    fixed = TRUE
  )))
  expect_false(any(grepl("manylinux", preview$lines, fixed = TRUE)))
})

test_that("call_renv_snapshot keeps the session repos while renv strips the platform segment", {
  root <- withr::local_tempdir()
  manylinux <- c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  withr::local_options(list(repos = manylinux))
  captured <- NULL

  local_mocked_bindings(
    renv_ppm_handling_enabled = function() TRUE,
    .package = "boosterpak"
  )
  local_mocked_bindings(
    snapshot = function(...) {
      captured <<- list(...)
      invisible(NULL)
    },
    .package = "renv"
  )

  call_renv_snapshot(root, packages = c("renv", "pak"), update = TRUE)

  # Passing the generic URL here makes renv record the manylinux URL as each
  # package's repository, so the session value must go through unchanged.
  expect_equal(captured$repos, manylinux)
  expect_equal(captured$packages, c("renv", "pak"))
  expect_true(captured$update)
  expect_identical(getOption("repos"), manylinux)
})

test_that("call_renv_snapshot passes the generic URL when renv Package Manager handling is off", {
  root <- withr::local_tempdir()
  withr::local_options(list(
    repos = c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  ))
  captured <- NULL

  local_mocked_bindings(
    renv_ppm_handling_enabled = function() FALSE,
    .package = "boosterpak"
  )
  local_mocked_bindings(
    snapshot = function(...) {
      captured <<- list(...)
      invisible(NULL)
    },
    .package = "renv"
  )

  call_renv_snapshot(root)

  expect_equal(
    captured$repos,
    c(CRAN = "https://packagemanager.posit.co/cran/latest")
  )
  expect_identical(
    getOption("repos"),
    c(CRAN = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest")
  )
})

test_that("call_renv_snapshot strips Linux URLs and Platform tags from the lockfile", {
  skip_if_not_installed("renv")
  root <- withr::local_tempdir()
  generic <- "https://packagemanager.posit.co/cran/latest"
  manylinux <- "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/latest"
  platform <- "x86_64-pc-linux-gnu-manylinux_2_17"
  lock <- list(
    R = list(
      Version = "4.6.1",
      Repositories = list(list(Name = "CRAN", URL = generic))
    ),
    Packages = list(
      cli = list(
        Package = "cli",
        Version = "3.6.6",
        Source = "Repository",
        Repository = manylinux,
        Platform = platform
      ),
      rlang = list(
        Package = "rlang",
        Version = "1.2.0",
        Source = "Repository",
        Repository = "CRAN",
        Platform = platform
      ),
      here = list(Package = "here", Version = "1.0.2", Source = "Repository", Repository = generic),
      jsonlite = list(Package = "jsonlite", Version = "2.0.0", Source = "Repository", Repository = "CRAN"),
      other = list(Package = "other", Version = "1.0.0", Source = "Repository", Repository = "https://example.org/cran")
    )
  )
  jsonlite::write_json(lock, file.path(root, "renv.lock"), auto_unbox = TRUE, pretty = TRUE)
  withr::local_options(list(repos = c(CRAN = manylinux)))
  local_mocked_bindings(
    renv_ppm_handling_enabled = function() TRUE,
    .package = "boosterpak"
  )
  local_mocked_bindings(snapshot = function(...) invisible(NULL), .package = "renv")

  call_renv_snapshot(root)

  records <- renv::lockfile_read(file = file.path(root, "renv.lock"), project = root)$Packages
  repository <- vapply(records, function(record) record$Repository, character(1))
  expected <- c(cli = "CRAN", rlang = "CRAN", here = "CRAN", jsonlite = "CRAN", other = "https://example.org/cran")
  # renv writes records alphabetically, so compare by name.
  expect_equal(repository[names(expected)], expected)
  expect_null(records$cli$Platform)
  expect_null(records$rlang$Platform)
  text <- paste(readLines(file.path(root, "renv.lock")), collapse = "\n")
  expect_false(grepl("__linux__|manylinux|\"Platform\"", text))
})

test_that("normalize_lockfile_platform leaves a portable lockfile untouched", {
  skip_if_not_installed("renv")
  root <- withr::local_tempdir()
  write_upgrade_lock(root)
  path <- file.path(root, "renv.lock")
  before <- readLines(path)
  mtime <- file.mtime(path)

  expect_identical(normalize_lockfile_platform(root), 0L)
  expect_identical(readLines(path), before)
  expect_identical(file.mtime(path), mtime)
  expect_identical(normalize_lockfile_platform(withr::local_tempdir()), 0L)
})

test_that("normalize_lockfile_platform drops packages that ship with R", {
  skip_if_not_installed("renv")
  root <- withr::local_tempdir()
  lock <- list(
    R = list(Version = "4.6.1", Repositories = list(list(Name = "CRAN", URL = "https://cran.rstudio.com/"))),
    Packages = list(
      MASS = list(
        Package = "MASS",
        Version = "7.3-65",
        Source = "Repository",
        Repository = "CRAN",
        Priority = "recommended"
      ),
      lattice = list(
        Package = "lattice",
        Version = "0.23-0",
        Source = "Repository",
        Repository = "CRAN",
        Priority = "recommended"
      ),
      class = list(
        Package = "class",
        Version = "7.3-23",
        Source = "GitHub",
        RemoteType = "github",
        RemoteUsername = "cran",
        RemoteRepo = "class",
        RemoteSha = "0123456789abcdef0123456789abcdef01234567"
      ),
      boot = list(Package = "boot", Source = "Repository", Repository = "CRAN"),
      cli = list(Package = "cli", Version = "3.6.6", Source = "Repository", Repository = "CRAN")
    )
  )
  jsonlite::write_json(lock, file.path(root, "renv.lock"), auto_unbox = TRUE, pretty = TRUE)
  # A GitHub install and a record without a version are not R's own copies.
  # The system copy of lattice is older, so its pinned version stays.
  system <- c(MASS = "7.3-65", lattice = "0.22-7", class = "7.3-23", boot = "1.3-32", stats = "4.6.1")

  expect_identical(normalize_lockfile_platform(root, system = system), 1L)
  records <- renv::lockfile_read(file = file.path(root, "renv.lock"), project = root)$Packages
  expect_setequal(names(records), c("lattice", "class", "boot", "cli"))
  expect_identical(normalize_lockfile_platform(root, system = system), 0L)
})

test_that("system_priority_versions lists base and recommended packages", {
  versions <- system_priority_versions()
  expect_identical(unname(versions[names(versions) == "stats"]), as.character(getRversion()))
  expect_false("cli" %in% names(versions))
})

test_that("renv_ppm_handling_enabled reads renv's own setting and fails closed", {
  skip_if_not_installed("renv")
  withr::local_options(list(renv.config.ppm.enabled = FALSE))
  withr::local_envvar(RENV_PPM_ENABLED = NA, RENV_CONFIG_PPM_ENABLED = NA)

  expect_false(renv_ppm_handling_enabled())

  # With the setting on, only the mocked lookup decides the result: a lookup
  # that works gives TRUE, one that fails gives FALSE.
  withr::local_options(list(renv.config.ppm.enabled = TRUE))
  local_mocked_bindings(
    getFromNamespace = function(...) function() TRUE,
    .package = "utils"
  )
  expect_true(renv_ppm_handling_enabled())

  local_mocked_bindings(
    getFromNamespace = function(...) stop("renv changed its internals"),
    .package = "utils"
  )
  expect_false(renv_ppm_handling_enabled())
})

test_that("pin_github_commits drops RemotePkgRef only from SHA-pinned GitHub records", {
  records <- list(
    pinned = list(
      Package = "pinned",
      RemoteType = "github",
      RemotePkgRef = "o/r@main",
      RemoteRef = "main",
      RemoteSha = "09a023286cde3d66755a2a2f2033156c85da142e"
    ),
    no_sha = list(Package = "no_sha", RemoteType = "github", RemotePkgRef = "o/r@main"),
    empty_sha = list(Package = "empty_sha", RemoteType = "github", RemotePkgRef = "o/r@main", RemoteSha = ""),
    cran = list(Package = "cran", Source = "Repository", RemotePkgRef = "cran", RemoteSha = "abc")
  )

  out <- pin_github_commits(records)

  expect_null(out$pinned$RemotePkgRef)
  expect_equal(out$pinned$RemoteRef, "main")
  expect_equal(out$pinned$RemoteSha, records$pinned$RemoteSha)
  expect_equal(out$no_sha, records$no_sha)
  expect_equal(out$empty_sha, records$empty_sha)
  expect_equal(out$cran, records$cran)
  expect_equal(pin_github_commits(list()), list())
})

test_that("call_renv_restore restores from the pinned lockfile object", {
  root <- withr::local_tempdir()
  restore_args <- NULL

  local_mocked_bindings(
    configure_boosterpak_repositories = function(verbose = TRUE) invisible(character()),
    configure_boosterpak_install_policy = function(verbose = TRUE) invisible(character()),
    scope_windows_native_tar = function(envir = parent.frame()) invisible(NULL),
    abort_if_offline_with_missing = function(...) invisible(NULL),
    scope_reachable_repos = function(...) character(),
    repair_unreachable_index_urls = function(records, ...) records,
    .package = "boosterpak"
  )
  local_mocked_bindings(
    lockfile_read = function(...) {
      list(
        Packages = list(
          boosterpak = list(
            Package = "boosterpak",
            RemoteType = "github",
            RemotePkgRef = "o/r@main",
            RemoteSha = "abc123"
          )
        )
      )
    },
    restore = function(...) restore_args <<- list(...),
    .package = "renv"
  )

  call_renv_restore(root)

  expect_null(restore_args$lockfile$Packages$boosterpak$RemotePkgRef)
  expect_equal(restore_args$lockfile$Packages$boosterpak$RemoteSha, "abc123")
  expect_equal(restore_args$project, root)
  expect_false(restore_args$prompt)
})

test_that("call_renv_restore skips the index repair when a repository was dropped", {
  root <- withr::local_tempdir()
  repaired <- FALSE
  dead <- character()

  local_mocked_bindings(
    configure_boosterpak_repositories = function(verbose = TRUE) invisible(character()),
    configure_boosterpak_install_policy = function(verbose = TRUE) invisible(character()),
    scope_windows_native_tar = function(envir = parent.frame()) invisible(NULL),
    abort_if_offline_with_missing = function(...) invisible(NULL),
    scope_reachable_repos = function(...) dead,
    repair_unreachable_index_urls = function(records, ...) {
      repaired <<- TRUE
      records
    },
    .package = "boosterpak"
  )
  local_mocked_bindings(
    lockfile_read = function(...) list(Packages = list(), R = list(Repositories = list())),
    restore = function(...) NULL,
    .package = "renv"
  )

  call_renv_restore(root)
  expect_true(repaired)

  repaired <- FALSE
  dead <- "https://packagemanager.posit.co/cran/latest"
  call_renv_restore(root)
  expect_false(repaired)
})

test_that("call_renv_restore drops packages that ship with R and portable-izes URLs", {
  root <- withr::local_tempdir()
  restore_args <- NULL
  required <- NULL

  local_mocked_bindings(
    configure_boosterpak_repositories = function(verbose = TRUE) invisible(character()),
    configure_boosterpak_install_policy = function(verbose = TRUE) invisible(character()),
    scope_windows_native_tar = function(envir = parent.frame()) invisible(NULL),
    abort_if_offline_with_missing = function(...) invisible(NULL),
    scope_reachable_repos = function(...) character(),
    scope_archived_binary_repos = function(...) invisible(NULL),
    repair_unreachable_index_urls = function(records, ...) records,
    check_required_binaries = function(records, packages) required <<- packages,
    system_priority_versions = function() c(Matrix = "1.7-5", lattice = "0.22-9"),
    .package = "boosterpak"
  )
  local_mocked_bindings(
    lockfile_read = function(...) {
      list(
        R = list(Repositories = list(CRAN = "https://packagemanager.posit.co/cran/2026-10-16")),
        Packages = list(
          Matrix = list(Package = "Matrix", Version = "1.7-5", Source = "Repository", Repository = "CRAN"),
          lattice = list(Package = "lattice", Version = "0.23-1", Source = "Repository", Repository = "CRAN"),
          magick = list(
            Package = "magick",
            Version = "2.9.1",
            Source = "Repository",
            Repository = "https://packagemanager.posit.co/cran/__linux__/manylinux_2_28/2026-10-16"
          )
        )
      )
    },
    restore = function(...) restore_args <<- list(...),
    .package = "renv"
  )

  call_renv_restore(root, require_binaries = c("Matrix", "magick"))

  packages <- restore_args$lockfile$Packages
  expect_setequal(names(packages), c("lattice", "magick"))
  expect_identical(packages$magick$Repository, "CRAN")
  expect_identical(required, "magick")
})

test_that("scope_install_workers caps Ncpus only when unset", {
  withr::local_options(Ncpus = NULL)
  local({
    scope_install_workers()
    expect_identical(getOption("Ncpus"), 2L)
  })
  expect_null(getOption("Ncpus"))

  withr::local_options(Ncpus = 8L)
  local({
    scope_install_workers()
    expect_identical(getOption("Ncpus"), 8L)
  })
})

test_that("scope_windows_native_tar is a no-op off Windows", {
  skip_on_os("windows")
  withr::local_envvar(TAR = NA)

  expect_null(scope_windows_native_tar())
  expect_equal(Sys.getenv("TAR"), "")
})

test_that("scope_windows_native_tar sets TAR for the calling frame only", {
  skip_if_not(.Platform$OS.type == "windows")
  tar <- file.path(Sys.getenv("SystemRoot", "C:/Windows"), "System32", "tar.exe")
  skip_if_not(file.exists(tar))
  withr::local_envvar(TAR = NA)

  during <- NULL
  scoped <- function() {
    scope_windows_native_tar()
    during <<- Sys.getenv("TAR")
  }
  scoped()
  expect_equal(during, tar)
  expect_equal(Sys.getenv("TAR"), "")

  # The frame's exit handler also fires when the frame errors.
  failing <- function() {
    scope_windows_native_tar()
    stop("boom")
  }
  expect_error(failing(), "boom")
  expect_equal(Sys.getenv("TAR"), "")
})

test_that("scope_windows_native_tar overrides renv's TAR=internal and restores it", {
  skip_if_not(.Platform$OS.type == "windows")
  tar <- file.path(Sys.getenv("SystemRoot", "C:/Windows"), "System32", "tar.exe")
  skip_if_not(file.exists(tar))
  withr::local_envvar(TAR = "internal")

  during <- NULL
  scoped <- function() {
    scope_windows_native_tar()
    during <<- Sys.getenv("TAR")
  }
  scoped()

  expect_equal(during, tar)
  expect_equal(Sys.getenv("TAR"), "internal")
})

test_that("scope_windows_native_tar leaves a user-set TAR alone", {
  skip_if_not(.Platform$OS.type == "windows")
  withr::local_envvar(TAR = "C:/custom/tar.exe")

  scoped <- function() {
    result <- scope_windows_native_tar()
    list(result = result, during = Sys.getenv("TAR"))
  }
  out <- scoped()

  expect_null(out$result)
  expect_equal(out$during, "C:/custom/tar.exe")
  expect_equal(Sys.getenv("TAR"), "C:/custom/tar.exe")
})

test_that("repair_unreachable_index_urls repairs URLs without dropping locked versions", {
  base <- "https://repo/bin/windows/contrib/4.6"
  row <- function(package, version, path = NULL) {
    target <- paste0("bin/windows/contrib/4.6/", if (!is.null(path)) paste0(path, "/"), package, "_", version, ".zip")
    data.frame(
      package = package,
      version = version,
      platform = "x86_64-w64-mingw32",
      repodir = "bin/windows/contrib/4.6",
      target = target,
      sources = I(list(paste0("https://repo/", target))),
      stringsAsFactors = FALSE
    )
  }
  rows <- rbind(
    row("foreign", "0.8-92", "4.6.2/Recommended"),
    row("foreign", "0.8-92"),
    row("MASS", "7.3-66", "4.6.2/Recommended"),
    row("cli", "3.6.0")
  )
  rec <- function(v) list(Version = v, Source = "Repository")
  records <- list(
    foreign = rec("0.8-92"),
    MASS = rec("7.3-66"),
    cli = rec("3.6.0"),
    mine = list(Version = "1", Source = "GitHub")
  )
  bad_dir_ok <- function(url) !grepl("Recommended", url)

  repos <- c(PPM = "https://repo")
  expect_warning(
    expect_message(out <- repair_unreachable_index_urls(records, function(p) rows, bad_dir_ok, repos), "foreign"),
    "MASS"
  )
  expect_equal(out$foreign$RemoteUrl, paste0(base, "/foreign_0.8-92.zip"))
  expect_equal(out$foreign$Source, "URL")
  expect_equal(out$MASS, records$MASS)
  expect_equal(out$cli, records$cli)
  expect_equal(out$mine, records$mine)

  expect_equal(repair_unreachable_index_urls(records, function(p) rows, function(url) TRUE, repos), records)
  expect_equal(repair_unreachable_index_urls(records, function(p) stop("offline"), bad_dir_ok, repos), records)
  expect_equal(repair_unreachable_index_urls(list(), function(p) rows, bad_dir_ok, repos), list())
  # offline: first-repository probe fails, so nothing is asked of pak or dropped
  expect_equal(
    repair_unreachable_index_urls(records, function(p) stop("must not run"), function(url) FALSE, repos),
    records
  )
  expect_equal(repair_unreachable_index_urls(records, function(p) rows, bad_dir_ok, character()), records)
  # one repository down: pak's index update could hang, so leave records alone
  expect_equal(
    repair_unreachable_index_urls(
      records,
      function(p) stop("must not run"),
      function(url) grepl("repo/", url),
      c(PPM = "https://repo", U = "https://down")
    ),
    records
  )

  # empty sources element and trailing-slash repo: no error, still repaired
  odd <- rows
  odd$sources[[4]] <- character()
  probed <- character()
  expect_no_error(suppressWarnings(suppressMessages(
    out <- repair_unreachable_index_urls(
      records,
      function(p) odd,
      function(url) {
        probed <<- c(probed, url)
        bad_dir_ok(url)
      },
      c(PPM = "https://repo/")
    )
  )))
  expect_equal(probed[[1]], "https://repo/src/contrib/PACKAGES")
  expect_equal(out$foreign$Source, "URL")

  # a nested file that opens is left alone even with no PACKAGES beside it
  expect_equal(
    repair_unreachable_index_urls(
      records,
      function(p) rows,
      function(url) !grepl("PACKAGES$", url) || grepl("src/contrib", url),
      repos
    ),
    records
  )
})

test_that("repos_reachable checks any or all repositories", {
  up <- function(url) grepl("cran", url)
  mixed <- c(PPM = "https://ppm/", CRAN = "https://cran", X = "@CRAN@")
  expect_true(repos_reachable(mixed, up))
  expect_false(repos_reachable(mixed, up, all = TRUE))
  expect_true(repos_reachable(c(CRAN = "https://cran"), up, all = TRUE))
  expect_false(repos_reachable(c(PPM = "https://ppm"), up))
  expect_false(repos_reachable(character(), up))
  expect_false(repos_reachable(character(), up, all = TRUE))
})

test_that("abort_if_offline_with_missing fails fast only with no repo and a missing package", {
  root <- withr::local_tempdir()
  lib <- renv::paths$library(project = root)
  dir.create(file.path(lib, "have"), recursive = TRUE)
  writeLines(c("Package: have", "Version: 1.0"), file.path(lib, "have", "DESCRIPTION"))
  have <- list(have = list(Version = "1.0"))
  need <- list(have = list(Version = "1.0"), gone = list(Version = "2.0"))
  repos <- c(PPM = "https://ppm", CRAN = "https://cran")

  expect_error(abort_if_offline_with_missing(need, root, repos, function(url) FALSE), "gone|not installed")
  # everything installed offline, or any one repo up: carry on
  expect_no_error(abort_if_offline_with_missing(have, root, repos, function(url) FALSE))
  expect_no_error(abort_if_offline_with_missing(need, root, repos, function(url) grepl("cran", url)))
  # wrong installed version counts as missing
  expect_error(abort_if_offline_with_missing(list(have = list(Version = "9")), root, repos, function(url) FALSE))
})

test_that("scope_reachable_repos drops dead repositories for the calling frame only", {
  up <- function(url) grepl("cran", url)
  withr::local_options(
    repos = c(PPM = "https://ppm/", CRAN = "https://cran"),
    renv.config.repos.override = c(PPM = "https://ppm", CRAN = "https://cran")
  )
  during <- NULL
  scoped <- function() {
    expect_warning(scope_reachable_repos(url_ok = up), "ppm")
    during <<- list(getOption("repos"), getOption("renv.config.repos.override"))
  }
  scoped()
  expect_equal(unname(during[[1]]), "https://cran")
  expect_equal(unname(during[[2]]), "https://cran")
  expect_equal(unname(getOption("repos")), c("https://ppm/", "https://cran"))

  # all up, or none up: options untouched
  expect_silent(scope_reachable_repos(url_ok = function(url) TRUE))
  expect_silent(scope_reachable_repos(url_ok = function(url) FALSE))
  expect_equal(unname(getOption("repos")), c("https://ppm/", "https://cran"))
})

test_that("drop_repos_on_hosts_of drops dead hosts from lockfile repositories", {
  listed <- list(PPM = "https://ppm.co/cran/2026-01-01", CRAN = "https://cran.org")
  expect_equal(drop_repos_on_hosts_of(listed, "https://ppm.co/cran/latest"), list(CRAN = "https://cran.org"))
  expect_equal(drop_repos_on_hosts_of(listed, character()), listed)
  expect_equal(drop_repos_on_hosts_of(listed, c("https://ppm.co/x", "https://cran.org")), listed)
  expect_equal(drop_repos_on_hosts_of(list(), "https://ppm.co"), list())
})
