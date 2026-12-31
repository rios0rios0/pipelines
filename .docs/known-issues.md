# Known issues

This page lists the defects that consuming repositories have observed in the shared workflows, and
that are not fixed yet. Each entry says:
- what happens, with the evidence;
- where it lives, as `path` and job;
- the fix it needs;
- its status.

It exists so that a defect someone has already diagnosed is written down where the next reader of
the workflow looks, instead of in one consumer's notes. When an entry is fixed, set its **Status**
to `Fixed in #<PR>` and keep the entry: the history is why the workflow is the way it is.

Security defects are never described here, because this repository is public. Report them
privately and fix them.

| ID | Workflow and job | Issue | Status |
|---|---|---|---|
| [KI-01](#ki-01--the-dart-test-job-has-no-timeout) | `.github/workflows/dart.yaml`, `tests > test:all` | The Dart test job has no timeout | Fixed: `test_timeout_minutes`, 60 by default |
| [KI-02](#ki-02--gitlab-ci-cannot-start-codeql-in-the-default-image) | `gitlab/global/stages/20-security/codeql.yaml`, `sast:codeql` | GitLab CI cannot start CodeQL in the default image | Fixed in #775 |
| [KI-03](#ki-03--the-go-autobuild-runs-the-default-goal-of-a-consumer-makefile) | `global/scripts/tools/codeql/run.sh` and the `20-security/codeql` action, Go | The Go autobuild runs the default goal of a consumer Makefile | Fixed in #829 (the default goal is unchanged) |
| [KI-04](#ki-04--gitlab-cis-debian-11-images-can-no-longer-install-packages) | `gitlab/javascript/abstracts/npm.yaml`, `gitlab/javascript/abstracts/yarn.yaml`, `gitlab/java/abstracts/maven.yaml` | GitLab CI's Debian 11 images can no longer install packages | Fixed in #775 |
| [KI-05](#ki-05--gitlab-cis-javascript-images-run-a-nodejs-past-its-end-of-life) | `gitlab/javascript/abstracts/npm.yaml`, `gitlab/javascript/abstracts/yarn.yaml` | GitLab CI's JavaScript images run a Node.js past its end of life | Fixed in #775 |
| [KI-06](#ki-06--terra-install-stops-when-github-rate-limits-its-lookup) | `.github/workflows/terra.yaml`, `code-check > style:terra-format` and `tests > test:all`; `gitlab/terra/abstracts/terra.yaml`; `azure-devops/terra/abstracts/terra.yaml` | `terra install` stops when GitHub rate-limits its lookup | Fixed in #801; GitLab CI and Azure DevOps fall back to the pinned Terragrunt |
| [KI-07](#ki-07--the-go-sbom-generator-finds-no-main-package-outside-a-maingo) | `global/scripts/languages/golang/cyclonedx/run.sh`, `report:dependency-track` | The Go SBOM generator finds no `main` package outside a `main.go` | Fixed in #829 |
| [KI-08](#ki-08--the-go-sbom-generator-needs-a-module-at-the-repository-root) | `global/scripts/languages/golang/cyclonedx/run.sh`, `report:dependency-track` | The Go SBOM generator needs a module at the repository root | Fixed in #831 |
| [KI-09](#ki-09--pdm-2297-drops-the-dependencies-of-extras-from-a-lock-2298-wrote) | `global/scripts/shared/pinned-versions.sh` (`PDM_SPEC`); `azure-devops/python/abstracts/pdm-python3.14.yaml`, the Azure DevOps Python jobs; the PDM steps under `github/python/stages/`; the `python.3.14-pdm-trixie` and `python.3.15-pdm-trixie` images | PDM 2.29.7 drops the dependencies of extras from a lock 2.29.8 wrote | Fixed in #847 |
| [KI-10](#ki-10--a-claude-run-that-reached-a-usage-limit-fails-its-pull-request) | `.github/workflows/reusable-claude-review.yaml`, `claude-review`; `.github/workflows/reusable-claude-mention.yaml`, `claude` | A Claude run that reached a usage limit fails its pull request | Fixed: a usage or rate limit, a lack of credit or an empty token passes with a warning |
| [KI-11](#ki-11--terra-install-stops-when-hashicorps-version-service-is-down) | `.github/workflows/terra.yaml`, `code-check > style:terra-format` and `tests > test:all`; `gitlab/terra/abstracts/terra.yaml`; `azure-devops/terra/abstracts/terra.yaml` | `terra install` stops when HashiCorp's version service is down | Fixed: terra 1.20.1, now pinned, asks GitHub instead |

## KI-01 — The Dart test job has no timeout

- **Where:** `.github/workflows/dart.yaml`, job `tests-test_all` (`name: 'tests > test:all'`, around
  line 220). Its sibling `tests-test_build` sets none either.
- **What happens:**
  - A Flutter suite that stops progressing holds its runner until GitHub's six-hour cap.
  - `flutter test --machine` streams nothing to the job log until the step ends, so a slow run and
    a stuck one look the same from outside.
  - On 2026-10-06, a consumer's push run sat 1h39m in `flutter test --machine` on a self-hosted
    runner until it was cancelled by hand. The same suite takes about ten minutes on a developer
    machine, and earlier healthy runs took 10 to 30.
  - The consumer's deploy workflow keeps one pending run per concurrency group. Every newer push
    was cancelled in favour of the next, and the last one waited behind the stuck run, so four
    merges were not deployed until the stuck run was cancelled.
- **Why it matters:** other jobs here bound themselves. The Java dependency-check job sets
  `timeout-minutes: 45` (`gradle.yaml` and `maven.yaml`, around line 121, with the reasoning in the
  comment above it), and CodeQL sets 30 (`security > sast:codeql` in `default.yaml`). The Dart test job is the
  long-running job that does not.
- **The fix:**
  - Set `timeout-minutes` on `tests-test_all`, and on `tests-test_build` if its slowest healthy run
    warrants it. Size it from the slowest healthy run on the self-hosted fleet, with headroom:
    about 60 minutes for `test:all`, given the 10 to 30 minutes observed under load.
  - Consider an input such as `test_timeout_minutes`, so a consumer with a larger suite can widen
    it without forking the workflow.
  - A timed-out job must fail red with the timeout as its cause, never pass.
- **How to prove it:** a structural test in `.github/tests/` that asserts every long-running job of
  the language workflows sets `timeout-minutes`, the way `test-workflow-composition.sh` asserts the
  workflows' shape.
- **Status:** Fixed. `tests > test:all` sets `timeout-minutes` from the new `test_timeout_minutes` input, 60 by default and forwarded by every workflow composed on `dart.yaml`; `.github/tests/test-dart-pipeline.sh` asserts both. `tests > test:build` stays unbounded until a slow healthy run of it is measured.

## KI-02 — GitLab CI cannot start CodeQL in the default image

- **Where:** `gitlab/global/stages/20-security/codeql.yaml`, job `sast:codeql`. It extended
  `.scripts-repo-alpine-docker` and set no `image:`, so it ran in the pipeline's default image,
  `docker:24.0.3` (`gitlab/global/abstracts/default-image.yaml`). Every GitLab CI entry template
  includes that default.
- **What happened:**
  - `docker:24.0.3` is Alpine Linux, which uses musl. The CodeQL bundle's Java runtime is linked
    against glibc, so the launcher cannot start it. Reproduced on 2026-10-29 by running the job's
    steps in that image with the pinned `codeql-bundle-v2.27.3`:
    `codeql: line 149: .../codeql/tools/linux64/java/bin/java: not found`, then
    `ERROR: 'codeql database create' failed`.
  - On a runner the job did not get that far. The image has no `curl`, and BusyBox's `wget` rejects
    the `--https-only` that `verify-download.sh` passes, so a cold job stopped at
    `wget: unrecognized option: https-only`, then `ERROR: failed to download` the bundle.
    Reproduced on 2026-10-29 with the job's own commands, for the Python and C# templates.
  - The job has no `allow_failure`, so it failed the pipeline for every language that includes it:
    Go, Java, Python, JavaScript and C#. Nothing was analysed.
- **Fixed for Go in #769:** `gitlab/golang/stages/20-security/go.yaml` overrides the job onto `.go`,
  the `golang:<pinned>-bookworm` image the other Go jobs use, and installs `jq` for the gate.
  Reproduced in that image: a cold install of the pinned bundle, then a `go 1.27.3` module whose
  command injection the gate reports and fails on.
- **Fixed for the rest:**
  - The shared job's default moved to the abstract it extends, `.codeql-runtime`: the pinned
    `python:3.13-slim` image `sast:semgrep` and `sast:gitleaks` run in, plus `git`, `jq` and `curl`.
    The default sits on the abstract, not on the job, because an `image:` on the job would outrank
    the image an override takes through `extends`. Python runs there unchanged: its extractor needs
    a Python 3 and builds nothing. So does a language no template analyses yet whose extractor needs
    only glibc: a Ruby analysis run there, with no override, found its planted command injection.
  - JavaScript runs in the same image and installs `nodejs`: the extractor parses TypeScript with
    Node.js, and without it stops at `Could not start Node.js. It is required for TypeScript
    extraction.` The JavaScript jobs' own images could not be used: `.yarn` and `.npm` were Debian 11,
    whose security updates left the Debian mirrors when its LTS ended (the index still lists them,
    the packages answer 404, `archive.debian.org` serves them), so `apt-get install jq` failed there
    (KI-04 has since moved them off Debian 11, and KI-05 to Node 24; `.yarn` still runs as an
    unprivileged user).
  - Gradle moves to `gradle:8.7.0-jdk21`, the glibc build of `.gradle`'s Gradle and JDK, keeping
    `.gradle`'s runner tags. `.gradle`'s own image is Alpine; with the image's musl JDK as
    `CODEQL_JAVA_HOME` the CLI starts, but the build cannot, because CodeQL's build tracer
    `preload_tracer` is glibc too (`error=2, No such file or directory`).
  - Maven moves to `maven:3.8.8-eclipse-temurin-11`, `.maven`'s Maven 3.8 and JDK 11 on Ubuntu
    22.04: `.maven` was Debian 11 as well (KI-04 has since moved `.maven` itself to that image, and
    the job takes it from there). The Maven entry template had never loaded: since
    2023-10-02 it included `java/stages/2-security/` and `3-tests/` paths, and its security stage
    `global/stages/2-security.yaml`, none of which exist, so GitLab refused the whole pipeline.
  - C# runs in `.sdk` without building (`CODEQL_BUILD_MODE: 'none'`). The GitLab .NET templates build
    .NET Framework projects on Windows runners, and on Linux the C# autobuilder stops at
    `MSB3644: The reference assemblies for .NETFramework,Version=v4.8 were not found`, then
    `Could not auto-detect a suitable build method`. Without a build, the planted finding is found in
    an old-style .NET Framework project and in an SDK-style one alike.
  - Two defects in what every language shares, found on the way. `run.sh` now recreates the report
    directory before `database analyze`: the Java autobuilder runs Gradle's `clean`, which deletes
    `build/`, so a Gradle analysis on a CI runner ended in `Could not write SARIF file`. And the
    job's report path gained the per-tool directory `run.sh` has written into since 2026-02-17.
- **How it was proven:** each language's job run in Docker in its pinned image, with the job's own
  `before_script` and `script` as `.github/tests/test-codeql-runtime.sh` resolves them, its own
  `.scripts-repo` clone and a cold install of the pinned bundle (served from a local copy instead of
  the network, and checked by `run.sh` against the committed digest): a project with a planted
  finding fails the gate (exit 1) and a clean one passes it (exit 0), for Go, Python, JavaScript
  (TypeScript), Java with Gradle and with Maven, and C#, SDK-style and .NET Framework.
  `make test ONLY=codeql-runtime` holds the templates to it.
- **Status:** Fixed in #775.

## KI-03 — The Go autobuild runs the default goal of a consumer Makefile

- **Where:** every Go CodeQL job: `run.sh` (GitLab CI, Azure DevOps and `make codeql`) and the
  `github/global/stages/20-security/codeql` action's Autobuild step.
- **What happens:**
  - CodeQL's Go autobuilder runs `make` with no target wherever a `Makefile` exists, before it builds
    the module itself (`go/extractor/autobuilder/autobuilder.go`). It has no switch to turn this off.
  - A consumer Makefile that follows this repository's include pattern includes `common.mk` before
    its own targets. When those includes resolve, the default goal is `common.mk`'s first target,
    `setup`, which clones or fast-forwards `PIPELINES_HOME`, by default
    `~/Development/github.com/rios0rios0/pipelines`. They resolve wherever `SCRIPTS_DIR` points at a
    checkout: `run.sh` exports it, and a developer's machine has the default path.
  - Observed on 2026-10-29: a `make codeql` reproduction logged
    `Updating pipelines repository at ...` from inside `codeql database create`. On a GitLab CI or
    Azure DevOps runner that is a full `git clone` of this repository into the runner's home on
    every Go analysis, or a pull of the clone an earlier job left on a persistent runner. On a
    developer's machine it is a `git pull --ff-only` of their own checkout, which may be the one
    the scan is running its scripts from.
  - On GitHub Actions the composite exports no `SCRIPTS_DIR`, the includes are skipped, and the
    consumer's first own target runs. For most consumers that is a `go build`, as intended.
  - The analysis itself is unaffected: a failed `make` is logged and skipped.
- **The fix it needs:** end `common.mk` and each language fragment with `.DEFAULT_GOAL :=`. GNU make
  then takes the next target it reads, the consumer's first own target, as the default goal. That
  changes what a bare `make` does in every consumer, so it needs its own change and changelog entry.
- **Status:** Fixed in #829, with the default goal unchanged. On 2026-10-29 the owner decided not to
  change the default goal of the shared makefiles: a bare `make` keeps meaning what it means in
  every consumer today. Do not propose `.DEFAULT_GOAL :=` again without a new reason. The cost above
  is removed instead where it arises. `codeql/run.sh` runs `codeql database create` with
  `PIPELINES_SETUP_SKIP` set, so the autobuilder's `make` still runs `setup`, and `setup` then leaves
  `PIPELINES_HOME` alone: a scan clones nothing and pulls nothing. A bare `make` outside a scan still
  clones or fast-forwards it. `make test ONLY=codeql-autobuild-setup` holds both halves.

## KI-04 — GitLab CI's Debian 11 images can no longer install packages

- **Where:** three GitLab CI abstracts ran Debian 11 ("bullseye") images: `.npm`
  (`node:16.14.0-bullseye`, `gitlab/javascript/abstracts/npm.yaml`), `.yarn`
  (`node:18.17.1-bullseye`, `gitlab/javascript/abstracts/yarn.yaml`) and `.maven`
  (`maven:3.8-jdk-11-slim`, `gitlab/java/abstracts/maven.yaml`). Two jobs on them install packages:
  `report:dependency-track` (`gitlab/javascript/stages/35-management/npm-yarn.yaml`,
  `apt install ... curl jq git`) and the Maven `sca:dependency-check`
  (`gitlab/java/stages/20-security/maven.yaml`, through `.scripts-repo-debian`).
- **What happened:**
  - Debian 11's LTS ended, and its security updates left the Debian mirrors: on 2026-10-29
    `deb.debian.org` and `security.debian.org` still served a `bullseye-security` index (dated
    2026-09-12) listing `jq 1.6-2.1+deb11u3`, while the package itself answered 404 there and 200 on
    `archive.debian.org`.
  - So any `apt-get install` that reaches an updated package fails, in both images:
    `E: Failed to fetch http://security.debian.org/debian-security/pool/updates/main/j/jq/jq_1.6-2.1%2bdeb11u3_amd64.deb  404  Not Found`,
    then `E: Unable to fetch some archives`. Reproduced on 2026-10-29 with `apt-get install jq` in
    `.npm`'s image and `apt-get install git jq` in `.maven`'s.
  - `report:dependency-track` therefore could not upload an SBOM, and `sca:dependency-check` failed
    before scanning (it is `allow_failure: true`, so the pipeline stayed green). Run with the jobs'
    own commands, both stopped at the install, exit 100, the first on `curl`'s security update.
  - The CodeQL jobs could not use these images for the same reason: KI-02.
- **Fixed:** each abstract moved to a supported base, pinned by digest, keeping its toolchain:

  | Abstract | Before | After |
  |---|---|---|
  | `.npm` | `node:16.14.0-bullseye`: Node 16.14.0, npm 8.3.1, Yarn 1.22.17 | `node:16.20.2-bookworm`: Node 16.20.2, npm 8.19.4, Yarn 1.22.19 |
  | `.yarn` | `node:18.17.1-bullseye`, by tag only: Node 18.17.1, npm 9.6.7, Yarn 1.22.19 | `node:18.17.1-bookworm`, by digest: the same three |
  | `.maven` | `maven:3.8-jdk-11-slim`: Maven 3.8.6, OpenJDK 11.0.16, no `git` | `maven:3.8.8-eclipse-temurin-11` (Ubuntu 22.04): Maven 3.8.8, Temurin 11.0.21, `git` |

  Node 16.14.0 was never built on Debian 12, so `.npm` takes 16.20.2, the last Node 16. The Maven
  `sast:codeql` now runs in `.maven`'s image, which is the image it was already pinned to. `.yarn`
  had been the one image of these pipelines pinned by tag alone, and `.sonarqube`'s
  `sonar-scanner-cli:latest` was another, both in the `image:` mapping form that
  `test-supply-chain.sh` did not read: both are pinned now (the scanner to the build every other
  platform runs), and the suite reads that form.
- **How it was proven:** each job run in Docker in its new image, with its own commands as
  `.github/tests/test-codeql-runtime.sh` resolves them:
  - `report:dependency-track` installed `curl`, `jq` and `git` from Debian 12, generated the
    CycloneDX BOM of an npm project and uploaded it, exit 0. The server was a stub answering 200.
  - `sca:dependency-check` installed `git` and `jq`, built its database from the NVD datafeed,
    scanned a Maven project and reported `CVE-2015-6420` in `commons-collections` 3.2.1, exit 0.
  - The abstracts' other jobs pass on them: the Maven `test:all` (tests, the JaCoCo summary,
    `mvn verify`), the Yarn `style:eslint`, `style:format`, `test:all`, `test:build` and
    `sca:yarn-audit` over a Yarn 4 project, and the Maven `sast:codeql`.
  - Section 7 of `make test ONLY=codeql-runtime` fails on any GitLab CI image marked Debian 11, and keeps
    the two jobs on an image where `apt-get` works.
- **Status:** Fixed in #775.

## KI-05 — GitLab CI's JavaScript images run a Node.js past its end of life

- **Where:** `.npm` (`gitlab/javascript/abstracts/npm.yaml`) runs Node 16 and `.yarn`
  (`gitlab/javascript/abstracts/yarn.yaml`) Node 18. Every job of the GitLab CI JavaScript pipeline
  runs on one of them: `.yarn` for the code check, the tests and the audit, `.npm` for
  `report:dependency-track`. Azure DevOps runs these jobs on Node 20.20.2, and GitHub Actions on the
  `node_version` input, `20` by default.
- **What happens:**
  - Node 16 reached its end of life on 2023-09-11, and Node 18 on 2025-04-30: neither gets security
    fixes. KI-04 moved both images to Debian 12 and kept their Node, deliberately.
  - `quality:knip` cannot run on Node 18: knip 6.42.1 requires `^20.19.0 || >=22.12.0`, so `npx`
    stops at `EBADENGINE` and the job fails, on the old image and the new one alike. It is
    `allow_failure: true`, so nothing shows it.
- **Fixed:** every Node.js these templates choose moved to Node 24 ("Krypton"), supported until
  2028-04-30:

  | Platform | Where | Before | After |
  |---|---|---|---|
  | GitLab CI | `.npm`: `report:dependency-track` | `node:16.20.2-bookworm`: Node 16.20.2, npm 8.19.4, Yarn 1.22.19, corepack 0.17.0 | `node:24.22.1-trixie` (Debian 13), by digest: Node 24.22.1, npm 11.19.1, Yarn 1.22.22, corepack 0.36.0 |
  | GitLab CI | `.yarn`: code check, tests, audit, `report:sonarqube` | `node:18.17.1-bookworm`: Node 18.17.1, npm 9.6.7, Yarn 1.22.19, corepack 0.18.0 | the same image, as the `node` user |
  | Azure DevOps | `corepack-node-no-cache.yaml` and the CodeQL `PRE_STEPS` | `UseNode@1` 20.20.2: npm 10.8.2, corepack 0.34.6 | `UseNode@1` 24.22.1: npm 11.19.1, corepack 0.36.0 |
  | GitHub Actions | the CodeQL composite's `setup-node` | `node-version: '20'` | `node-version: '24'` |
  | GitHub Actions | the `node_version` default of `npm.yaml`, `yarn.yaml`, `yarn-cloudflare.yaml` and the `format` and `knip` composites | `'20'` | `'24'` |

  Yarn is whatever each project pins: the images' Yarn 1 hands a project's `yarnPath` release its
  commands, and on Azure DevOps `corepack prepare yarn@stable --activate` installs the newest
  stable release (4.18.1 on 2026-10-30) before and after alike.
  Not Node 26, although it became LTS on 2026-10-28: Node 25 dropped corepack from its
  distribution, and neither the `node:26.13.0-trixie` image nor the 26.13.0 tarball `UseNode@1`
  installs ships it -- the image ships no `yarn` either -- so every `.yarn` job and Azure DevOps'
  `corepack enable` would fail on it.
  The GitHub Actions `node_version` input defaults moved too, from `20` to `24`: `npm.yaml`,
  `yarn.yaml` and `yarn-cloudflare.yaml`, and the `format` and `knip` composites, so a consumer who
  leaves the input unset now builds on Node 24 and one who needs another major names it. Left as
  they were: the deployment templates' Node 22, supported until 2027-04-30.
  The release is 24.22.1 rather than the newer 24.22.2: 24.22.1 (2026-10-21) is the security
  release that fixed the eight advisories 24.22.0 carries, and 24.22.2 fixes nothing more and was
  published on 2026-10-28, inside the dependency update's 7-day cooldown.
  And the pins no longer stay where this left them. A tag naming one release stops being rebuilt
  once the next ships, so its digest never moves again and the digest check has nothing to report:
  that is how `.npm` stayed on Node 16.14.0. The GitLab CI images and the Azure DevOps `UseNode@1`
  inputs now follow `NODE_PINNED_VERSION` in `global/scripts/shared/pinned-versions.sh`, held to
  the 24 line, which the scheduled dependency update moves: to a new release once it is a week
  old, and at once to one fixing a known vulnerability (advisories from OSV's Bitnami feed).
- **What a consumer may notice:** a project's own scripts now run on Node 24. One that runs the
  test runner over a directory, `node --test test/`, stops working: Node 21 and later read the
  arguments as files and glob patterns, and load `test/` as a module (`Cannot find module
  '/builds/project/test'`). `node --test test/*.test.mjs`, which the shell expands, works on every
  Node.
- **How it was proven:** each job run in Docker in the new image, with its own commands as
  `.github/tests/test-codeql-runtime.sh` resolves them, for `yarn-docker.yaml` and
  `yarn-docker-k8s-deployment.yaml` alike:
  - `style:eslint`, `style:format`, `sca:yarn-audit`, `test:build`, `report:sonarqube` (its
    `yarn sonar` a stub, since the scanner needs a server) and `report:dependency-track` (the SBOM of an
    npm project uploaded to a stub server) exit 0 over a Yarn 4 project.
  - `quality:knip` now runs: on Node 18 it stopped at `EBADENGINE` before reading anything; on
    Node 24 it reports a project's unused file and dependency (exit 1) and passes a clean one
    (exit 0). `test:all` passes once the project's test script names its files.
  - Azure DevOps: the official 24.22.2 tarball, checked against `SHASUMS256.txt`, on Ubuntu 24.04
    as an unprivileged user, ran the abstract's `corepack enable` and `corepack prepare` (Yarn
    4.18.1), then the `quality:knip` install and knip, `yarn npm audit`, lint, tests and build.
  - Section 8 of `make test ONLY=codeql-runtime` fails on any Node.js a template names that is past its
    end of life, on an odd line, or on a line with no recorded date.
  - These runs used 24.22.2, the newest release when they were made. The pins name 24.22.1, whose
    image ships the same npm 11.19.1, Yarn 1.22.22 and corepack 0.36.0 on the same Debian 13.7, so
    only Node's own fixes differ.
- **Status:** Fixed in #775.

## KI-06 — `terra install` stops when GitHub rate-limits its lookup

- **Where:** the `Install terra CLI` steps of `.github/workflows/terra.yaml`, in jobs
  `code_check-style_terra_format` (`code-check > style:terra-format`), `tests-test_all`
  (`tests > test:all`) and, since KI-12, `tests-test_validate` (`tests > test:validate`), and the
  `terra install` of `gitlab/terra/abstracts/terra.yaml` and
  `azure-devops/terra/abstracts/terra.yaml`, which run it through
  `global/scripts/languages/terraform/terra/install-dependencies.sh`.
- **What happens:**
  - `terra install` resolves Terragrunt's newest version from
    `https://api.github.com/repos/gruntwork-io/terragrunt/releases/latest`. GitHub allows an
    unauthenticated address 60 requests an hour, and runners that share an address use them up
    between them. The answer to a rate-limited request carries no `tag_name`.
  - terra 1.18.16, the pinned release, does not read the HTTP status. It stops with
    `No version match found, check the regex pattern: "tag_name":"v([^"]+)"`, and the job fails
    before any check runs.
  - On 2026-11-07, a consumer's pull request run on a GitHub-hosted runner installed terra 1.18.16
    and Terraform, then failed `code-check > style:terra-format` at exactly that line.
- **The fix:**
  - rios0rios0/terra#358, merged on 2026-11-07, reports the status, retries a rate limit or a
    server error, keeps an installed Terragrunt when the lookup still fails, and sends
    `GITHUB_TOKEN` to the GitHub API, and to no other host, when it is set. 1.18.17, cut on
    2026-11-04, does not carry it; 1.18.18, published on 2026-11-09, is the first release that does.
  - On GitHub Actions, both steps pass the job's token as `GITHUB_TOKEN`, on the step alone
    (`make test ONLY=terra-install`, Test 6). A terra without #358 ignores it.
  - `TERRA_PINNED_VERSION` in `global/scripts/shared/pinned-versions.sh` moved, with its digests,
    to 1.18.18 in #801, a day after its release instead of a week, under a one-time `cooldown=1`
    that was removed once 1.18.18 was past the default cooldown on 2026-11-16.
  - GitLab CI and Azure DevOps have no job token for GitHub. On GitLab CI, a consumer's own
    `GITHUB_TOKEN` CI/CD variable reaches terra with no template change. On Azure DevOps, a secret
    variable reaches a script only through `env:`, which the abstract does not map. Without a
    token, 1.18.18 still retries the lookup and keeps an installed Terragrunt, so only a runner
    with no Terragrunt yet can stop, and only when the limit outlasts the retries.
- **What happened next:** on 2026-12-11, a consumer's Azure DevOps runs on hosted agents failed in
  the step `Install terra CLI + dependencies`, in several jobs and pipelines over some twenty
  minutes, at `FATA Could not find the latest Terragrunt version to install: version lookup failed:
  HTTP 403 from https://api.github.com/repos/gruntwork-io/terragrunt/releases/latest`, the answer to
  an address that had spent its limit. A hosted agent starts with no Terragrunt, every job installs
  terra again, and the limit outlasted terra's retries: exactly the case above.
- **The fallback:**
  - On GitLab CI and Azure DevOps, the templates run
    `global/scripts/languages/terraform/terra/install-dependencies.sh` instead of a bare
    `terra install`. It runs `terra install`; only when that fails does it install the pinned
    Terragrunt (`TERRAGRUNT_PINNED_VERSION` in `global/scripts/shared/pinned-versions.sh`), verified
    against its committed digest, from the release download URL, which is not rate limited, into
    `$HOME/.local/bin`, where terra installs Terragrunt itself, and run `terra install` once more.
    That run finds Terragrunt installed and keeps it when the lookup still fails.
  - A run whose lookup answers is unchanged: it gets the newest Terragrunt, as before. Only a
    rate-limited run gets the pin. On a runner that keeps its `$HOME` between jobs, the pin it
    installed is then the installed Terragrunt, which terra treats as any other: it is updated
    only under `TERRA_ASSUME_YES` or at an interactive prompt. The pin is not installed before `terra install`, because terra
    skips the update of an installed, older Terragrunt in a non-interactive session unless
    `TERRA_ASSUME_YES` is set, so every run would have kept the pin.
  - The fallback never fails the step on its own: a failed download or checksum only warns, and the
    second `terra install` decides the exit status, as the first one did before.
  - Terraform is exposed only while HashiCorp's version service is down: terra resolves it from
    `checkpoint-api.hashicorp.com`, and asks GitHub only when that fails (KI-11).
- **How it is proven:** `make test ONLY=terra-install`, Tests 7 to 10: a `terra install` that
  succeeds runs once and downloads nothing; a failed one gets the pinned release's asset from the
  download URL, never the API, and passes the second time; a download that fails verification
  installs nothing, `terra install` still runs a second time and its status is the step's; and both
  templates run the script, with no bare `terra install` left. Reproduced on 2026-12-11 with terra
  1.18.21 in an empty `$HOME`, its lookup failing on a deliberately invalid `GITHUB_TOKEN`: the
  first `terra install` stopped at the same `FATA`, the script installed Terragrunt 1.2.3 with its
  checksum verified, and the second run logged `Could not check for a newer Terragrunt, keeping the
  installed one` and exited 0.
- **Status:** Fixed in #801 for GitHub Actions, whose steps pass the token that the pinned terra
  reads. GitLab CI and Azure DevOps fall back to the pinned Terragrunt.

## KI-07 — The Go SBOM generator finds no `main` package outside a `main.go`

- **Where:** `global/scripts/languages/golang/cyclonedx/run.sh`, the entry-point detection before
  `cyclonedx-gomod app`, run by `report:dependency-track` (`azure-devops/golang/stages/35-management/go.yaml`,
  `gitlab/golang/stages/35-management/go.yaml`).
- **What happens:**
  - Without a `pkg/` directory the script looks for the module's entry points with
    `find . -type f -name main.go`. A `main` package whose `func main` lives in a file of another
    name is not found, and the script stops with `Could not find a directory containing Go files`
    before `cyclonedx-gomod` runs, so no BOM is written and the job fails.
  - Between 2026-11-13 and 2026-11-18, four consumer services failed `report:dependency-track` on
    their default branch at exactly that line, and a fifth one has the same layout. Their entry
    points are `main/bootstrap.go` or `cmd/<name>/bootstrap.go`, the layout of an AWS SAM function.
- **The fix:** the script lists the module's `main` packages with
  `go list -e -f '{{if eq .Name "main"}}{{.Dir}}{{end}}' ./...` rather than the files called
  `main.go`, and keeps the rule that one entry point takes `app` and several take `mod`. `go list`
  also leaves out what the build leaves out: a nested module's `main.go`, `vendor/`, `testdata/`
  and a `//go:build ignore` generator.
- **How it is proven:** `.github/tests/test-cyclonedx-main-detection.sh`, Tests 9 to 11: an entry
  point in `main/bootstrap.go` resolves to `app -main ./main`, a nested module and an ignored
  generator are not entry points, and a root package resolves to `-main .`. Run on the five
  consumer services, the script wrote a BOM for each, and Dependency-Track's own validator accepted
  all five.
- **Status:** Fixed in #829.

## KI-08 — The Go SBOM generator needs a module at the repository root

- **Where:** `global/scripts/languages/golang/cyclonedx/run.sh`, run by `report:dependency-track`
  from the repository root.
- **What happens:**
  - The script runs `cyclonedx-gomod` in the working directory, which is the repository root. A
    repository that holds several Go modules in subdirectories, and none at its root, has two or
    more `main.go` files, so the script takes `cyclonedx-gomod mod`. That fails with
    `failed to download modules: command 'go mod why -m -vendor ...' failed: exit status 1`, because
    `go` answers `go.mod file not found in current directory or any parent directory`. No BOM is
    written and the job fails.
  - On 2026-11-26 this was reproduced by running the script on the default branch of a consumer
    repository that holds three modules in subdirectories and no `go.mod` at its root. Its pipeline
    uses `azure-devops/golang/stages/35-management/go.yaml`, but an earlier stage has failed on
    every default-branch run since 2026-10-28, so CI has not reached the job there yet.
- **The fix:** with no `go.mod` at the root, the generator writes one BOM per module, at
  `modules/<module directory>/bom.json`. The uploader sends each as the project its module path
  names, under a versionless, component-free project for the repository, which it creates first.
  The convention and its edge cases are in README.md, "One project per Go module".
- **How it is proven:** `.github/tests/test-cyclonedx-main-detection.sh`, Tests 12 to 14 (the
  layout, the skipped directories, the modes, a repository with no module, a layout change), and
  `.github/tests/test-dependency-track.sh`, Test 12 (order, names, parents, versions, `isLatest`,
  overrides, a collection parent, refusals, duplicate and unnamed modules). On the consumer
  repository it was reproduced on, the four module BOMs and the repository project's BOM validate
  with Dependency-Track 5.0.5's own validator.
- **Status:** Fixed in #831.

## KI-09 — PDM 2.29.7 drops the dependencies of extras from a lock 2.29.8 wrote

- **Where:** `PDM_SPEC` in `global/scripts/shared/pinned-versions.sh` and its copies: the
  `Install PDM + Dependencies` step of `azure-devops/python/abstracts/pdm-python3.14.yaml`, which
  the Azure DevOps Python jobs run, `report:dependency-track` included; the PDM install of
  `github/python/stages/10-code-check/pdm-lint`, `10-code-check/vulture`, `20-security/safety` and
  `30-tests/all`; the `python.3.14-pdm-trixie` image, which GitLab CI runs through
  `gitlab/python/abstracts/pdm.yaml`; and the `python.3.15-pdm-trixie` image.
- **What happens:**
  - PDM 2.29.8, published on 2026-11-30, writes `lock_version = "4.6.0"`. That format keeps an
    `extra` marker on each dependency of an extra, such as
    `"referencing>=0.28.4; extra == \"validation\" or extra == \"json-validation\""` in the
    entry of `cyclonedx-python-lib`.
  - PDM 2.29.7, the pinned release, warns `Lockfile is not compatible with PDM` on such a lock,
    rewrites it in place as `4.5.1` and reads those markers as never matching: the dependencies of
    the extras are missing from the lock it writes and from the environment it installs.
  - A lock comes from whichever PDM locked it, so a developer or an update bot on the newest PDM
    hands CI a `4.6.0` lock. On 2026-12-03, a consumer's default-branch build failed
    `report:dependency-track` that way: `cyclonedx-py` stopped with "This functionality requires
    optional dependencies", since `jsonschema`, `referencing` and `lxml` were not installed. With
    that lock, 2.29.7 installs 95 packages and rewrites the lock; 2.29.8 installs the 114 it names
    and leaves it unchanged.
- **The fix:**
  - `PDM_SPEC` and its copies moved to 2.29.8, which reads both formats. On a `4.5.1` lock it
    installs the same packages as 2.29.7 and leaves the lock unchanged. Its own requirements are
    those of 2.29.7, so the `unearth` and `hishel` pins beside it hold.
  - 2.29.8 was adopted four days after its release instead of a week, under a one-time
    `cooldown=4` on the pin that was removed once 2.29.8 was past the default cooldown on
    2026-12-07.
  - The Azure DevOps abstract and the GitHub Actions steps install 2.29.8 from the merge on. GitLab
    CI runs the image pinned by digest in `gitlab/python/abstracts/pdm.yaml`, which reaches 2.29.8
    once the scheduled dependency update pins the image the merge rebuilds.
  - The pin trails the newest PDM by at least the cooldown, so a release that changes the lock
    format again can repeat this. A consumer avoids it by locking with the pinned PDM, or by naming
    the packages its jobs need in a dependency group, where neither format puts a marker on them.
- **Status:** Fixed in #847. GitLab CI follows once its image digest is re-pinned.

## KI-10 — A Claude run that reached a usage limit fails its pull request

- **Where:** the `Run Claude Code Review` step of `.github/workflows/reusable-claude-review.yaml`,
  job `claude-review` (the check `claude-review / claude-review`), and the `Run Claude Code` step of
  `.github/workflows/reusable-claude-mention.yaml`, job `claude`.
- **What happens:**
  - When the Claude account has reached a usage limit, the action's first request is refused with
    HTTP 429, the run ends at once on a result marked `is_error`, and the action fails the step:
    `Claude result reported subtype success with is_error:true`.
  - The check goes red on a pull request nothing is wrong with. It blocks the merge wherever every
    check must pass, and GitHub mails whoever pushed about the failed run.
  - In this repository, 115 of the 125 failed reviews whose logs GitHub still served were that,
    between 2026-09-25 and 2026-12-12: 78 the weekly limit, 37 the organization's monthly spend
    limit. In the other repositories that call the workflow, all 75 failures since 2026-11-12 were.
  - An empty `CLAUDE_CODE_OAUTH_TOKEN` failed the same way, after the action had posted its tracking
    comment, and a caller that did not pass the secret could not start the workflow at all, since it
    was `required: true`.
- **The fix:**
  - A step before the action skips it, with a warning, when the token is empty, and the secret is
    `required: false`.
  - The action's step carries `continue-on-error`, and the step after it, `Check why Claude failed`,
    decides the job from the execution file the action writes. A run whose last top-level assistant
    message carries the `error` kind `rate_limit` (every HTTP 429) or `billing_error` (no credit)
    passes with a warning naming the reason; every other failure fails the job as before, the 10
    of this repository's failures that were a real defect among them (a pinned CLI that did not
    support the model, HTTP 400). `.docs/claude-review.md` has the rule and why.
- **How it is proven:** `make test ONLY=claude-known-failures` runs both steps, extracted from each
  workflow, against the execution file a run of this repository wrote on 2026-12-12 when the weekly
  limit was reached, and against variations of it, one per kind of error the Agent SDK declares.
- **Status:** Fixed: a usage or rate limit, a lack of credit or an empty token passes with a
  warning. A caller that sets `require_token` gets a failed job for the empty token.

## KI-11 — `terra install` stops when HashiCorp's version service is down

- **Where:** the steps KI-06 names, which install terra and then run `terra install`.
- **What happens:**
  - `terra install` resolves Terraform's newest version from `checkpoint-api.hashicorp.com`. On
    2026-12-29 every path of that host answered HTTP 502, from 18:40 UTC at the latest. HashiCorp's
    status page reported no incident. The same service had been down on 2026-06-30.
  - A runner that already has Terraform keeps it and logs a warning. A runner with none, as every
    hosted one starts, has no version to install, so the step fails before any check runs: `FATA
    Could not find the latest Terraform version to install: version lookup failed: HTTP 502 from
    https://checkpoint-api.hashicorp.com/v1/check/terraform`.
  - The second run of `install-dependencies.sh` fails the same way: it brings the pinned
    Terragrunt, and Terraform is what is missing.
- **The fix:**
  - rios0rios0/terra#386 asks Terraform's GitHub releases when that service fails, and accepts
    stable versions only. 1.20.1 is the first release that carries it.
  - HashiCorp's own Releases API is not the fallback because it failed in the same outage: it
    answered HTTP 502 too, except for the answers its CDN still had cached.
  - `TERRA_PINNED_VERSION` in `global/scripts/shared/pinned-versions.sh` moved, with its digests,
    from 1.19.0 to 1.20.1 on the day of its release, under a one-time `cooldown=0` that is to be
    removed once 1.20.1 is past the default cooldown on 2027-01-05.
- **How it is proven:** during the outage, `install.sh` and then `install-dependencies.sh` in an
  empty `$HOME`, with no Terraform on `PATH`: with terra 1.19.0 the step failed at the `FATA`
  above, and with 1.20.1 it installed Terraform 1.17.3 and Terragrunt 1.2.4.
- **What is left:** the GitHub lookup has the rate limit KI-06 describes, so where no token is
  passed, a runner with no Terraform can still stop if both fail at once. The Terraform archive
  itself still comes from `releases.hashicorp.com`.
- **Status:** Fixed: terra 1.20.1 is pinned.

## KI-12 — `test:validate` stops when HashiCorp's list of versions is down

- **Where:** the `Setup Terraform` step of `.github/workflows/terra.yaml`, in job
  `tests-test_validate` (`tests > test:validate`). GitLab CI and Azure DevOps were never affected:
  there the job installs Terraform through the terra CLI, like every other one.
- **What happens:**
  - The step used `hashicorp/setup-terraform`, which reads
    `https://releases.hashicorp.com/terraform/index.json`, the list of every version, on each run.
    It does so for a pinned version too, and on a runner that has Terraform already.
  - On 2026-12-30, from about 02:30 UTC, that one file answered HTTP 502 at HashiCorp's European
    servers, while the archives, their checksums and the providers still arrived. HashiCorp's status
    page reported no incident. Each run of the job stopped after a second with `Request failed with
    status code 502`, and the jobs beside it, which run `terra install`, were green.
- **The fix:** the job installs Terraform like the others, with `terra/install.sh` and
  `terra install`. That keeps the Terraform a runner has, finds the newest version on GitHub when
  HashiCorp's version service is down (KI-11), and never reads the list. It also installs
  Terragrunt, which this tier does not need: a few seconds.
- **How it is proven:** during the outage, the new steps in an empty container whose
  `releases.hashicorp.com` was a European server that answered 502 for the list, with the version
  service down as well: Terraform 1.17.3 was installed after 18 seconds, and three root modules
  were valid after 54 more. `make test ONLY=terra-pipeline` (section 6) holds that no job uses such
  an action again.
- **What is left:** the archive of Terraform and HashiCorp's own providers still come from
  `releases.hashicorp.com`. When the whole host is down, a runner without them cannot validate.
- **Status:** Fixed in #893.
