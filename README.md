<h1 align="center">Pipelines</h1>
<p align="center">
    <a href="https://github.com/rios0rios0/pipelines/releases/latest">
        <img src="https://img.shields.io/github/release/rios0rios0/pipelines.svg?style=for-the-badge&logo=github" alt="Latest Release"/></a>
    <a href="https://github.com/rios0rios0/pipelines/blob/main/LICENSE">
        <img src="https://img.shields.io/github/license/rios0rios0/pipelines.svg?style=for-the-badge&logo=github" alt="License"/></a>
    <a href="https://github.com/rios0rios0/pipelines/actions/workflows/default.yaml">
        <img src="https://img.shields.io/github/actions/workflow/status/rios0rios0/pipelines/default.yaml?branch=main&style=for-the-badge&logo=github" alt="Build Status"/></a>
    <a href="https://sonarcloud.io/summary/overall?id=rios0rios0_pipelines">
        <img src="https://img.shields.io/sonar/coverage/rios0rios0_pipelines?server=https%3A%2F%2Fsonarcloud.io&style=for-the-badge&logo=sonarqubecloud" alt="Coverage"/></a>
    <a href="https://sonarcloud.io/summary/overall?id=rios0rios0_pipelines">
        <img src="https://img.shields.io/sonar/quality_gate/rios0rios0_pipelines?server=https%3A%2F%2Fsonarcloud.io&style=for-the-badge&logo=sonarqubecloud" alt="Quality Gate"/></a>
    <a href="https://www.bestpractices.dev/projects/12028">
        <img src="https://img.shields.io/cii/level/12028?style=for-the-badge&logo=opensourceinitiative" alt="OpenSSF Best Practices"/></a>
</p>

Comprehensive, enterprise-grade SDLC pipeline templates for **GitHub Actions**, **GitLab CI**, and **Azure DevOps** with security scanning (SAST), dependency analysis (SCA), supply chain security (SSCA), testing, and deployment automation for multiple programming languages.

## Supported Platforms & Languages

### Platforms

| Platform           | Status       | Documentation                  |
|--------------------|--------------|--------------------------------|
| **GitHub Actions** | Full Support | [Usage Guide](#github-actions) |
| **GitLab CI**      | Full Support | [Usage Guide](#gitlab-ci)      |
| **Azure DevOps**   | Full Support | [Usage Guide](#azure-devops)   |

### Programming Languages

| Language               | GitHub Actions | GitLab CI | Azure DevOps | Features                          |
|------------------------|----------------|-----------|--------------|-----------------------------------|
| **GoLang**             | yes            | yes       | yes          | Binary, Docker, ARM deployment    |
| **Python**             | yes            | yes       | yes          | PDM, Docker, K8s deployment       |
| **Java**               | yes            | yes       | yes          | Maven, Gradle, Docker             |
| **JavaScript/Node.js** | yes            | yes       | yes          | npm, Yarn, Docker, K8s deployment |
| **PHP**                | yes            | no        | no           | Composer, Docker                  |
| **Ruby**               | yes            | no        | no           | Bundler, Docker                   |
| **.NET/C#**            | yes            | yes       | yes          | Framework, Core, Docker           |
| **Dart**               | yes            | yes       | yes          | pub.dev, Docker, native binary    |
| **Flutter**            | yes            | yes       | yes          | Web, Android APK/AAB, Docker      |
| **Terraform**          | no             | yes       | yes          | Infrastructure as Code            |
| **Terra CLI**          | yes            | yes       | yes          | Terraform/Terragrunt wrapper      |
| **Argo CD**            | no             | no        | yes          | GitOps repository of Helm charts  |

## Project Structure

```
pipelines/
├── .github/workflows/          # GitHub Actions reusable workflows
│   ├── go-docker.yaml         # Go with Docker delivery
│   ├── go-render.yaml         # Go with Docker delivery + Render deployment
│   ├── go-flyio.yaml          # Go with Docker delivery + Fly.io deployment
│   ├── aws-ecs.yaml           # A delivered image released to Amazon ECS on Fargate
│   ├── go-binary.yaml         # Go binary compilation
│   ├── pdm-docker.yaml        # Python/PDM with Docker
│   ├── gradle-docker.yaml     # Java/Gradle with Docker delivery
│   ├── maven-docker.yaml      # Java/Maven with Docker delivery
│   ├── yarn-docker.yaml       # JavaScript/Yarn with Docker delivery
│   ├── npm-docker.yaml        # JavaScript/npm with Docker delivery
│   ├── composer-docker.yaml   # PHP/Composer with Docker delivery
│   ├── bundler-docker.yaml    # Ruby/Bundler with Docker delivery
│   ├── dotnet-docker.yaml     # .NET with Docker delivery
│   ├── dart-docker.yaml       # Dart with Docker delivery
│   ├── dart-library.yaml      # Dart package published to pub.dev
│   ├── flutter-artifacts.yaml # Flutter web bundle + Android APK/AAB
│   └── ...
├── gitlab/                     # GitLab CI pipeline templates
│   ├── golang/                # Go language pipelines
│   ├── java/                  # Java language pipelines
│   ├── python/                # Python language pipelines
│   ├── javascript/            # JavaScript/Node.js pipelines
│   ├── dotnet/                # .NET language pipelines
│   ├── dart/                  # Dart and Flutter pipelines
│   ├── terraform/             # Terraform pipelines (raw terraform/terragrunt)
│   ├── terra/                 # Terra CLI pipelines (terraform/terragrunt wrapper)
│   └── global/                # Shared GitLab configurations
├── azure-devops/              # Azure DevOps pipeline templates
│   ├── golang/                # Go language pipelines
│   ├── java/                  # Java language pipelines
│   ├── python/                # Python language pipelines
│   ├── javascript/            # JavaScript/Node.js pipelines
│   ├── dotnet/                # .NET language pipelines
│   ├── dart/                  # Dart and Flutter pipelines
│   ├── terraform/             # Terraform pipelines (raw terraform/terragrunt)
│   ├── terra/                 # Terra CLI pipelines (terraform/terragrunt wrapper)
│   ├── argocd/                # Argo CD pipelines (GitOps repositories of Helm charts)
│   └── global/                # Shared Azure DevOps templates
├── global/                     # Shared resources across platforms
│   ├── scripts/               # Automation scripts
│   │   ├── tools/             # Language-agnostic tools
│   │   │   ├── codeql/        # SAST security scanning (CodeQL)
│   │   │   ├── gitleaks/      # Secret scanning
│   │   │   ├── hadolint/      # Dockerfile linting
│   │   │   ├── actionlint/    # GitHub Actions workflow linting
│   │   │   ├── checkov/       # IaC misconfiguration scanning (Terraform)
│   │   │   ├── semgrep/       # Static analysis
│   │   │   ├── sonarqube/     # Code quality
│   │   │   └── dependency-track/ # SCA analysis
│   │   ├── languages/         # Language-specific scripts
│   │   │   ├── golang/        # Go scripts (test, cyclonedx, golangci-lint, init)
│   │   │   ├── dart/          # Dart/Flutter scripts (setup, format, analyze,
│   │   │   │                  #   test, unused, sca, build, publish)
│   │   │   ├── argocd/        # Argo CD scripts (helm-lint, render, schema)
│   │   │   ├── static/        # Sites of plain files (html, css, browser, prepare)
│   │   │   └── python/        # Python scripts (cyclonedx)
│   │   ├── deploy/            # MVP hosting providers (50-deployment stage)
│   │   │   ├── cloudflare/    # Cloudflare Pages + Workers
│   │   │   ├── vercel/        # Vercel
│   │   │   ├── render/        # Render
│   │   │   ├── netlify/       # Netlify
│   │   │   ├── flyio/         # Fly.io
│   │   │   └── ecs/           # Amazon ECS on Fargate (GitHub Actions only)
│   │   └── shared/            # Common utilities
│   ├── containers/            # Custom Docker images
│   │   ├── golang.*/          # Go development images
│   │   ├── python.*/          # Python development images
│   │   ├── awscli.latest/     # AWS CLI tools
│   │   └── tor-proxy.latest/  # Network proxy tools
│   └── configs/               # Configuration files
├── makefiles/                  # Includable Makefile fragments for local usage
│   ├── common.mk              # Security tools (sast) and setup
│   ├── golang.mk              # Go targets (lint, test)
│   ├── python.mk              # Python/PDM targets (lint, test)
│   ├── java.mk                # Java/Gradle targets (lint, test)
│   ├── javascript.mk          # JavaScript/Yarn targets (lint, test)
│   ├── dotnet.mk              # .NET/C# targets (lint, test)
│   ├── dart.mk                # Dart/Flutter targets (lint, test, sca, build)
│   ├── static.mk              # Static site targets (lint, test)
│   ├── terraform.mk           # Terraform targets (lint, test)
│   └── terra.mk               # Terra CLI targets (lint, test)
├── .docs/                      # Documentation and examples
│   └── examples/              # Per-provider usage examples
└── .github/tests/              # Validation scripts for this repository
```

### Pipeline Architecture

Each platform follows a consistent **5-stage pipeline architecture**:

1. **Code Check (Style/Quality)** - Linting, formatting, code quality, basic checks (rebase verification, changelog validation)
2. **Security (SCA/SAST)** - Vulnerability scanning, secret detection
3. **Tests** - Unit tests, integration tests, coverage reporting
4. **Management** - Dependency tracking, SBOM generation
5. **Delivery** - Build artifacts, container images, deployments

## Installation

### Recommended

```bash
mkdir -p $HOME/Development/github.com/rios0rios0
cd $HOME/Development/github.com/rios0rios0
git clone https://github.com/rios0rios0/pipelines.git
```

`make setup` does exactly this and is safe to re-run -- it clones on the first
call and fast-forwards afterwards. Override the location with `PIPELINES_HOME`:

```bash
make setup PIPELINES_HOME=/opt/pipelines
```

`setup` is the first target of `common.mk`, so in a project that includes it
first, a bare `make` runs it too. A Go CodeQL scan is the exception: its
autobuilder runs a bare `make` before it builds the module, and the CodeQL
runner sets `PIPELINES_SETUP_SKIP` for that build. `setup` then leaves
`PIPELINES_HOME` alone, so a scan clones nothing and never fast-forwards your
checkout.

### The `clone.sh` one-liner

```bash
curl -sSL https://raw.githubusercontent.com/rios0rios0/pipelines/main/clone.sh | bash
```

`clone.sh` still exists and does the same two `git` commands, but nothing in
this repository uses it any more and it is no longer the recommended path.
Piping a remote script into a shell executes whatever that URL returns at that
moment, from a branch, unpinned and unverified, with your user's privileges --
the same pattern the SAST stage here flags in consumers' pipelines, and it is
not worth making an exception for it just because the script is ours.

## Platform Usage

### GitHub Actions

GitHub Actions workflows are located in `.github/workflows/` and can be used as reusable workflows.

#### Available Workflows

| Workflow                     | Purpose                                    | Languages     |
|------------------------------|--------------------------------------------|---------------|
| `go.yaml`                    | Go testing and quality checks              | Go            |
| `go-docker.yaml`             | Go with Docker image delivery              | Go            |
| `go-render.yaml`             | Go with Docker delivery + Render deployment | Go            |
| `go-flyio.yaml`              | Go with Docker delivery + Fly.io deployment | Go            |
| `aws-ecs.yaml`               | A delivered image released to [Amazon ECS on Fargate](#amazon-ecs-on-fargate-aws-ecsyaml) | any |
| `go-library.yaml`            | Go module tagged for the proxy             | Go            |
| `go-binary.yaml`             | Go binary compilation and release          | Go            |
| `pdm.yaml`                   | Python/PDM testing and quality checks      | Python        |
| `pdm-docker.yaml`            | Python/PDM with Docker image delivery      | Python        |
| `pdm-library.yaml`           | Python package published to PyPI           | Python        |
| `gradle.yaml`                | Java/Gradle testing and quality checks     | Java          |
| `gradle-docker.yaml`         | Java/Gradle with Docker image delivery     | Java          |
| `gradle-library.yaml`        | Java/Gradle library published to a registry | Java         |
| `yarn.yaml`                  | JavaScript/Yarn testing and quality checks | JavaScript    |
| `yarn-docker.yaml`           | JavaScript/Yarn with Docker image delivery | JavaScript    |
| `yarn-cloudflare.yaml`       | JavaScript/Yarn deployed to Cloudflare     | JavaScript    |
| `yarn-library.yaml`          | JavaScript/Yarn package published to npm   | JavaScript    |
| `dotnet.yaml`                | .NET testing and quality checks            | C#            |
| `dotnet-docker.yaml`         | .NET with Docker image delivery            | C#            |
| `dotnet-library.yaml`        | .NET package published to NuGet            | C#            |
| `npm.yaml`                   | JavaScript/npm testing and quality checks  | JavaScript    |
| `npm-docker.yaml`            | JavaScript/npm with Docker image delivery  | JavaScript    |
| `npm-cloudflare.yaml`        | JavaScript/npm deployed to Cloudflare      | JavaScript    |
| `npm-library.yaml`           | JavaScript/npm package published to npm    | JavaScript    |
| `maven.yaml`                 | Java/Maven testing and quality checks      | Java          |
| `maven-docker.yaml`          | Java/Maven with Docker image delivery      | Java          |
| `maven-library.yaml`         | Java/Maven library published to a registry | Java          |
| `composer.yaml`              | PHP/Composer testing and quality checks    | PHP           |
| `composer-docker.yaml`       | PHP/Composer with Docker image delivery    | PHP           |
| `composer-library.yaml`      | PHP package published to Packagist         | PHP           |
| `bundler.yaml`               | Ruby/Bundler testing and quality checks    | Ruby          |
| `bundler-docker.yaml`        | Ruby/Bundler with Docker image delivery    | Ruby          |
| `bundler-library.yaml`       | Ruby gem published to RubyGems             | Ruby          |
| `dart.yaml`                  | Dart/Flutter quality, security, and tests  | Dart/Flutter  |
| `dart-docker.yaml`           | Dart/Flutter with Docker image delivery    | Dart/Flutter  |
| `dart-cloudflare.yaml`       | Dart/Flutter deployed to Cloudflare        | Dart/Flutter  |
| `dart-library.yaml`          | Dart package published to pub.dev          | Dart          |
| `flutter-artifacts.yaml`     | Flutter web bundle and Android APK/AAB     | Flutter       |
| `static.yaml`                | HTML and CSS checks and browser tests of a site without a build | HTML/CSS |
| `static-cloudflare.yaml`     | A site without a build deployed to Cloudflare | HTML/CSS   |
| `terra.yaml`                 | Terra CLI quality, security, and tests     | Terraform/HCL |
| `checks.yaml`                | Rebase and changelog gate for a repository with no build | any |
| `checks-library.yaml`        | The changelog gate, then a tag and GitHub Release from a bump commit, for a repository with no build | any |
| `release.yaml`               | Tag and GitHub Release from a bump commit  | any           |
| `update-major-version-tag.yaml` | Moving `vN` tag for action consumers    | any           |
| `dependency-updates.yaml`    | Twice-weekly pull request bumping stale pinned dependencies, never to a known-vulnerable release | all |
| `dependency-updates-verify.yaml` | Required check proving a pull request's pin changes introduce no known vulnerability | all |
| `reusable-claude-review.yaml`  | `Claude Review` — automated review on pull requests (not drafts, forks or automation branches) | any |
| `reusable-claude-mention.yaml` | `Claude Mention` — responds to `@claude` mentions | any  |

#### Projects in a Subfolder (`working_directory`)

A repository whose project does not live at its root -- a Rails API under `api/` beside a React
frontend under `app/`, a gem under `gem/`, a site under `web/` -- passes its path once:

```yaml
jobs:
  api:
    uses: 'rios0rios0/pipelines/.github/workflows/bundler.yaml@main'
    with:
      working_directory: 'api'

  app:
    uses: 'rios0rios0/pipelines/.github/workflows/npm.yaml@main'
    with:
      working_directory: 'app'
```

`working_directory` is optional and defaults to `.`, so a consumer that does not pass it sees no
change at all.

| Workflows                                                     | Inputs                              |
|---------------------------------------------------------------|-------------------------------------|
| `bundler.yaml`, `bundler-library.yaml`, `bundler-docker.yaml` | `working_directory`, `ruby_version` |
| `npm.yaml`, `yarn.yaml`                                       | `working_directory`, `node_version` |
| `npm-library.yaml`, `npm-docker.yaml`                         | `working_directory`                 |
| `yarn-library.yaml`, `yarn-docker.yaml`                       | `working_directory`                 |

**What it scopes.** Everything that reads the project's own manifest: `bundle install` (through
`ruby/setup-ruby`), RuboCop, debride, bundler-audit, the Ruby test task, the npm/Yarn install,
`lint:ci`, Prettier, Knip, the audit, `test:ci`, `build`, and the coverage, JUnit and artifact
paths those produce. `actions/setup-node` is pointed at the project's own lockfile, which it
otherwise looks for in the workspace root only -- failing on its second step with
"Dependencies lock file is not found".

**What it deliberately does not scope.** Gitleaks, Semgrep, CodeQL, Hadolint and `basic-checks`
keep running from the repository root. They are repository-wide by design: Gitleaks reads the
whole git history, Semgrep and CodeQL analyse every source file wherever it lives, Hadolint looks
for a Dockerfile anywhere, and `basic-checks` reads the changelog and the branch. Scoping them to
one directory would silently shrink the security surface of a monorepo -- which is exactly the
shape where the unscanned file is in the other folder. CodeQL needs no source-root hint either:
the language is named explicitly rather than autodetected, and the extractor walks the whole
checkout. The delivery jobs of the `-library` and `-docker` variants stay repository-scoped for
the same reason -- a release tag and a Docker build are facts about the repository, not about one
directory in it.

**Ruby version.** `bundler.yaml` also takes `ruby_version`. Left empty -- the default -- the
version comes from `<working_directory>/.ruby-version` when that file exists, and falls back to
`3.3`, the version the workflow hardcoded before the input existed. `.tool-versions` is not read:
asdf and mise write one for `nodejs` or `python` alone, so its existence is no evidence that a
`ruby` line is in it, and `ruby/setup-ruby` handed a `.tool-versions` without one fails the step
instead of falling back. A project declaring its version anywhere else (`.tool-versions`,
`mise.toml`, the `ruby` directive in the Gemfile) passes `ruby_version: 'default'` and lets
`ruby/setup-ruby` find it.

**Node version.** `npm.yaml` and `yarn.yaml` also take `node_version`, which is handed to
`actions/setup-node` by every job in those pipelines -- ESLint, Prettier, Knip, the audit, the
tests and the build. It defaults to `'24'`, the LTS line the GitLab CI and Azure DevOps JavaScript
pipelines run too, supported until 30 April 2028; it was `'20'` until that line reached its end of
life. A project on another major names it, or pins an earlier tag of this repository. npm makes a
mismatch quiet rather than loud: a project whose `engines` say `>=24` still installs on an older
Node, because `npm ci` only WARNS `EBADENGINE` unless `engine-strict` is set, so it surfaces two
jobs later as a test run that dies on an API the runtime does not have. The composed variants --
`npm-library.yaml`, `npm-docker.yaml`, `yarn-library.yaml`, `yarn-docker.yaml` -- do not expose the
input and run the base pipeline on its default.

**Coverage and SonarQube.** The coverage artifact is uploaded and unpacked at
`<working_directory>/coverage/`, so a `sonar-project.properties` naming
`sonar.javascript.lcov.reportPaths=<working_directory>/coverage/lcov.info` is what the scan reads.
The scan itself stays repository-wide -- `sonar.sources` is still the whole repository -- and only
the coverage LOOKUP follows the project, through `SONAR_PROJECT_DIR` on the Sonar step. Without
that the shared runner would find no coverage at the root and append an empty
`sonar.*.reportPaths`, overriding the repository's own value and reporting 0% coverage on new
code.

**Not threaded.** `npm-cloudflare.yaml` and `yarn-cloudflare.yaml` do not take the input. Their
deployment job builds and uploads through the shared `50-deployment/cloudflare` action, whose
`build_command` and `output_directory` are repository-root-relative and shared with the GitLab and
Azure DevOps templates; a subfolder project expresses the path there
(`build_command: 'cd app && npm ci && npm run build'`, `output_directory: 'app/dist'`) until that
contract is changed on its own.

`make test ONLY=working-directory` fails if any of the above regresses.

#### CodeQL on Its Own Runners (`codeql_runs_on`)

On self-hosted runners that share a host, CodeQL is the job that runs the host out of memory. It
sizes itself from the machine rather than from what the job is allowed: a runner that is not in a
container of its own shows the action the host's whole memory and every CPU, and the analysis asks
for nearly all of both. Two analyses that land on the same host together exceed its memory, and the
kernel's OOM killer ends one of them. On a runner run as a systemd service the job then fails with
"The runner has received a shutdown signal", which reads like someone stopped the runner rather than
like the machine ran out.

`codeql_runs_on` sends the CodeQL job alone to its own runners, while every other job keeps `runs_on`.
Pointed at a label that only one runner per host carries, it caps CodeQL at one analysis per
machine:

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main'
    with:
      runs_on: '["self-hosted"]'
      codeql_runs_on: '["self-hosted","heavy"]'
```

Empty, the default, runs CodeQL wherever `runs_on` says, so a consumer that does not pass it sees no
change. Like `runs_on`, it is a hard selector: set it only once a runner carrying every one of those
labels exists, or the job queues until GitHub times it out.

`go.yaml`, `npm.yaml` and `yarn.yaml` take it, and so does every workflow composed on them:
`go-docker.yaml`, `go-flyio.yaml`, `go-render.yaml`, `go-binary.yaml`, `go-library.yaml`,
`npm-docker.yaml`, `npm-library.yaml`, `npm-cloudflare.yaml`, `yarn-docker.yaml`,
`yarn-library.yaml` and `yarn-cloudflare.yaml`.

It is GitHub Actions only, as `runs_on` is: the GitLab CI and Azure DevOps CodeQL jobs take no
runner selector of their own. `make test ONLY=workflow-composition` fails if a composed workflow stops
forwarding it, or if the CodeQL job's fallback can no longer reach `runs_on`.

#### Lint and Tests on Their Own Runners (`lint_runs_on`, `tests_runs_on`)

Capping CodeQL at one analysis per host is not enough where the hosts are small: the OOM killer ends
any two heavy jobs that land on one host together, and a Go pipeline has three. golangci-lint
type-checks the whole module in one process, and the `test:all` build instruments every package for
coverage, so one large test package makes the compiler hold several GB. Beside CodeQL, either one is
what gets killed; the tests report it as `compile: signal: killed` followed by a coverage drop.

`lint_runs_on` and `tests_runs_on` send those two jobs to their own runners the way `codeql_runs_on`
sends CodeQL. Pointed at the same label, the three heavy jobs run at most one per host, and every
other job keeps the whole pool:

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main'
    with:
      runs_on: '["self-hosted"]'
      codeql_runs_on: '["self-hosted","heavy"]'
      lint_runs_on: '["self-hosted","heavy"]'
      tests_runs_on: '["self-hosted","heavy"]'
```

The cost is queueing: with one such runner per host, the heavy jobs of concurrent pipelines wait for
each other instead of sharing a host. Empty, the default, leaves both jobs on `runs_on`. Only
`go.yaml` takes them, and so does every workflow composed on it: `go-docker.yaml`, `go-flyio.yaml`,
`go-render.yaml`, `go-binary.yaml` and `go-library.yaml`. `make test ONLY=workflow-composition` fails if
a composed workflow stops forwarding either one.

#### The Image Build on Its Own Runners (`docker_runs_on`)

`delivery > docker` builds the image for every platform at once (`linux/amd64,linux/arm64` by
default), so a Go image's build stage compiles the whole program twice in parallel, and each
`go build` runs as many compilers as the host has CPUs. A release starts two of those builds
together: the default-branch run of a bump merge builds the image, and the tag run that
`promote_release` dispatches skips every check and builds it again a few seconds later. When the
pair landed on one 12 GB, 6-CPU host, both builds died together, six minutes into a compile that
takes four there alone; both steps failed without printing an error, and the tag's deploy never
ran.

`docker_runs_on` sends the image build to its own runners the way `lint_runs_on` and `tests_runs_on`
send their jobs. Pointed at the same label, the build runs at most one per host beside the other heavy
jobs, and the second build of a release waits for a free runner instead of sharing one:

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-flyio.yaml@main'
    with:
      runs_on: '["self-hosted"]'
      codeql_runs_on: '["self-hosted","heavy"]'
      lint_runs_on: '["self-hosted","heavy"]'
      tests_runs_on: '["self-hosted","heavy"]'
      docker_runs_on: '["self-hosted","heavy"]'
```

The cost is the same queueing, now also in front of a deploy: the deploy needs the image, so it waits
while the build waits for a heavy runner. Empty, the default, leaves the job on `runs_on`.
`go-docker.yaml` takes it, and so do `go-flyio.yaml` and `go-render.yaml`, composed on it, and
`go-binary.yaml`, for its `deliver_docker` image. `make test ONLY=workflow-composition` fails if a
composed workflow stops forwarding it.

#### Test Only What a Pull Request Can Reach (`test_selection`)

A Go test job runs every package by default. `test_selection: affected` narrows both of its phases to
the packages a pull request can reach: the packages whose files it changed -- Go sources, tests, and
the files a `//go:embed` reads, such as migrations or templates -- and every package whose dependency
closure, test imports included, holds one of them. The closure is read from `go list -test`, once
under the unit tags and once under the `integration` tag. Pass it on pull requests only and keep the
full suite on the default branch:

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main'
    with:
      test_selection: "${{ github.event_name == 'pull_request' && 'affected' || 'all' }}"
```

The runner (`global/scripts/languages/golang/test/selection.sh`) compares HEAD with its merge base on
the pull request's base branch, and runs everything instead -- logging why -- when the change touches
`go.mod`, `go.sum`, `go.work`, `vendor/`, a Makefile, CI configuration or any other file outside every
Go package (a fixture at the repository root, a file a test opens by a relative path), or when no
merge base is found. A file in a package's directory or under its `testdata/` selects that package,
Markdown included, so a golden file or a package's own README runs its tests. Documentation outside
every package (Markdown, `.changes/`, licence files) selects nothing, except where a test pins a
document to the code: a changed document selects the packages whose `*_test.go`
files name it in a string literal -- its path from the repository's or the module's top, or its bare
file name -- so a test that checks a runbook against the code still runs. A change made only of
documentation no test names runs nothing and passes. The log names the changed packages and how many packages each phase runs.

What a narrowed run gives up: its coverage covers some packages' tests, so the coverage gate reports
it and does not enforce `coverage_threshold`; an empty test report does not fail the job; and the
test checkout fetches the whole history, to reach the merge base. A test that reads a document
without naming it in a literal (a path it builds from parts, say) does not run when only that
document changes -- which is why the default branch keeps running everything. Outside a `pull_request` event there is no base, and
`affected` runs everything. Only `go.yaml` takes it, and so do `go-docker.yaml`, `go-flyio.yaml` and
`go-render.yaml`.

On GitLab CI and Azure DevOps, set `GO_TEST_SELECTION=affected` and `GO_TEST_SELECTION_BASE` (a ref
or a commit the job's clone holds, deep enough to reach the merge base); a GitLab merge request
pipeline falls back to `CI_MERGE_REQUEST_DIFF_BASE_SHA`.

#### Stages Run One After Another

GitHub Actions has no stages: a job starts as soon as the jobs it `needs:` are done. Every
`<toolchain>.yaml` therefore spells its stages out as edges. Each security job needs every
code-check job (the changelog gate and the opt-in checks included), each tests job every security
job, the management job every tests job, and a delivery or deployment job the whole pipeline it
ships. A run reads code-check -> security -> tests -> management -> delivery, the jobs of one stage
in parallel, and a failed check stops the stages after it.

`basic-checks` runs on pull requests only, as do the Go pipeline's `migration-order` check and every
pipeline's `tests > test:pyramid` (see "Test Pyramid"), and
GitHub skips every job downstream of a skipped one unless its `if:` calls a status function, so
every job past the first stage gates on
`!cancelled() && !failure()`: it runs when a check was skipped by design, never when one failed,
and never on a cancelled run.

The Go cross-compile check (`cross_compile: true`, always on in `go-library.yaml`, an opt-in input on
`go-binary.yaml`) is one job, `code-check > quality:cross-compile`, that type-checks the six
OS/arch targets in parallel processes, as many at once as the runner has CPUs. It used to be a
matrix of six jobs, one per target, each spending more on checkout, Go and the module download
than on its seconds of `go vet`.

`make test ONLY=workflow-composition` (Test 18) fails on a job that can start before the stage it
follows has finished, and on one behind a skippable check that keeps the implicit `success()`.

A repository runs ONE such pipeline: its `default.yaml` calls one workflow from the table above, so
its checks, its release and whatever it delivers are stages of one run, not separate workflows
starting side by side on the same push. `checks-library.yaml` is that workflow for a repository with
no build (see Usage Example (Repository With No Build) below). Claude Review and Claude Mention stay
workflows of their own: they need permissions no pipeline job should hold, and the mention responder
answers comments rather than validating a commit.

#### One Required Check per Pipeline (`gate`)

Every base workflow -- `go.yaml`, `npm.yaml`, `yarn.yaml`, `pdm.yaml`, `maven.yaml`, `gradle.yaml`,
`composer.yaml`, `bundler.yaml`, `dotnet.yaml`, `dart.yaml`, `terra.yaml` and `checks.yaml` -- ends in a
job called `gate`. It needs every other job of its workflow and fails when any of them failed or was
cancelled; a job skipped by design (`basic-checks` on a push, an opt-in check, every job on a tag)
passes it. Require that one check rather than the pipeline's jobs, whose set changes with the inputs
a repository passes and with every stage this library adds:

| The caller's job calls | Check to require |
|------------------------|------------------|
| a base workflow, from a job named `checks` | `checks / gate` |
| a composed workflow, from a job named `default` | `default / <job> / gate`, the composed workflow's job that calls the base: `default / go / gate` for `go-library.yaml` or `go-docker.yaml`, `default / checks / gate` for `checks-library.yaml` |
| nothing: the pipeline declares its jobs itself, as this repository's own `default.yaml` does | `gate` |

GitHub matches a required check by its whole context, so moving a repository from a base workflow to
a composed one, or renaming the caller's job, renames the check: change the requirement with it.

- **It runs on `always()`, never `!cancelled()`.** A required check that is skipped counts as passing,
  so a gate that skipped itself on a cancelled run would let the pull request merge. It runs to fail
  instead.
- **It covers its own workflow.** A job a consumer declares beside the call, and a composed workflow's
  own delivery and deployment jobs, are outside it. Those run off pull requests, except
  `dart-library.yaml`'s `delivery > publish:validate`, which a repository requires by name if it is to
  block.
- **A dispatch cannot satisfy it.** Dispatched on a pull request's branch, a pipeline reports a gate on
  that commit too, with the pull-request checks skipped, but GitHub evaluates no check of a
  `workflow_dispatch` or `schedule` run for a pull request
  ([its documentation](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks#checks-from-some-workflow-jobs-are-not-evaluated)).
- **An advisory job stays advisory.** A failed job with a job-level `continue-on-error` reaches
  `needs` as `success` -- measured, not assumed -- so `management > report:sonarqube` and the other
  advisory jobs do not block through the gate.
- **A call whose every check is skipped now concludes `success`.** On a tag every base job skips, and
  a called workflow whose every job was skipped concludes `skipped`; the gate runs on every event, so
  the job calling the base workflow concludes `success` there instead. A job that needs it with the
  implicit `success()` therefore runs on a tag now: `dart-library.yaml`'s `delivery > publish:prod`
  publishes on a tag, as this README has always said, where it was skipped. A job gated on
  `!cancelled() && !failure()` sees no difference.

The gate holds no token (`permissions: {}`), checks nothing out, and reads `toJSON(needs)` from the
environment with `jq`, which GitHub-hosted runners carry. On a workflow that takes `runs_on` it runs
on the pipeline's runner, so a self-hosted runner needs `jq` too. `make test
ONLY=workflow-composition` (Test 19) holds its shape in every base workflow and in this repository's
own `default.yaml`, holds every gate to one script, and runs that script against the results it must
pass and refuse.

#### Only One Job of the Checks Can Write

The jobs that build, test and scan a project run its code and its packages, so each of them names
`permissions: contents: 'read'`. What they found is published by one more job,
**`management > report:results`**: the `Test Results` check, the coverage comment and the code scanning
alerts. It takes the files the other jobs hand over and runs no code of the project.

- **Keep the `permissions:` of the caller as the examples below show them.** That job names no rights of
  its own. It takes what the caller gives and publishes what that allows; a part that is refused turns
  yellow and blocks nothing. A called workflow can only lower what its caller gives, never raise it.
- **The files travel as artifacts**, named `publish-tests` and `publish-codeql-<language>`, kept for one
  day. Without storage for artifacts the results are not published, and the checks still decide.
- **These jobs still hold the caller's rights**, because they write: the release (`delivery-release`), the
  image (`delivery-docker`), the binaries of `go-binary.yaml` and the publication of `dart-library.yaml`.
  None of them runs on a pull request.
- **Call the workflows, not the CodeQL action by itself.** The action
  `github/global/stages/20-security/codeql` uploads nothing any more. A workflow of your own that uses it
  needs a job with `github/global/stages/35-management/publish-results` after it.

`make test ONLY=workflow-composition` (Test 20) reads every workflow and fails when a job can write that
is not on its list. `make test ONLY=publish-results` holds what is handed over and what is published.

The gate of `default.yaml` needs that file's release and container jobs as well as its checks. None of
them runs on a pull request, where they reach the gate as skipped; on a push or a dispatch it
concludes after them and reports them too. No job needs the gate, so no release or image waits for it.

#### Generated Code in the Coverage Report (`coverage_ignore_generated`)

A Go test job reports every package it covers, generated code included. `coverage_ignore_generated: true`
leaves files carrying Go's `// Code generated ... DO NOT EDIT.` header out of `cobertura.xml`. Use it when
generated code swamps the report: Azure DevOps repeats a file's whole source on the page of each class in
it, so a large parser with hundreds of classes writes gigabytes of HTML, can fill the agent's disk and end
the job at its time limit with every test passed.

It is off by default because it moves the percentage the report shows. Only the report changes:
`coverage.txt` stays whole, so the job's summary, `coverage_threshold` and SonarQube read what they always
did. `go.yaml`, `go-docker.yaml`, `go-flyio.yaml` and `go-render.yaml` take it.

On GitLab CI and Azure DevOps, set the pipeline variable `GO_COVERAGE_IGNORE_GENERATED=true`.

#### Go's Race Detector in the Tests (`race`)

The Go test job can run its tests under Go's race detector, which fails a test when two goroutines touch
the same memory without synchronisation. It is off by default, so no repository's tests change until it
chooses one of these values:

| Value | What runs with `-race` |
|-------|------------------------|
| `off` (the default; also empty or `false`) | nothing |
| `unit` (also `true`) | the unit phase |
| `all` | the unit phase and the integration phase |

The detector costs run time and memory. Go's documentation puts it at 2 to 20 times the run time and 5 to
10 times the memory. In one repository's CI runs on a hosted Azure DevOps agent, a database-backed service
with 1,484 unit tests and 373 integration tests:

- the unit tests went from 27 s to 71 s, about 2.6 times;
- the integration tests went from 21 s to 46 s, about 2 times.

These are figures from one suite, and others will vary with what their tests do. The integration phase
takes the detector only with `all`. A suite whose integration phase already runs close to its
`integration_timeout`, or close to the runner's memory, should start with `unit`.

`-race` needs cgo and a C compiler. The hosted runners have both, and the job fails with the reason when
either is missing: no compiler on `PATH`, or `CGO_ENABLED=0`. While the detector is on, both phases record
coverage in `atomic` mode instead of `count`, because `-race` requires it. It counts the same blocks, so the
merged `coverage.txt`, the report and `coverage_threshold` read the same numbers.

`go.yaml`, `go-docker.yaml`, `go-flyio.yaml` and `go-render.yaml` take `race`. On GitLab CI and Azure
DevOps, set the pipeline variable `GO_TEST_RACE=unit` or `all`. Locally, `GO_TEST_RACE=unit make test`.

#### One More Test Run in the Tests Stage (`extra_test_command`)

A consumer of a reusable workflow cannot add a job in the middle of it: a caller's job can only
`needs:` the called workflow as a WHOLE, delivery included, so a test job declared beside the call
starts at once, beside the first stage, and delivery never waits for it. The Go workflows therefore
run one extra test command as a job of their own in the tests stage, gated like `test:all`:

```yaml
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/go-binary.yaml@main'
    with:
      binary_name: 'my-tool'
      extra_test_name: 'windows'                     # the job is `tests > test:windows`
      extra_test_command: 'go test -count=1 ./...'   # shell, from the repository root
      extra_test_runs_on: '["windows-latest"]'       # empty runs it on `runs_on`
```

The race detector (`go test -race -count=1 ./...`), the suite on Windows, or packages the coverage
run does not reach are the uses it was added for. `go.yaml` takes the three inputs, and so does
every workflow composed on it. It is GitHub Actions only: on GitLab CI and Azure DevOps a consumer
adds its own job to the tests stage.

#### A Site Without a Build (`static-cloudflare.yaml`)

A landing page of plain HTML and CSS has no `package.json` to hang a pipeline on. This workflow
takes the folder as it is:

```yaml
on:
  push:
    branches: [ 'main' ]
    tags: [ '*' ]
  pull_request:
  workflow_dispatch:
    inputs:
      allow_rollback: { type: 'boolean', default: false }

permissions:
  actions: 'write'           # starts the run of the release tag
  checks: 'read'
  contents: 'write'          # tags the release
  pull-requests: 'read'
  security-events: 'write'   # CodeQL, when it is on

jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/static-cloudflare.yaml@main'
    with:
      site_directory: 'public'
      staging_worker: 'example-staging'
      production_worker: 'example'
      staging_url: 'https://staging.example.com'
      production_url: 'https://example.com'
      noindex_addresses: 'staging.example.com'
      promote_release: true
      allow_rollback: ${{ github.event_name == 'workflow_dispatch' && inputs.allow_rollback }}
    secrets:
      cloudflare_api_token: '${{ secrets.CLOUDFLARE_API_TOKEN }}'
      cloudflare_account_id: '${{ secrets.CLOUDFLARE_ACCOUNT_ID }}'
```

| Event | What runs |
|-------|-----------|
| a pull request | HTML (html-validate), CSS (stylelint), workflow files (actionlint), shell scripts, the change note; Semgrep and Gitleaks; `tests > test:all` in a real browser |
| a merge to `main` | the same, then `deployment > cloudflare` publishes to staging and checks `staging_url`; the merge of a version bump also tags the release |
| a version tag | `deployment > cloudflare` publishes to production and checks `production_url` |

`tests > test:all` serves the folder with Cloudflare's own local server, so `_headers` and
`404.html` apply. It opens every page at 360, 768, 1280 and 1920 px in the light and the dark theme
and fails on sideways scrolling, cut text, a picture that did not load, a console message, a
request to another host, anything the page's own policy blocks, a cookie, or a fault axe finds;
then on a local file or a part of a page that is named and does not exist; then on Lighthouse for
phones below 95 for performance or 100 for the rest. The best of three measurements counts. Every
picture it took is in the `static-site` artifact.

After publishing, the same job waits until the address serves the commit it published, which `version_file`
proves, then repeats those checks there, without Lighthouse. It also compares each page with its
file (title, text, links, pictures, scripts), and each header a rule of `_headers` names for that
file, since the network in front of a site can change both. A page that answers 403 fails: an error
page is never taken for the site. Its other inputs are for a real domain: `smoke_user_agent` and the
secret `smoke_headers` for a firewall that asks for a key, `redirect_addresses` for `www` and plain
`http`, `check_cache` for a zone that replaces `Cache-Control`, and `verify_command` for a check of
the project's own.

**Search engines.** `noindex_addresses` lists the addresses that must answer
`X-Robots-Tag: noindex`; every other checked address must not. While `production_url` is on the
list the folder itself is held to it. Opening a site is therefore one change with two parts, the
header and the list, and the tests fail while only one is done.

**What is refused before anything is published:** an empty setting, by its name; a production run
whose tag is no version; a Worker that does not exist or that the token may not use. A domain that is
connected to another Worker is found only by the check afterwards, because a limited token cannot read
it.

**Set up once per site, by hand**, in Cloudflare's dashboard:

1. The two Workers: Workers & Pages > Create > "Upload your static files" > a zip of the folder > a
   name > Deploy. Once for staging, once for production.
2. The zone: SSL/TLS > Edge Certificates > "Minimum TLS Version" 1.2 and "Always Use HTTPS" on. Unlike
   Pages, a Worker neither refuses TLS 1.0 nor sends `http://` to `https://` by itself. Name the
   `http://` address in `redirect_addresses`, which proves the second one.
3. The site's domain, connected to the production Worker, and a host such as `staging.example.com`,
   connected to the other one: only there do the zone's settings apply, as they do in production.
4. The API token: Manage account > Account API tokens > Create > "Start from scratch" > scope
   "Specified Workers" > the two Workers > "Editor" > an end date.

[Such a token](https://developers.cloudflare.com/workers/authorization/) can publish and go back. It
cannot create a Worker, touch a domain or reach another site. A token that opens more, the Pages
projects or the Workers of the whole account, is refused before publishing.

**`_headers`.** Cloudflare applies the rules in the alphabetical order of their patterns, not in the
order of the file, and joins the values when two rules set the same header. For `X-Robots-Tag` that is
harmless, and for `Cache-Control` it gives contradictory values: write `! Cache-Control` in the later
rule first. The local server of the checks does the same.
A rule also applies to a missing file below its pattern: with `/fonts/*` and a long life, a browser
keeps the 404 of a file it asked for in the moment of a release. Name the files, or give an hour at
most; the tests fail otherwise.

**The 404 page.** Cloudflare may add a script of its own to it. When the page's policy refuses that
script, the check after a deployment only notes it. On any other page it is a fault; `no-transform` in
the `Cache-Control` of a page keeps Cloudflare from changing it, and from compressing it.

The secrets are repository secrets: those of an environment never reach a workflow of another
owner's repository.

**A runner of its own for the job with the key.** `deployment > cloudflare` holds the API token. On a
runner that is kept between jobs, a process that an earlier job left behind could see it. Name a runner
that is thrown away after each job, and the other jobs stay on `runs_on`:

```yaml
    runs_on: '["self-hosted"]'
    deployment_runs_on: '["ubuntu-latest"]'
```

Empty, the default, publishes where everything else runs. When one token covers both Workers, do not
make this depend on the tag: the publication to staging then holds the key of production too. The job
also checks the published site, so a firewall has to let that runner in: see `smoke_user_agent` and
`smoke_headers`.

**Going back.** `rollback_on_failure: true` makes the version that was live before live again when
the check after a release fails, runs out of its 30 minutes or is cancelled, and when the
publication itself fails or is cancelled halfway; the run stays red. It goes back only from the
version this run published: when another run published meanwhile, that version stays. Two deployments
of one Worker never run at the same time; of those that wait, GitHub keeps the newest and cancels the
others. When the site's firewall refuses the machine although it shows the key in `smoke_headers`, the
check saw no page, so the release stays. The same question is asked before publishing, and then nothing
is published, except on a run with `allow_rollback`. A page that answers 403 by itself is a broken page
and not the firewall: it is told apart by its `Content-Security-Policy` or `X-Content-Type-Options`
header, so let every answer of the site carry one of them. `rollback_on_failure` does
nothing on a run with `allow_rollback`, where the version before is the one somebody just left.
It also goes back when the check could not run at all, for example because an image or a
package did not download. It cannot when GitHub ends the job without its last steps: the runner is
lost, somebody forces the cancellation, or the job is cancelled before it starts. Then go back by
hand. Afterwards "Re-run failed jobs" publishes again, unless a newer release exists by then: the job asks
the release guard once more, before it publishes, and fails.

A site whose folder is made by a command names it in `prepare_command`, which runs before every
check and before publishing. It reads `SITE_COMMIT` and `SITE_VERSION`: the tag, or `0.0.0-<commit>`
when no tag runs. A project's own tests go in `extra_test_command`. The runner needs Docker for the browser (the Playwright image, about 1 GB to download once per Docker store), and no
browser and no root. It is GitHub Actions only.

Locally, `static.mk` gives `make lint` and `make test`; `STATIC_BROWSER=/path/to/chrome make test`
uses that browser instead of Docker.

#### An Application With Code of Its Own on Two Workers (`yarn-cloudflare.yaml`, `dart-cloudflare.yaml`)

Cloudflare can limit an API token to single Workers, but not to single Pages projects: a token that
publishes one project can change every other one of the account. These two workflows therefore also
publish to two Workers, one for staging and one for production, with the guards of
`static-cloudflare.yaml`:

```yaml
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/yarn-cloudflare.yaml@main'
    with:
      target: 'workers'
      staging_worker: 'example-staging'
      production_worker: 'example'
      staging_url: 'https://staging.example.com'
      production_url: 'https://example.com'
      build_env_vars: |
        VITE_API_URL=VITE_API_URL
      worker_vars: 'VITE_API_URL'
      verify_command: 'node functions/check_site.mjs'
      rollback_on_failure: true
    secrets:
      cloudflare_api_token: '${{ secrets.CLOUDFLARE_API_TOKEN }}'
      cloudflare_account_id: '${{ secrets.CLOUDFLARE_ACCOUNT_ID }}'
```

A caller that names no Worker keeps publishing to Pages, and nothing changes for it. With the two
Workers, `delivery > build` builds first, in a job without the API token and without `smoke_headers`,
adds `version_file` to the output, with the version and the commit, and hands over the files of
`output_directory`. Then `deployment > cloudflare` does this:

1. It checks the settings. It refuses an empty setting, a Worker that does not exist, and a token that
   reaches more than the two Workers.
2. It takes the built files. It refuses a link, and an `output_directory` that holds files of the
   commit.
3. It completes the project's own `wrangler.toml`: the name of the Worker, its `workers.dev` address
   (off, unless that is the address you gave) and the variables `worker_vars` names. They come from
   the build, so the code and the bundle get the same value. The project's file must not set any of
   these, nor a route: connect the domain to the Worker once, by hand. Nor a `[build]` command, which
   would run beside the key. Everything else in the file is
   the same for both Workers, bindings included: with a database or a KV namespace in it, staging reads
   and writes the same data as production.
4. It publishes, and waits until the address answers the new version five times in a row.
5. It runs `verify_command`. When a production release fails or is cancelled after it began to publish,
   `rollback_on_failure` makes the version before it live again, unless another run published
   meanwhile. The run stays red.

**What the separate build protects, and what not.** The build runs the packages of other people, and of
those only `wrangler` itself runs in the job that holds the token. So:

- The code of the Worker (`main` in `wrangler.toml`) comes from the commit, and the job that publishes
  installs no packages of the project. That code can import its own files, and no package.
- `verify_command` runs there too, after publishing, and gets `smoke_headers`. Keep it to files of the
  commit.
- The build can read `build_env_secrets`. Put nothing there that the build does not need.
- A runner that is kept between jobs is one machine for both. A build that leaves a process behind on it
  could still see the next job. Only a runner that is thrown away after each job closes that:
  `deployment_runs_on` sends `deployment > cloudflare` alone to one. This uses GitHub's own runner for a
  tag, which holds the key of production, and leaves the rest on `runs_on`:

  ```yaml
      runs_on: '["self-hosted"]'
      deployment_runs_on: "${{ github.ref_type == 'tag' && '[\"ubuntu-latest\"]' || '' }}"
  ```

  Empty, the default, publishes where everything else runs. The job brings its own Node and `wrangler`;
  from the runner it takes `bash`, `git`, `curl` and `jq`.
- `wrangler` is never one that the runner already has. It comes from
  `global/scripts/deploy/cloudflare/wrangler/package-lock.json`, which names every package below it with
  its checksum, and no install script runs. `WRANGLER_CLI_SPEC` in `build_env` names another version,
  without that lock. Node, npm and the other tools are still the runner's: only a runner that is thrown
  away protects those. To take a newer `wrangler`, change the version in `package.json` there and run
  `npm install --package-lock-only --ignore-scripts` in that folder.
  Look first whether the new `bin/wrangler.js` starts only its own `cli.js`: older versions handed over
  to another `wrangler` that they found in the `node_modules` of the project.
  `dependency-updates.yaml` asks OSV.dev about every package in that lock. A known vulnerability turns it
  red, and a newer `wrangler` is only named in its report. `overrides` in `package.json` takes the fixed
  version of a package that `wrangler` itself still pins to an older one, as it does for `ws`; remove such
  an entry when `wrangler` names that version or a newer one.

The build reads the variables of the environment without recording a deployment. An environment with
required reviewers asks twice, once for each job, and one with a custom protection rule refuses the build.
The files are kept as an artifact for five days at most; without storage for artifacts nothing is published.

One Worker gets one deployment at a time; of those that wait, GitHub keeps the newest and cancels the
others. When its turn comes, or when somebody uses "Re-run failed jobs", a tag that a newer release
replaced is refused.

**A release from before the move.** The tag of a release made while the site was on Pages holds the
workflow of that day, so `allow_rollback` on it publishes to Pages, which the address no longer shows,
and the run can be green. Go back to such a release with a build made by hand, or in the dashboard
under the Worker's "Deployments".

Create the two Workers first, then the token: Manage account > Account API tokens > Create > Start
from scratch > scope "Specified Workers" > these two > Editor. Such a token cannot create a Worker or
touch a domain. `npm-cloudflare.yaml` does not take these inputs. It is GitHub Actions only.

#### Splitting `test:all` Across Runners (`test_shards`)

A JavaScript test suite that takes most of a pipeline's time runs faster split across runners.
`yarn.yaml` takes `test_shards`, how many jobs run the suite, from 1 to 16. Sharding is opt-in:

```yaml
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/yarn-cloudflare.yaml@main'
    with:
      test_shards: 4
```

`1`, the default, runs the suite in one job, `tests > test:all`, exactly as before the input
existed: that job is unchanged but for `inputs.test_shards <= 1` in its `if:`. Above 1, the tests
stage runs other jobs, and `tests > test:all` is SKIPPED:

| Job | What it does |
|-----|--------------|
| `tests > test:all (shard <i>/<n>)`, one per shard | installs the dependencies, runs `yarn test:ci:shard --shard=<i>/<n>`, and uploads the shard's `coverage/coverage-final.json` as the artifact `coverage-shard-<i>` |
| `tests > test:all (merged)` | waits for every shard and fails when one did, unpacks each shard's report at `coverage/shards/<i>/`, runs `yarn test:ci:merge`, then publishes the coverage comment, the test results and the coverage artifact and runs `e2e:typecheck`, as `tests > test:all` does |

**A consumer that opts in renames its checks in the same change.** The verdict of a sharded run is
`tests > test:all (merged)`, so name it instead of `tests > test:all` in the branch's required
checks and in `deployment_required_checks`. A required check left on `tests > test:all` reads the
skipped job, and a skipped job passes a required check: pull requests would merge whatever the
shards found. `deployment_required_checks` would refuse every tag's deploy instead, since it wants
a run of that name that succeeded. The two names are distinct on purpose: were the merge also
`tests > test:all`, every run would carry two check runs of that name, one of them skipped -- in
the default mode too, in every consumer.

`tests > test:all (merged)` runs after a failed shard in order to fail, and is skipped as
`tests > test:all` is when something before the tests stage failed.

**What the project defines.** Both scripts are the project's own, in its `package.json`, and
`test:ci` stays what the single job runs:

- `test:ci:shard` runs the tests with coverage for the shard named by the `--shard=<i>/<n>` the job
  appends (Jest 28 or newer and Vitest take that argument as it is), writes
  `coverage/coverage-final.json`, and does not enforce the coverage threshold: one shard covers
  part of the code.
- `test:ci:merge [directory]` merges every `coverage-final.json` under the directory --
  `coverage/shards` by default, where the job puts shard `<i>`'s report at `coverage/shards/<i>/` --
  into `coverage/`: `coverage-summary.json`, `coverage-final.json` and `lcov`. It fails when the
  merged coverage misses the project's threshold. Each shard ran in a workspace of its own, so the
  absolute paths in their reports differ, and the merge re-roots them; the job hands them over as
  they are.

**What it costs.** Every shard checks out, installs and waits for a runner again, so a short suite
gains nothing. The coverage crosses between jobs as artifacts kept a day, and a shard whose upload
is refused fails, since the merge cannot judge the coverage without it: an account whose artifact
storage quota is spent goes back to `test_shards: 1` until it has room. A re-run of
`tests > test:all (merged)` alone after the shards' artifacts expired fails naming the shards;
re-run every job. No test-runner cache is carried between the shards: Jest's transform cache
measured about 1 GB for one configuration, and restoring it onto an ephemeral self-hosted runner
costs about what it saves (`AGENTS.md`, "Caches on a Self-Hosted Runner"). In the sharded mode
`Test Results` reads the `junit-report.xml` the merge leaves, if it leaves one; the shards' own are
not collected.

**SonarQube does not wait for the merge.** `management > report:sonarqube` keeps the needs of the
default path, so with shards it can scan before the merged coverage is uploaded and report none. A
consumer that reports to SonarQube keeps `test_shards: 1` for now.

`yarn-cloudflare.yaml`, `yarn-docker.yaml` and `yarn-library.yaml` take the input and pass it on. It
is GitHub Actions only, like `e2e_typecheck` and `build_env`: a caller of a reusable workflow cannot
add a job to its tests stage or change what `test:all` runs, which is what the input does for it,
while a GitLab CI consumer can extend the included `test:all` with `parallel:` (`CI_NODE_INDEX`,
`CI_NODE_TOTAL`) and add the merge job to the stage itself. The GitLab CI JavaScript test job keeps a
contract of its own besides -- `yarn test:ci` with a Cobertura report -- which reads none of the files
this merge writes. `make test ONLY=yarn-test-shards` holds all of it, the default job included: it must
stay the job `.github/tests/fixtures/yarn-test-all.yaml` holds, but for that one condition.

**On Azure DevOps** the tests stage (`azure-devops/javascript/stages/30-tests/yarn.yaml`) and
`yarn-library.yaml` take the same option as `TEST_SHARDS`, `1` by default, and ask less of the project:
it defines no script for it. Above 1, that many `test:shard` jobs each run
`yarn test:coverage --shard=<i>/<n>` with an LCOV report -- arguments of Jest 28 or newer -- and
`test:all` waits for them, joins their coverage and publishes it under the names it always had, so the
SonarQube job reads it as before. The join needs neither Node.js nor the project's dependencies
(`global/scripts/languages/javascript/merge-shards/run.sh`), and fails naming the shard when one left no
coverage. A project whose Jest configuration sets a `coverageThreshold` keeps `TEST_SHARDS: 1`: each
shard would be held to it alone, and the merge does not enforce one.

A project that tests with Vitest also sets `TEST_RUNNER: 'vitest'` on the tests stage. Each shard then
leaves a report in Vitest's own format, and `test:all` installs the project and merges them with
`yarn test:coverage --merge-reports`. The project's thresholds judge the merged coverage, once. The files
are read from where the project's configuration writes them: the JUnit results of each shard at
`JUNIT_RELATIVE_PATH` (`junit.xml` by default), and the merged coverage at `COBERTURA_RELATIVE_PATH` and
`LCOV_RELATIVE_PATH`. Two limits come from Vitest:

- a threshold set for a glob, rather than for the whole project, also holds each shard alone, so a project
  with one keeps `TEST_SHARDS: 1`;
- its reports name the files by their absolute path, so every job has to check the project out at the same
  path, as Microsoft-hosted agents do.

`make test ONLY=azure-yarn-library` holds both runners.

#### Running a Large Flutter Suite Faster

`flutter test` starts one tester process per test file. In a large suite, loading the application into
each of them and reading its coverage back costs about as much as the tests. Two inputs of `dart.yaml`,
and of every workflow composed on it, take that down; each is opt-in, and they work together:

```yaml
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/flutter-artifacts.yaml@main'
    with:
      test_files_per_process: 8 # up to 8 test files in one process
      test_shards: 4            # the suite split across 4 jobs
      test_timeout_minutes: 60  # each shard's own limit
```

Both are 1 by default, which runs the suite in one job with one process per file, exactly as before
they existed. They need `jq` on the runner, are for Flutter projects only (`dart test` already runs
every file in one process, and a pure Dart project that sets one is refused) and read the `test`
directory.

**Several files in one process (`test_files_per_process`, from 1 to 64).** The verdict stays the one a
process per file gives:

- A file that fails beside others is run again, alone, at the end of the job, and that result counts.
  When it passes there the job passes, with a warning naming the file and those it shared the process
  with: one of them leaves state behind (a timer, an `HttpOverrides.global`, a static field). Fix it
  where it leaks. The files of a process that could not be loaded run again the same way.
- With more than 20 such files nothing is run again, and the job fails.
- A process that died, or did not run every test it held, fails the job, and nothing is run again:
  a second run must not hide a crash.
- Every report names the test file and the test, as before.

Sharing can hide one thing: a file that relies on something it does not set up (a locale, a mock
handler) and that a file before it did is green beside it, though it would fail alone. Only a failure
has a second run, so nothing reports it.

Who shares a process depends on the paths and on each file's own text, not on how long a file takes or
on how many files there are, so a new test file moves a few files next to it and leaves the rest of the
suite as it was. A file runs alone when sharing would change what it means: its library carries an
annotation (`@Tags`, `@Timeout`, `@TestOn`, `@Skip`, `@Retry`, `@OnPlatform`), it uses
`matchesGoldenFile`, it loads a font (`FontLoader`, `loadFontFromList`), which Flutter cannot unload
again, its `main` is not a plain `void main() {`, or it holds 60 `testWidgets` or more. An annotation is
therefore also how to keep a file alone, and one is needed where a helper loads the font: only the
file's own text is read. Widget tests, plain tests and files that start an `HttpServer` never share with
each other, because the widget test binding is set up for the whole process and answers every HTTP
request in it with 400. Files under different `flutter_test_config.dart` files never share either.

**Memory is what limits the number.** Flutter's test messenger never lets go of a platform message that
nobody answered, and with it of the whole widget tree of that test, so a tester grows with every widget
test it runs. So a process also stops taking files where one more would bring it above 60
`testWidgets`, and a long process starts with short ones beside it. On a sample of a large application,
8 files per process with 2 testers at a time used 40% less processor time and 18% less memory at the
peak than one process per file with 3. With the same number of testers, sharing needs more memory: a
runner short of it takes a smaller number, or fewer testers (`--concurrency=2` in `test_args`).

The run writes its entry files to `test/.dart_test_processes/`, where `flutter_test_config.dart` still
applies. The directory exists only while the tests run: it is removed when they end or are cancelled,
and before the next run when a kill left it. It is hidden from git, and the analyzer and the formatter
skip hidden directories. A test that walks `test/` itself and does not skip them will see it.

**The suite in shards (`test_shards`, from 1 to 16).** Above 1, `tests > test:all` is SKIPPED, and:

| Job | What it does |
|-----|--------------|
| `tests > test:all (shard <i>/<n>)`, one per shard | runs its part of the test files, balanced by size, and uploads the results as the artifact `dart-shard-<i>` |
| `tests > test:all (merged)` | waits for every shard, joins their results, and publishes the test results, the coverage comment and the `test-results` artifact as `tests > test:all` does |

`tests > test:all (merged)` is the verdict. It fails when a shard failed, ran out of time or left
nothing, when a test file was run by no shard or by two, and when the coverage of the whole suite is
below `coverage_minimum`: the floor and `coverage_exclude` apply there, once. When one shard was
stopped, or no runner took it, "Re-run failed jobs" is enough: the merge reads the other shards'
results from the first attempt. They are kept for a day; after that, re-run every job.

**A consumer that opts in renames its checks in the same change**: `tests > test:all (merged)` instead
of `tests > test:all` in the branch's required checks and in `deployment_required_checks`. A required
check left on `tests > test:all` reads the skipped job, which passes whatever the shards found; `gate`
needs no change. Every shard checks out, resolves the packages and waits for a runner again, so a short
suite gains nothing, and as many runners as shards must be free for the full gain.

The covered lines can differ by a few from a run with one process per file, in either direction, and
only on the declarations of `const` constructors: which of those the compiler reports as run depends
on which files were compiled before, and two runs of the same command differ in the same way.

On GitLab CI and Azure DevOps the variable `DART_TEST_FILES_PER_PROCESS` does what the input does, and
so it does for `make test`. The shards are GitHub Actions only, as `yarn.yaml`'s are: a caller of a
reusable workflow cannot add a job to its tests stage. The runner itself takes `DART_TEST_SHARDS`,
`DART_TEST_SHARD` (`1` to `n`, or `merged`) and `DART_TEST_SHARDS_RESULT` on any platform, for a
pipeline that writes those jobs. `make test ONLY=dart-test-shards` holds all of it.

#### CodeQL Fails on Findings, Not on Its Upload (`codeql_upload`)

The `sast:codeql` job fails on every finding the repository's `.codeql-false-positives` does not
list, on GitHub Actions exactly as on GitLab CI, Azure DevOps and `make codeql` -- all four run the
same gate, `global/scripts/tools/codeql/gate.sh`, over the same `security-and-quality` suite, and
the GitHub job reads a project's `codeql-config.yml` as `make codeql` does. The log lists each
remaining finding with the `primaryLocationLineHash` to add to `.codeql-false-positives` once it is
triaged as a false positive.

Uploading the results to code scanning is a separate, best-effort step that runs after the gate --
even when the gate failed -- and can never fail the job:

| `codeql_upload`      | Upload                                       | Use it when                                                    |
|----------------------|----------------------------------------------|----------------------------------------------------------------|
| `always` *(default)* | every run                                    | code scanning is enabled (public repository, or private with GitHub Advanced Security) |
| `failure-only`       | only when the job is failing                 | you want code scanning to show what failed a run, and nothing else |
| `never`              | none                                         | code scanning is unavailable, so an upload could only be refused |

Before, the GitHub job passed whatever CodeQL found: `github/codeql-action/analyze` fails only when
the analysis does, and GitHub acts on findings through code scanning -- so with `codeql_upload:
'never'`, or an upload code scanning refused, nothing read the report at all. GitHub consumers
can now see findings fail a job that used to pass; `make codeql` reports the same ones locally.
`make test ONLY=codeql-gate` holds the contract.

A scan that read no code fails as well: when the report's lines-of-code metric says the database
holds no line of the language's code, the job fails before the gate with `CodeQL extracted no
<language> code`, listing what the extractor reported, instead of passing an analysis of nothing as
clean. On GitLab CI, Azure DevOps and `make codeql` a report without that metric fails too, since
every language they analyse has one. The GitHub Actions job fails only when the metric is there and
says 0: a language without it (`actions`), or a report the analysis did not write, is a warning
annotation. `make test ONLY=codeql-extraction` holds it.

On a pull request the job judges only the change. `github/codeql-action` analyses a pull request
diff-informed, so a dataflow query such as `actions/code-injection` reports only the findings in
lines the pull request changed. A finding in code it never touched passes the pull request and fails
the next push to the default branch: this repository's own scan passed #746 on 8 findings and failed
its merge push on 29.

#### CodeQL and the Go Toolchain

CodeQL's Go analysis builds the module, so the job needs a Go at least as new as the module's `go`
directive. So does the bundle's Go extractor: it refuses a language version newer than the Go it
was built with, and the scan still reports success over the broken types. Every bundle from
`codeql-bundle-v2.26.4` reads `go 1.27`; the pinned one is `CODEQL_BUNDLE_PINNED_VERSION` in
`global/scripts/shared/pinned-versions.sh`, named only there so this page cannot fall behind it.

| Platform       | The Go the Go analysis builds with                                                                  |
|----------------|-----------------------------------------------------------------------------------------------------|
| GitHub Actions | the one `go_version_file` asks for, set up by `actions/setup-go` before CodeQL starts               |
| GitLab CI      | the pinned Go of the `.go` image, which the Go stage's `sast:codeql` runs in; `GOTOOLCHAIN=auto` fetches a newer one the module asks for |
| Azure DevOps   | the pinned Go, installed by `GoTool@0` before CodeQL starts; Go's own default, `GOTOOLCHAIN=auto`, fetches a newer one |
| `make codeql`  | yours                                                                                               |

Before, GitLab CI ran the job in the pipeline's default Alpine image, where CodeQL cannot start
(`java: not found`) and there is no Go, so no Go project was analysed there. Azure DevOps took
whatever Go the agent carried, 1.24 to 1.26 on a Microsoft-hosted one, and on an agent without one
the analysis failed as "succeeded with issues". The other languages are below.

The Go analysis builds only the workspace the repository holds. `go` joins the first `go.work` in or
above the directory it runs in, so a checkout or worktree kept below a directory whose `go.work` did
not list it built nothing, and the scan passed over a database without one line of Go. A workspace
outside the repository is now set aside on every platform -- on GitHub Actions that matters on a
self-hosted runner -- and the build runs with the repository's own `go.work`, or with `GOWORK=off`
when it has none; the log says so. A `go.work` at the repository's root is used as before. One
below it, with none at the root, goes unread under `GOWORK=off`, which the log names in a warning:
scan a checkout that no outside `go.work` reaches to analyse its modules.

Wherever a Makefile exists, CodeQL's Go autobuilder runs `make` with no target before it builds the
module itself, so your default goal runs inside the analysis:
[KI-03](.docs/known-issues.md#ki-03--the-go-autobuild-runs-the-default-goal-of-a-consumer-makefile).

#### CodeQL on GitLab CI and Azure DevOps, Per Language

Until 2026-10-29 GitLab CI analysed nothing: every language's `sast:codeql` ran in the pipeline's
default Alpine image, where the bundle could neither be downloaded nor started
([KI-02](.docs/known-issues.md#ki-02--gitlab-ci-cannot-start-codeql-in-the-default-image)). Each
language's job now runs where its extractor has what it needs, and Azure DevOps hands each one the
toolchain its other jobs set up, so the analysis no longer depends on what the agent happens to carry:

| Language | GitLab CI `sast:codeql` runs in | Azure DevOps sets up first |
|----------|---------------------------------|----------------------------|
| Go | `.go`'s Go image | the pinned Go (`GoTool@0`) |
| Python | the shared default, `python:3.13-slim` | the Python of its other jobs, `PYTHON_VERSION` (3.14 by default; `UsePythonVersion@0`) |
| JavaScript / TypeScript | the shared default, with Node.js installed for TypeScript | Node.js 24, the release `NODE_PINNED_VERSION` names (`UseNode@1`) |
| Java, Gradle | `gradle:8.7.0-jdk21`, the glibc build of `.gradle`'s Gradle and JDK | JDK 25 (`JavaToolInstaller@0`) |
| Java, Maven | `.maven`'s `maven:3.8.8-eclipse-temurin-11` | no Maven template |
| C# | `.sdk`, without building the project | .NET SDK 6.x (`UseDotNet@2`) |

C# is extracted without a build on GitLab CI because its .NET templates build .NET Framework
projects on Windows runners, which CodeQL's Linux autobuilder cannot build. On GitHub Actions a
JavaScript analysis sets up Node.js before CodeQL starts, for a self-hosted runner without one.

#### Usage Example (Go with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  checks: write      # Required for test results
  contents: write    # Required for releases
  packages: write    # Required for container registry

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main'
```

#### Version Build Argument (Go with Docker)

A Dockerfile that compiles its version in — `ARG VERSION=dev`, then
`-ldflags "-X <package>.Version=${VERSION}"` — reports `dev` on every image unless the build passes
the argument. Name the `ARG` with `version_build_arg` and the image delivery passes it:

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main'
    with:
      version_build_arg: 'VERSION'
```

The version is the release `delivery > release` cuts in the run, the tag on a tag build, and the
commit's first 7 characters otherwise. `go-flyio.yaml` takes the same input and hands it to the image
pushed to the registry, which is the image it deploys, so the deployed app reports that version.
With `fly_build_from_source`, Fly.io builds its own image from source and is handed the same value;
both builds resolve it through `global/scripts/shared/build-version.sh`, so a deploy reports one
release wherever it was built. Empty, the default, passes nothing, because the name is the project's to choose: a
project may already use `ARG VERSION` for something else. A malformed name fails the job before
anything is built, and a Dockerfile that declares no such `ARG` gets a warning.
`make test ONLY=build-version` covers it.

#### Usage Example (Repository With No Build)

A documentation, configuration, template or asset repository has no toolchain workflow to call, and
calls `checks-library.yaml`: the rebase and changelog gate on every pull request, then a tag and
GitHub Release when a bump commit lands on `main`, or when its tag is pushed again to recover a
release that was never cut. One file, one job:

```yaml
name: 'default'

on:
  push:
    branches:
      - 'main'
    tags:
      - '*'
  pull_request:
    branches:
      - 'main'
  workflow_dispatch:

permissions:
  contents: 'write' # delivery-release

jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/checks-library.yaml@main'
```

#### Usage Example (Claude Review and Claude Mention)

`reusable-claude-review.yaml` posts an automated review on pull requests — not on drafts, forks
or automation branches; `reusable-claude-mention.yaml` answers `@claude` mentions in issues, PR
comments, and reviews — on a fork's pull request only when the caller opts in.
The `reusable-` prefix marks the definition; the file you add to your own repository is the
caller below, named without it. Both read the
`CLAUDE_CODE_OAUTH_TOKEN` secret, set either on the repository or on the organization; without it,
neither starts Claude, and the job passes with a warning saying so. Under a green check nobody
reads that warning, so a repository where Claude is meant to run sets `require_token: true` under
`with:`: an empty or missing token then fails the job. A usage limit passes either way, and a token
that Claude refuses, because it is wrong, revoked or expired, fails either way.

Pass the secret explicitly rather than with `secrets: inherit` — Semgrep's
`yaml.github-actions.security.secrets-inherit` rule fails `make sast` on the inherited form.

The caller's `permissions:` is a **ceiling** for the workflow it calls, so it must grant at
least what the definition declares — `id-token: write` included. The model is pinned with the
`ANTHROPIC_MODEL` environment variable rather than `--model`, because `parse-sdk-options.ts`
resolves `model: options.model || modelFromClaudeArgs` — the variable wins, and setting it
leaves `claude_args` free to be only about tools. Without it the CLI default applies, which in
CI resolves to Claude Sonnet, not Opus. The reasoning effort is pinned the same way, with
`CLAUDE_CODE_EFFORT_LEVEL: 'high'` in both workflows: Claude Code otherwise runs Opus 5.5 at
`medium`, and the variable outranks `--effort` and every settings file.

**The review workflow runs one job covering three dimensions** — correctness, security, and
software design — in a single prompt, posting **one comment per pull request** that every
later push updates in place (`use_sticky_comment`, safe precisely because there is a single
job). The consumer-visible check is `claude-review / claude-review`. The shape — tag mode, a
prose prompt, an explicit tool allowlist, no plugin, no subagent fan-out — is deliberate and
evidence-based: the plugin/agent-mode alternative loses roughly a third of its runs to a known
upstream session-lifecycle bug and fails silently, and an earlier three-job layout tripled the
comment volume. The full forensics, upstream issue links, and every operational fact about the
allowlist live in [`.docs/claude-review.md`](.docs/claude-review.md); read it before changing
the workflow. The design is modelled on
[OneRedOak/claude-code-workflows](https://github.com/OneRedOak/claude-code-workflows). The
prompt keeps the disciplines the debugging proved out: the 4-agent pipeline plus security and
design passes run sequentially in-session, the ≥80 confidence filter applied to every finding
from every pass with dropped candidates listed, a posted comment on every run, and re-runs
that verify previous findings instead of hunting new ones.

**Neither workflow builds, compiles, installs or tests anything, on purpose.** Your pipeline
already does that on the same commit, and it reports on the same pull request. The action's own
prompt template says the opposite — it tells the model to install dependencies and run build
commands, and to explain in its comment when a linter or test suite was denied so the allowlist
can be widened — which is how a review came to end with a *"Note on verification: `go build
./...` and `go vet` were denied by the tool permissions in this run"*. Both prompts now state the
tool surface they actually have, name the toolchains they exclude (`go`, `node`, `npm`, `yarn`,
`pnpm`, `python`, `pip`, `pdm`, `mvn`, `gradle`, `dart`, `flutter`, `dotnet`, `composer`,
`bundle`, `terraform`, `terragrunt`, `docker`, `make`), and override that instruction: no setup or
build step is planned, a denied command is not retried or mentioned, and no verification caveat is
written. The review adds the rule that makes it consistent — a finding that could only be
established by running something is dropped with its score rather than posted with a disclaimer.
`make test ONLY=workflow-composition` keeps each prompt in step with the tools its job grants.

**A run that Claude had no room for passes; every other failure fails.** When the account reaches
a usage or rate limit — the weekly limit, the organization's monthly spend limit, any HTTP 429 —
or has no credit left, the action fails, though nothing in the change could make it succeed. Both
workflows read why from the action's execution file: those two reasons, and an empty token, pass
the job with a warning naming the reason, so the pull request is neither blocked nor reported as
failing. Every other failure still fails the job, an overloaded API included, since the CLI reports
it as the same `server_error` as any other 5xx. Of the 125 failed reviews of this repository whose
logs are still kept, 115 were usage limits; the other 10 were a real defect — a pinned CLI that did
not support the model — and a run like them still fails. The action's own tracking comment still says
"Claude encountered an error", linking the run whose warning says why. The rule, and the evidence
for it, are in [`.docs/claude-review.md`](.docs/claude-review.md) ("A run the account had no room
for passes"); `make test ONLY=claude-known-failures` holds it.

**The review skips the pull requests automation opens.** A `chore/bump-*` or `bump/*` release
pull request moves a version number and folds the pending changelog fragments into
`CHANGELOG.md`; a `chore/autoupdate-*` pull request carries a dependency bump, and a `dependabot/*`
pull request carries the same for the action pins autoupdate will not touch. All four are
generated wholesale by a tool and merged unread, so reviewing one spends a full-diff Claude run
on a diff nobody reads back. The job's `if:` skips them, and the prefixes are the ones
`basic-checks` already exempts from the changelog rule — the two bump shapes are literal, and
`dependabot/` is literal too, and only
the autoupdate prefix is the optional `autoupdate_branch_prefix` input (`chore/autoupdate-` by
default, the counterpart of `AUTOUPDATE_BRANCH_PREFIX`), so one repository does not have to
teach two jobs two names for the same automation. Emptying that input gives up the autoupdate
exemption only — the two bump shapes are still skipped. Drafts and pull requests from forks are
skipped too, so `claude-review / claude-review` legitimately reports as skipped, rather than as
a completed review, on a whole class of pull requests. The weekly documentation refresh
(`chore/config-and-docs-refresh`) is reviewed, although `basic-checks` exempts it too: a model
wrote it, and the review checks it against the code.

**If you also run Copilot's automatic code review, it cannot be given the same guard.** Its
ruleset rule takes only `review_draft_pull_requests` and `review_on_push`, and a ruleset's branch
condition targets the *base* branch, so the feature has no head-branch, author or path filter —
and neither does the account-wide "Automatic Copilot code review" setting. Nor is a bot identity
a way out: GitHub documents an Actions- or bot-opened pull request as reviewed like any other,
with the usage billed to whoever triggered the workflow or to a designated billing owner. The
only way to exclude automation pull requests is to turn the automatic review off and request it
per pull request instead — `gh pr edit <number> --add-reviewer @copilot`, or the REST equivalent
requesting `copilot-pull-request-reviewer[bot]`.

**`id-token: write` is required.** Unless a `github_token` is passed explicitly, the action's
`setupGitHubToken()` always requests a GitHub OIDC token and exchanges it for a GitHub App
token, which is how it posts reviews and comments. That is GitHub authentication and is
separate from `claude_code_oauth_token`, which authenticates to Anthropic. Removing the scope
fails every run with `Could not fetch an OIDC token`.

Both take an optional `runs_on` — a JSON array of runner labels, `'["ubuntu-latest"]'` by
default — for moving the pair onto self-hosted runners. Two things are worth knowing before
using it.

**A bare self-hosted host needs provisioning, and not the part most people reach for first.**
The Actions runner ships its own Node and runs every JavaScript action with it, self-hosted
included, so host Node is not the gap. What `anthropics/claude-code-action` shells out to is:
`bash` (every step of that composite declares it), `unzip` (the Bun install unpacks through
`@actions/tool-cache`, which resolves it and throws when it is absent), `git`, a writable
`$HOME` (Bun lands in `$HOME/.bun/bin`), and egress to `github.com`, `registry.npmjs.org`,
`api.github.com` and `api.anthropic.com`; the mention responder's fork check also needs `gh`. A
missing one does not fail at job selection — it fails minutes in, inside the action, with an
error that never names the runner (a missing `gh` instead fails the fork check on every pull
request). `jq` is needed only after a failed run, by the step that reads why it failed: without
it, every failure stays red, a usage limit included.

**Neither workflow runs for a fork's pull request by default.** `reusable-claude-review.yaml`
runs only for pull requests opened from the repository itself, and `reusable-claude-mention.yaml`
refuses a fork's pull request too unless the caller passes `allow_fork_pull_requests: true`. An
outside contributor cannot start the mention job — its `if:` admits only an OWNER, MEMBER or
COLLABORATOR, reading the association of whoever wrote the text that matched, and the action
independently re-checks the actor's write permission — but a maintainer's `@claude` on a fork's
pull request would run holding `contents: write` and this repository's secrets, with the fork's
branch checked out by the action inside its own step, after every step a workflow can add. The
action then restores a fixed `SENSITIVE_PATHS` list from the base branch — `.claude`,
`.mcp.json`, `.claude.json`, `.gitmodules`, `.ripgreprc`, `CLAUDE.md`, `CLAUDE.local.md`,
`.husky` — and nothing else. `AGENTS.md` is not in it, and in the `AGENTS.md` layout the restored
`CLAUDE.md` is the one line `@AGENTS.md`, which Claude Code resolves against the working tree:
the fork's `AGENTS.md` would become the instructions Claude follows. Nested `CLAUDE.md` files
come from the pull request too, and Claude Code loads a root `AGENTS.md` on its own wherever the
base branch has no `CLAUDE.md`. The action takes no list of extra paths
([anthropics/claude-code-action#1696](https://github.com/anthropics/claude-code-action/issues/1696)),
so the responder asks the API whether the pull request is cross-repository before anything of
the fork's reaches the runner, and replies on it instead of starting Claude.
`allow_fork_pull_requests: true` gives fork answers back to a repository that accepts that
exposure — and the fork's code then sits on the runner, which a hosted runner discards with the VM
and a persistent self-hosted one does not. One consequence holds for every pull request, your own
included: only the **root** `CLAUDE.md` is read from the base branch, so a pull request that edits
`AGENTS.md` or a nested `CLAUDE.md` is reviewed, and answered, under the instructions it changes.

**The mention responder's caller must stay on the five events below.** It passes
`track_progress: true`, which is what keeps it in tag mode now that it carries a prompt (a prompt
alone would select agent mode and replace the template that answers the `@claude`). The action
validates that input against `pull_request`, `issues`, `issue_comment`,
`pull_request_review_comment` and `pull_request_review` and **throws** on any other event, so
wiring it to something else fails the run by name rather than quietly not answering.

`.github/workflows/claude-review.yaml`:

```yaml
name: 'Claude Review'

on:
  pull_request:
    types: ['opened', 'synchronize', 'ready_for_review', 'reopened']

jobs:
  claude-review:
    uses: 'rios0rios0/pipelines/.github/workflows/reusable-claude-review.yaml@main'
    # Read the two paragraphs above before uncommenting: a bare self-hosted host
    # needs provisioning, and it fails inside the action rather than at selection.
    # with:
    #   runs_on: '["self-hosted"]'
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
    permissions:
      contents: 'read'
      pull-requests: 'write'
      issues: 'write'
      id-token: 'write'
```

`.github/workflows/claude-mention.yaml`:

```yaml
name: 'Claude Mention'

on:
  issue_comment:
    types: ['created']
  pull_request_review_comment:
    types: ['created']
  issues:
    types: ['opened', 'assigned']
  pull_request_review:
    types: ['submitted']

jobs:
  claude-mention:
    uses: 'rios0rios0/pipelines/.github/workflows/reusable-claude-mention.yaml@main'
    # Read the two paragraphs above before uncommenting: this one also puts a
    # fork's checked-out branch on whatever host you name here.
    # with:
    #   runs_on: '["self-hosted"]'
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
    permissions:
      contents: 'write'
      pull-requests: 'write'
      issues: 'write'
      id-token: 'write'
      actions: 'read'
```

#### Usage Example (Python/PDM with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: 'write'
  contents: 'write'
  packages: 'write'

jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/pdm-docker.yaml@main'
```

#### Usage Example (Java with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/gradle-docker.yaml@main'
```

#### Usage Example (JavaScript/Yarn with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write
  pull-requests: write
  checks: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/yarn-docker.yaml@main'
```

#### Usage Example (.NET with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/dotnet-docker.yaml@main'
```

#### Usage Example (JavaScript/npm with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write
  pull-requests: write
  checks: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/npm-docker.yaml@main'
```

#### Usage Example (Flutter with Artifact Delivery)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ 'main' ]
    tags: [ '*' ]
  pull_request:
    branches: [ 'main' ]

permissions:
  contents: 'write'
  checks: 'write' # the Test Results check run on every run
  pull-requests: 'write' # the coverage comment on every pull request
  # No `security-events: write` is needed: that permission exists for CodeQL,
  # which has no Dart extractor and is not part of the Dart pipeline.

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/flutter-artifacts.yaml@main'
    with:
      flutter_version: '3.47.0'   # omit to track the current stable release
```

#### Usage Example (Dart Package to pub.dev)

```yaml
jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/dart-library.yaml@main'
    secrets:
      PUB_TOKEN: ${{ secrets.PUB_TOKEN }}   # only used by the tag-triggered publish job
```

The toolchain is detected from `pubspec.yaml`, so the same workflows serve a
Flutter app and a pure Dart package. See
[.docs/examples/github-flutter-artifacts](.docs/examples/github-flutter-artifacts)
for a complete project.

**Compiling the project.** `tests > test:build` runs beside `test:all` -- same stage, same
`needs:` -- and compiles through `global/scripts/languages/dart/build/run.sh` in `--debug` mode.
It covers what neither of its neighbours can: `quality:analyze` resolves and type-checks but never
runs a compiler back end, and `test:all` runs the suite on the Dart VM and never reaches dart2js,
dart2wasm or the AOT compiler -- so a const evaluation failure, a deferred-loading mistake, a
tree-shaking error on a non-constant icon or a plugin with no implementation for the target passes
both and fails at release time.

This job closes a PLATFORM GAP rather than adding a new idea: `test:build` has shipped in the
GitLab and Azure DevOps Dart templates all along, and GitHub Actions was the one platform of the
three without it -- so a consumer migrating from GitLab silently lost its compile check. It calls
the same runner with the same defaults. `test_build_targets` is the GitHub spelling of
`DART_TEST_BUILD_TARGETS` (empty auto-detects: `apk` for a Flutter app, `exe` for a package with
`bin/`, nothing at all for a library), `test_build_mode` of `DART_BUILD_MODE`, and
`test_build_command` of the new `DART_TEST_BUILD_COMMAND` -- the escape hatch, on all three
platforms, for a build that is a command rather than a target: flags derived from an environment,
a generated file written beside the bundle, an artifact assertion that runs against what was just
built. Set `test_build_node_version` when that command needs Node.js. The `40-delivery` stage goes
on building the real release artifact; this is a check.

**A bounded test run.** `tests > test:all` is cancelled, and fails, after `test_timeout_minutes`
(60 by default), because `flutter test --machine` prints nothing until it ends and a stuck suite
would otherwise hold its runner for GitHub's six hours. Every workflow composed on `dart.yaml`
forwards the input, so a consumer with a larger suite widens it there. A suite that is slow rather than
stuck can be made quicker instead: see "Running a Large Flutter Suite Faster".

**A credential for `test_build_command`.** A check that has to read something the job's
`GITHUB_TOKEN` cannot reach, such as another private repository, takes the optional secret
`test_build_token`, named explicitly in the caller's `secrets:` block (`inherit` does not cross
organizations). It reaches the step that runs `test_build_command` alone, as `TEST_BUILD_TOKEN`,
masked by the runner like any secret; the job keeps `permissions: contents: read`, and a caller
that passes nothing gets an empty variable. Every workflow composed on `dart.yaml` forwards it.
GitLab CI and Azure DevOps need no equivalent: a masked CI/CD or pipeline variable already reaches
`DART_TEST_BUILD_COMMAND`.

**Coverage on a pull request.** `management > report:results` posts one sticky comment per pull request --
the totals table, the floor it was judged against and the coverage of every source file the change
touches -- updated in place on every push, and writes the same table to the job summary of every
run. It is the parity the JavaScript pipelines carry through `vitest-coverage-report-action`. Dart
emits LCOV only, so the runner's own `lcov-to-markdown.sh` renders it from the very parse the
`coverage_minimum` gate evaluates, which is what keeps the comment and the gate agreeing to the
decimal and keeps whatever `coverage_exclude` drops out of both. The caller grants
`pull-requests: write`, as above; without it, or on a pull request from a fork (whose token is
read-only whatever the caller grants), the posting step is a warning rather than a failure and the
table still lands in the job summary. GitLab CI and Azure DevOps need nothing of the kind: their
merge-request widget and Code Coverage tab read the Cobertura report the same runner writes.

**Test results on the Checks tab.** That job also publishes the suite as a `Test Results` check
run -- every test listed, every failure annotated at the line its stack trace names, on pushes
and pull requests alike -- which is what `go.yaml` and `yarn.yaml` have published through
`dorny/test-reporter` all along. `tests > test:all` hands over the runner's `test-results.json`, which is read through the action's
Dart or Flutter parser (`dart-json` or `flutter-json`, picked by the toolchain the test action
resolves and publishes as its `toolchain` output) rather than the JUnit through its experimental
`java-junit` one, because `tojunit` records each suite's class name as the runner's absolute path
with the separators turned into dots, which that parser can neither read as a file nor show as a
name. The two stream parsers are not interchangeable either: only the Flutter one reads a Flutter
failure's real message out of the `print` events and matches its `#0 ... (file:line:col)` frames,
so under the Dart one every Flutter failure would read `Test failed. See exception logs above.`
and be annotated at the `testWidgets(` line. The file is the
package:test event stream with pub's progress lines and flutter_tools' array-shaped events
removed, since `flutter test --machine` shares stdout with both and the parser fails the whole
report on the first line it cannot parse. The caller grants `checks: write`; without it, or on a
pull request from a fork, the step is a warning and the JUnit is still in the `test-results`
artifact.

#### Usage Example (Java/Maven with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/maven-docker.yaml@main'
```

#### Usage Example (PHP with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  contents: write
  packages: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/composer-docker.yaml@main'
```

#### Usage Example (Ruby with Docker)

```yaml
name: 'CI/CD Pipeline'

on:
  push:
    branches: [ main ]
    tags: [ '*' ]
  pull_request:
    branches: [ main ]

permissions:
  security-events: write
  contents: write
  packages: write

jobs:
  pipeline:
    uses: 'rios0rios0/pipelines/.github/workflows/bundler-docker.yaml@main'
    # with:
    #   working_directory: 'api'   # when the Gemfile is not at the repository root
```

![GitHub Actions Example](.docs/github-golang.png)

### GitLab CI

GitLab CI templates use remote includes and are organized by language in the `gitlab/` directory.

#### Available Templates

| Language        | Template             | Purpose                    |
|-----------------|----------------------|----------------------------|
| **Go**          | `go-docker.yaml`     | Go with Docker delivery    |
| **Go**          | `go-render.yaml`     | Go, Docker + Render deploy |
| **Go**          | `go-binary.yaml`     | Go binary pipeline         |
| **Go**          | `go-sam.yaml`        | Go with AWS SAM deployment |
| **Java**        | `gradle-docker.yaml` | Gradle with Docker         |
| **Java**        | `maven-docker.yaml`  | Maven with Docker          |
| **Python**      | `pdm-docker.yaml`    | Python PDM with Docker     |
| **JavaScript**  | `yarn-docker.yaml`   | Node.js Yarn with Docker   |
| **JavaScript**  | `yarn-cloudflare.yaml` | Yarn + Cloudflare deploy |
| **JavaScript**  | `npm-cloudflare.yaml` | npm + Cloudflare deploy   |
| **.NET**        | `framework.yaml`     | .NET Framework pipeline    |
| **Dart**        | `dart-docker.yaml`   | Dart with Docker delivery  |
| **Dart**        | `dart-library.yaml`  | Dart package to pub.dev    |
| **Flutter**     | `dart-cloudflare.yaml` | Flutter + Cloudflare deploy |
| **Flutter**     | `flutter-docker.yaml`| Flutter web in a container |
| **Flutter**     | `flutter-artifacts.yaml` | Flutter web + Android  |
| **Terraform**   | `terra.yaml`         | Terraform IaC pipeline     |

#### Usage Example (Go with Docker)

```yaml
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/golang/go-docker.yaml'

# Optional: Override delivery stage for custom Docker build
.delivery:
  script:
    - docker build -t "$REGISTRY_PATH$IMAGE_SUFFIX:$TAG" -f .ci/stages/40-delivery/Dockerfile .
  cache:
    key: 'test:all'
    paths: !reference [ .go, cache, paths ]
    policy: 'pull'
```

#### Usage Example (Python PDM)

```yaml
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/python/pdm-docker.yaml'
```

#### Usage Example (Dart / Flutter)

```yaml
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/dart/flutter-artifacts.yaml'

variables:
  DART_FATAL_INFOS: 'true'        # fail on lints, not only errors and warnings
  DART_COVERAGE_MINIMUM: '80'     # fail below this line coverage
  DART_COVERAGE_EXCLUDE: '*.g.dart *.freezed.dart' # generated sources, out of the total
  ENABLE_ANDROID_DELIVERY: 'true' # needs an Android-SDK-capable runner
```

No runner image with Dart preinstalled is required: the SDK is downloaded from
Google's archive and cached in `$CI_PROJECT_DIR/.sdk`. See
[.docs/examples/gitlab-dart-library](.docs/examples/gitlab-dart-library) for a
complete package pipeline.

#### Usage Example (Terraform -- raw terraform/terragrunt)

```yaml
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/terraform/terra.yaml'
```

#### Usage Example (Terra CLI)

The [terra CLI](https://github.com/rios0rios0/terra) wraps Terraform and Terragrunt with a simplified interface, auto-answering prompts, and parallel execution. The terra pipeline provides code check, security, tests, and management stages. Delivery is intentionally excluded because it is project-specific (plan/apply targets, environments, stack ordering). See examples for all providers in the Azure DevOps section below.

#### Terra Security Stage: Checkov

Every Terra and Terraform pipeline (Azure DevOps, GitLab CI, GitHub Actions) and `make sast` through `terra.mk` or `terraform.mk` runs **Checkov**, the infrastructure-as-code misconfiguration scanner: a public bucket, encryption left off, an IAM statement wider than it needs. The tier had no such scanner since Trivy's removal; Semgrep's Terraform rules and TFLint do not model what a provider's resources expose. It scans Terraform only (`--framework terraform`) and every root below the repository root by default, and writes `build/reports/checkov/checkov.sarif` and `checkov.json`.

**It is advisory until a project opts in.** Every consumer meets the scanner on the same day, so blocking from the start would turn each one with findings red before anyone could triage them. In advisory mode findings are printed, kept in the report and, on GitHub, raised as a warning annotation, and the job passes — as it does when the scan cannot complete. Once a project has fixed its findings or recorded its exceptions, it sets the switch, and from then on findings fail the job:

| Platform       | Make findings fail                                                     | Narrow the scan                                   |
|----------------|------------------------------------------------------------------------|---------------------------------------------------|
| GitHub Actions | `checkov_blocking: true` (input of `terra.yaml`)                       | `checkov_directories: 'stacks modules'`           |
| GitLab CI      | `CHECKOV_BLOCKING: 'true'` (CI/CD variable)                            | `CHECKOV_DIRECTORIES: 'stacks modules'`           |
| Azure DevOps   | `CHECKOV_BLOCKING: 'true'` (pipeline variable); the job keeps the stage's `continueOnError`, so it shows as "succeeded with issues" | `CHECKOV_DIRECTORIES: 'stacks modules'` |
| Locally        | `CHECKOV_BLOCKING = true` in the project's Makefile                    | `CHECKOV_DIRECTORIES = stacks modules`            |

A value other than `true` or `false` fails the job rather than quietly reading as advisory.

**What counts as a finding** — the verdict is read from the JSON report, not from Checkov's exit code:

- a failed check;
- a check skipped without a reason. A deliberate exception is recorded beside the resource, with the reason that justifies it — `#checkov:skip=CKV_AWS_18:access logs are collected centrally (ADR-012)` — and `#checkov:skip=CKV_AWS_18` alone, which Checkov itself accepts as "No comment provided", is a finding;
- a file Checkov could not parse, which it lists and then exits 0 over: an unparsed file was never scanned. Each is listed with where Checkov's HCL parser stopped and, for valid Terraform it is known to reject, the equivalent rewrite: a `?` or `:` that starts a line after a `!` in the condition (end the line before with it instead), a number in scientific notation (write the plain decimal), or `if`/`for` as an unquoted object key (quote it).

Only the `*.tf` files Terraform reads are scanned. Every `*.hcl` file (Terragrunt configuration, `terraform test` files) is skipped, because Checkov would otherwise parse it as Terraform and report syntax Terraform never reads as a finding.

A `.checkov.yaml` at the repository root is passed as Checkov's configuration. Its own `skip-path` entries are kept beside the `*.hcl` skip. Its `skip-check` list is honoured, but Checkov records no reason for those, so prefer the inline skip for anything deliberate.

**The install** follows the lesson of Trivy's compromise: the pinned release's wheel (`CHECKOV_PINNED_VERSION` in `pinned-versions.sh`) is downloaded by name and refused unless its SHA-256 matches the committed digest, then installed binary-only into a virtualenv of its own and run by path. Its dependencies resolve within the ranges the wheel declares, binary-only. The scan runs offline once installed (`--skip-download`, no update lookup). The verdict is read with `jq`, and a `.checkov.yaml` with mikefarah/yq (downloaded at its pinned version when it is not on PATH). On GitLab the job uses the same pinned Python image as `sast:semgrep`; on GitHub and Azure DevOps the agent needs `python3` with its `venv` module, and `jq`. The scripts run no Python of their own but one question to Checkov's HCL parser, a Python library in its virtualenv: where it stopped in a file it could not parse. What Trivy's removal took that this does not restore: SBOM generation stays out of scope.

#### Terra Test Stage

Every Terra pipeline (Azure DevOps, GitLab CI, GitHub Actions) exposes a single unified `test:all` job that delegates to `global/scripts/languages/terraform/test-all/run.sh`, narrowed there to its two heavy tiers (`TERRA_TEST_TIERS: 'terra-test terratest'`) because the structural and validate tiers run as jobs of their own beside it. Locally, `make test` (`terra.mk`) runs every tier through the same script -- the two below, `tests/structural.sh`, and `terraform validate` with `ENABLE_VALIDATE=true` -- and `make test ONLY=structural` runs one. The two heavy tiers:

| Tier         | Inputs                           | Tooling                             | Outputs (under `build/reports/`)                    |
|--------------|----------------------------------|-------------------------------------|-----------------------------------------------------|
| `terra-test` | `modules/*/tests/*.tftest.hcl`, plus root modules under `TERRA_TEST_ROOTS` (opt-in) | `terraform test -junit-xml`         | `terra-tests.xml`, `terra-coverage.{md,json,xml}`, `terra-coverage-generic.xml` |
| `terratest`  | `tests/terratest/*.go`           | `go test ./...` + `go-junit-report` | `junit-terratest.xml`                               |

The runner auto-detects which tiers the consumer actually has, runs only those, merges both JUnit files into `junit-terra-all.xml` for the single-artifact upload contract used by GitLab CI and GitHub Actions, and propagates a non-zero exit from either tier so CI correctly fails. **When neither tier has tests** (e.g., a stack-only repo without `modules/` tests or `tests/terratest/`), the runner emits an empty-but-valid JUnit and exits `0` so the job passes without a bespoke opt-out.

##### Root-Module Tests (`TERRA_TEST_ROOTS`, opt-in)

`terra-test` runs `modules/*/tests/` only, and `test:validate` never runs a test, so a repository whose root modules carry their own `tests/*.tftest.hcl` — e.g. `stacks/example/tests/example.tftest.hcl` — had no runner for them. `TERRA_TEST_ROOTS` adds them: a space-separated list of directories searched, at any depth, for root modules owning a `tests/*.tftest.hcl`, e.g. `stacks`, mirroring `VALIDATE_ROOTS`. It is **empty by default**, so a consumer that does not set it runs and reports exactly what it did before. Each platform sets it the way it already expresses options:

| Platform       | Set it with                                                                                          |
|----------------|------------------------------------------------------------------------------------------------------|
| Azure DevOps   | `TERRA_TEST_ROOTS: 'stacks'` (parameter of `azure-devops/terra/terra.yaml`), or a pipeline variable of that name |
| GitLab CI      | `TERRA_TEST_ROOTS: "stacks"` (CI/CD variable)                                                        |
| GitHub Actions | `terra_test_roots: 'stacks'` (input of `terra.yaml`)                                                 |
| Locally        | `make test TERRA_TEST_ROOTS=stacks`                                                                  |

The Azure DevOps parameter is mapped into the job only when it is non-empty, so a pipeline variable keeps working while the parameter stays at its default — Azure exports a pipeline variable to every step, and an empty `env:` entry would shadow it. GitLab's `test:all` declares no variable of that name for the same reason: a job-level variable outranks one set at the top of the consumer's `.gitlab-ci.yml`. On GitHub Actions it has to be the input, because a called workflow's jobs never see the caller's environment.

**A root's tests must not apply with its real providers, and a root whose tests would is refused.** A `run` block applies unless it sets `command = plan`, and a root module, unlike a reusable module, carries its real provider configuration, so a default `run` would create real infrastructure with whatever credentials the job holds. Initialised `-backend=false`, the only record of it is the test process's in-memory state, so a cancelled job or an evicted runner orphans whatever was created. So every `run` block in a root's test files sets `command = plan`, or the file declares a `mock_provider` (one is taken as covering the file) — the shape `tftest-gen` emits. The runner checks this before it initialises a root: a run block with no `command`, or `command = apply`, in a file with no `mock_provider`, refuses the root. The job log names each file and run block, the root counts as one failed case in its JUnit and in the summary, and the next root still runs. The check reads every file `terraform test` would run there — `*.tftest.hcl` beside the root's `.tf` files as well as in `tests/` — and skips comments, strings, heredocs and nested blocks, so a `command = plan` counts only where Terraform reads it; a `*.tftest.json` is refused outright, since the check reads HCL only. Apply-time suites belong under `tests/e2e/`, which this tier never runs. Module tests (`modules/*/tests/`) are not checked, so their behaviour is unchanged.

Each root is initialised the way the `validate` tier initialises it — `-backend=false`, so its backend is never configured — and **without** the `-upgrade` the module loop uses, so a root's committed `.terraform.lock.hcl` decides its provider versions and is left untouched. `tests/e2e/` and vendored copies (`.terraform/`, `.terragrunt-cache/`) are never taken for a root's tests, and a `modules/<name>` already run by the module loop is not run twice. Each root writes `terra-tests/<path, with / as _>.xml` (e.g. `stacks_example.xml` for the root above), which `terra-tests.xml` and `junit-terra-all.xml` both pick up, and a failing root fails the job. Its cases count toward the test totals but not toward the module breadth figures, which keep meaning "modules tested / modules".

##### Root-Module Validation (`test:validate`, opt-in)

The tiers above **parse**; none of them **resolves** a reference. `terra-test` covers only modules that carry a test file (a root module only when `TERRA_TEST_ROOTS` opts it in), `terratest` reads HCL offline, and `structural` asserts conventions in bash — so a root module can reference a module, variable, resource or output that does not exist and every tier stays green. That defect then fails *every* plan and apply of the root module, for every target, before a single resource is touched:

```
Error: Reference to undeclared module
Error: Reference to undeclared resource
Error: Unsupported argument / Missing required argument
```

The usual way one lands is a rename or a deletion that updates the definition and the obvious call sites but misses one file.

`global/scripts/languages/terraform/validate/run.sh` closes that gap by running `terraform init -backend=false` plus `terraform validate` over every directory under `VALIDATE_ROOTS` (default `stacks`) that holds a `.tf` file, emitting `junit-validate.xml`. `-backend=false` is what makes it a test rather than a deployment step: no backend credentials, no state access, no cloud login. Providers are still downloaded — through a `TF_PLUGIN_CACHE_DIR` shared by every root module **within one run**, so a repo with dozens of them does not re-fetch the same providers per directory — and module sources are still resolved, so **private module sources need their credentials configured first**; the stage's `PRE_STEPS` hook is spliced in for exactly that.

That cache defaults to `build/.terraform-plugin-cache`, inside the checkout, and deliberately **not** to a `$HOME` path. Terraform's plugin cache is not safe for concurrent use, and `$HOME` is what is shared when a machine runs several agents under one service account — two jobs initialising at once then write the same provider binary and fail with `text file busy` and dependency-lock checksum mismatches, neither of which names the cache. Override it only if your jobs cannot overlap.

##### The Provider Mirror

Caching the provider *binary* is only half the round trip. Terraform still runs the registry protocol per directory, and the last leg of it fetches the provider's `SHA256SUMS` and `SHA256SUMS.sig` — from `releases.hashicorp.com` for a HashiCorp-namespace provider, and from that provider's **GitHub release page** for every community one. Those costs are per directory, so they multiply by the number of root modules. A repo with dozens of roots and a handful of community providers therefore asks github.com for the same few checksum files dozens of times inside a single job, from one egress IP, and github.com starts answering `503 Service Unavailable`.

`global/scripts/shared/terraform-provider-mirror.sh` removes those requests instead of retrying them. A Terraform `filesystem_mirror` is an installation *method*: when one can satisfy a provider, no registry query and no checksum fetch happens at all. Its on-disk layout for an unpacked provider — `<host>/<namespace>/<name>/<version>/<os>_<arch>/` — is byte-for-byte the layout `TF_PLUGIN_CACHE_DIR` and Terragrunt's provider cache already write, so the stores this machine has been filling for months are already valid mirrors and nothing is repacked or re-downloaded. Measured with `TF_LOG=DEBUG` on a root module declaring three providers, one of them community-hosted — outbound requests per `terraform init`:

| Setup                              | registry.terraform.io | releases.hashicorp.com | github.com |
|------------------------------------|-----------------------|------------------------|------------|
| warm plugin cache, no lock file    | 7                     | 4                      | 2          |
| lock file, no plugin cache         | 7                     | 4                      | 2          |
| lock file **and** warm plugin cache| 4                     | 0                      | 0          |
| `filesystem_mirror`                | 0                     | 0                      | 0          |

Stores are searched in this order, and each one that exists contributes a mirror: `TF_PROVIDER_MIRROR_DIR` (explicit override), `TERRA_PROVIDER_CACHE_DIR`, the terra CLI's `~/.cache/terra/providers`, then the tier's own `TF_PLUGIN_CACHE_DIR`. That last entry is what makes a cold machine converge inside a single run — the fallback writes there, so only the first directory needing a given provider version pays for it.

The fallback is per directory and automatic: anything the mirror cannot serve is initialised again with the registry added as a second source, with the same flags and the same output, wrapped in the bounded retry (`TF_INIT_MAX_ATTEMPTS`, default `6`; `TF_INIT_RETRY_DELAY`, default `15`, the waits growing as 15, 30, 45 s and on). All of a run's waits share one budget, `TF_INIT_RETRY_BUDGET` (default `300` seconds): the first directories to fail get the patience a resolver or registry outage needs, and once it is spent the rest fail after a single attempt, so a failure every directory shares cannot stretch a run past its time limit.

The plugin cache is listed as a store for the **primary** attempt only. That attempt runs with `TF_PLUGIN_CACHE_DIR` unset, so the cache is purely a read source there — which is what lets a cold machine converge, since the fallback's downloads land in it and the next directory finds them locally. The fallback keeps the variable in force and therefore must not list the cache: a directory may be an active cache **or** a mirror source in one `init`, never both. Listing it as both makes Terraform refuse (`cannot install existing provider directory … to itself`); listing two different directories while the cache is active makes it write a symlink into the cache that a later direct install cannot overwrite.

Two configurations do that, and the difference between them is the whole design. The **primary** pairs the mirror with `direct { exclude = ["registry.terraform.io/*/*"] }`, making the mirror the only permitted method — that is what reaches zero outbound requests, but it is all-or-nothing, since one unsatisfiable provider fails the whole `init`. The **fallback** pairs the same mirror with an unrestricted `direct {}`. Measured, because the intuition is wrong in both directions: an unrestricted `direct` *does* re-enable the registry version query for every provider, but it does *not* re-fetch the github checksums for providers the mirror can serve — those still install from the mirror `(unauthenticated)`, and only the genuine misses are downloaded. Registry queries are the cheap half and have never been the failing half; the github checksum fetches are what gets throttled, and the fallback minimises those rather than the total. A machine with no local store therefore behaves exactly as it did before. Two other guards are worth knowing: a consumer that has already set `TF_CLI_CONFIG_FILE` is never overridden — Terraform takes one config file and two `provider_installation` blocks cannot be merged — and a directory that already has a `.terraform.lock.hcl` is initialised `-lockfile=readonly`, because an unpacked mirror can only produce `h1:` hashes and an unguarded run would strip the `zh:` hashes from a complete lock file. Set `TF_PROVIDER_MIRROR=off` to disable the whole thing.

Note one deliberate consequence in the `terra-test` tier, which inits its modules with `-upgrade` (roots under `TERRA_TEST_ROOTS` are initialised without it): with a warm mirror, `-upgrade` resolves to the newest version *present in the mirror* rather than the newest published. The modules there are exercised with `mock_provider` against ephemeral state, so that trade buys determinism at no real cost — but a scheduled build that wants true upstream resolution should set `TF_PROVIDER_MIRROR=off`.

It is **opt-in** rather than on by default, because unlike its siblings it needs the network and possibly credentials, and because it surfaces pre-existing reference errors — which is the point, but is a consumer's decision to take rather than something to impose on their next build. Each platform opts in the way it already expresses options, and the pre-script hook each already has for private modules is reused rather than adding a second one:

| Platform       | Opt in with                          | Override the roots            | Credentials for private modules |
|----------------|--------------------------------------|-------------------------------|---------------------------------|
| Azure DevOps   | `ENABLE_VALIDATE: true` (parameter)  | `VALIDATE_ROOTS` (parameter)  | `PRE_STEPS`                     |
| GitLab CI      | `ENABLE_VALIDATE: "true"` (variable) | `VALIDATE_ROOTS` (variable)   | `VALIDATE_PRE_SCRIPT`           |
| GitHub Actions | `enable_validate: true` (input)      | `validate_roots` (input)      | `pre_script`                    |

Locally: `ENABLE_VALIDATE=true make test`, or `make test ONLY=validate` for this tier alone. Vendored copies under `.terraform/` are excluded, and the runner no-ops with a valid empty report when the roots are absent.

##### Coverage to SonarQube (`DOWNLOAD_COVERAGE_ARTIFACT`, opt-in, Azure DevOps only)

Stages run as separate jobs with separate workspaces, so what the `terra-test` tier writes under `build/reports/` never reaches the `35-management` (SonarQube) stage on its own — a pipeline artifact is the only channel into that job. The Azure DevOps terra pipeline exposes that channel as three parameters, forwarded from `azure-devops/terra/terra.yaml` through `stages/35-management/terra.yaml` into the shared Sonar job:

| Parameter                       | Default                     | What it controls                                               |
|---------------------------------|-----------------------------|----------------------------------------------------------------|
| `DOWNLOAD_COVERAGE_ARTIFACT`    | `false`                     | Whether the artifact is downloaded before `sonar-scanner` runs |
| `COVERAGE_ARTIFACT_NAME`        | `coverage`                  | Which pipeline artifact to download                            |
| `COVERAGE_ARTIFACT_TARGET_PATH` | `$(Build.SourcesDirectory)` | Where it is unpacked, to match the report path Sonar is told   |

The default is **off**, because a plain Terraform project publishes no coverage artifact and the download would emit `##[error]Artifact coverage was not found` and turn the job yellow. That is exactly what the stage did before these parameters existed, so **nothing changes for an existing consumer and none has to pass anything**. A repository that does produce coverage — published from an earlier stage, e.g. through `PRE_STEPS`, which is spliced into `30-tests` and therefore runs before `35-management` — opts in:

```yaml
extends:
  template: 'azure-devops/terra/terra.yaml@pipelines'
  parameters:
    DOWNLOAD_COVERAGE_ARTIFACT: true
    COVERAGE_ARTIFACT_NAME: 'terra-coverage'
    COVERAGE_ARTIFACT_TARGET_PATH: "$(Build.SourcesDirectory)/build/reports"
```

**The artifact carries `terra-coverage-generic.xml` at its root**, because the test stage publishes the *contents* of `build/reports/` (`targetPath: '$(REPORT_PATH)'`). Unpacking it into `$(Build.SourcesDirectory)/build/reports`, as the example does, therefore puts the file back at `build/reports/terra-coverage-generic.xml` -- which is where `find_terra_report` looks, and the only file it detects. The Cobertura `terra-coverage.xml` beside it is deliberately ignored, because its "lines" are modules rather than lines and importing it would publish a false green.

**Re-running the tests publishes under another name.** Azure DevOps takes an artifact name once per run, so a second passing attempt publishes `<COVERAGE_ARTIFACT_NAME>-attempt-<n>`, and this job reads the newest one. A job of your own that downloads `terra-coverage` by name keeps getting the first passing attempt's, and the run shows a warning. An attempt that failed leaves its reports as `terra-coverage-failed-attempt-<n>`.

Get the target path wrong and nothing says so: the download succeeds, the scan runs, and Terraform coverage is simply absent.

This is an **Azure DevOps parameter set only**. The GitLab CI and GitHub Actions terra pipelines have no equivalent, and the sibling raw-Terraform pipeline (`azure-devops/terraform/`) still pins the download off.

##### Agent Pool for the Shared Stages (`POOL`, opt-in)

No stage that `azure-devops/terra/terra.yaml` emits declares a pool, so every job runs on the pool the pipeline names. That stops being the right default once the pipeline's pool is chosen for its delivery: a small self-hosted pool whose network access only a plan or an apply needs then spends its few agents on formatting checks, SAST, the test tiers, the Sonar scan and the release job, none of which needs that access. `POOL` sends them elsewhere. It is a `pool` mapping, forwarded to every stage the template emits (`code_check`, `security`, `tests`, `management` and `release`), while the consumer's own delivery stage keeps the pipeline's pool:

| Parameter | Type     | Default | What it controls                                                  |
|-----------|----------|---------|-------------------------------------------------------------------|
| `POOL`    | `object` | `{}`    | The pool every stage of the template runs on; `{}` declares none |

The default declares no pool at all, so **a consumer that does not pass it compiles exactly the pipeline it compiled before**. Spell out every key the pool needs (a hosted image takes its pool `name` and its `vmImage`) instead of counting on the pipeline's pool to supply one. The parameter is expanded when the pipeline compiles, so a literal or a template expression can choose the pool, and a variable that a step sets cannot:

```yaml
pool:
  name: 'delivery-agents' # the self-hosted pool the delivery needs

stages:
  - template: 'azure-devops/terra/terra.yaml@pipelines'
    parameters:
      POOL:
        name: 'checks-agents' # any other pool
  - template: '.ci/stages/40-delivery/terra.yaml' # keeps the pipeline's pool
```

A pipeline that picks its own pool per run, a hosted pool for a pull request and the self-hosted pool otherwise, say, passes the parameter under the same compile-time condition, so the runs that are hosted already pass nothing and compile as they did:

```yaml
    parameters:
      ${{ if ne(variables['Build.Reason'], 'PullRequest') }}:
        POOL:
          name: 'checks-agents'
```

`.github/tests/test-terra-pipeline.sh` holds the chain: the entry point forwards `POOL` to every stage template, each stage sets its pool from it only when one was passed, and no job those stages run declares a pool of its own, which would win over the stage's. Only this template takes it; the GitLab CI and GitHub Actions terra pipelines have no equivalent.

#### Required GitLab Variables

Configure these in your GitLab project settings:

| Variable          | Description                    | Required For    |
|-------------------|--------------------------------|-----------------|
| `SONAR_HOST_URL`  | SonarQube server URL           | Code quality    |
| `SONAR_TOKEN`     | SonarQube authentication token | Code quality    |
| `DOCKER_REGISTRY` | Container registry URL         | Docker delivery |
| `DOCKER_USERNAME` | Registry username              | Docker delivery |
| `DOCKER_PASSWORD` | Registry password              | Docker delivery |

![GitLab CI Example](.docs/gitlab-java.png)

### Azure DevOps

Azure DevOps templates are located in the `azure-devops/` directory and use template references.

#### Available Templates

| Language        | Template               | Purpose                           |
|-----------------|------------------------|-----------------------------------|
| **Go**          | `go-docker.yaml`       | Go with Docker delivery           |
| **Go**          | `go-arm.yaml`          | Go with Azure ARM deployment      |
| **Go**          | `go-function-arm.yaml` | Go Azure Functions                |
| **Go**          | `go-lambda.yaml`       | Go AWS Lambda deployment (ZIP)    |
| **Go**          | `go-lambda-sam.yaml`   | Go AWS Lambda deployment (SAM)    |
| **Java**        | `kotlin-gradle.yaml`   | Kotlin/Gradle with Docker         |
| **Python**      | `pdm-docker.yaml`      | Python PDM with Docker            |
| **JavaScript**  | `yarn-docker.yaml`     | Node.js Yarn with Docker          |
| **JavaScript**  | `yarn-library.yaml`    | Yarn library to an npm registry   |
| **.NET**        | `core.yaml`            | .NET Core pipeline                |
| **Dart**        | `dart/dart-docker.yaml`  | Dart with Docker delivery       |
| **Dart**        | `dart/dart-library.yaml` | Dart package to pub.dev         |
| **Flutter**     | `dart/flutter-docker.yaml` | Flutter web in a container    |
| **Flutter**     | `dart/flutter-artifacts.yaml` | Flutter web + Android      |
| **Terraform**   | `terra.yaml`           | Infrastructure as Code pipeline   |
| **Terra CLI**   | `terra/terra.yaml`     | Terra CLI wrapper pipeline        |
| **Argo CD**     | `argocd/argocd.yaml`   | GitOps repository of Helm charts  |

#### Usage Example (Go with Docker)

```yaml
trigger:
  branches:
    include: [ main ]
  tags:
    include: [ '*' ]

pool:
  vmImage: 'ubuntu-latest'

variables:
  - ${{ if startsWith(variables['Build.SourceBranch'], 'refs/tags/') }}:
      - group: 'production-variables'
  - ${{ else }}:
      - group: 'development-variables'

resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      endpoint: 'YOUR_GITHUB_SERVICE_CONNECTION'  # Configure this

stages:
  - template: 'azure-devops/golang/go-docker.yaml@pipelines'
```

#### Usage Example (Python PDM with Docker)

With the `trigger`, `pool`, `variables` and `resources` of the Go example above:

```yaml
stages:
  - template: 'azure-devops/python/pdm-docker.yaml@pipelines'
    parameters:
      PYTHON_VERSION: '3.15'  # Optional: the default is '3.14'
```

`PYTHON_VERSION` is the Python of every job that sets one up: the code check, `sca:safety` and the
CodeQL analysis, the tests and the Dependency-Track report. Set it to the Python your image ships, so
the interpreter you release is the one your pipeline tested. The delivery stage builds your own
`.ci/stages/40-delivery/app.Dockerfile`, whose base image decides the Python inside it; the parameter
does not change that. The `.venv` cache is keyed on the Python as well, so a move to another one
never restores a virtualenv the old one made.

#### Usage Example (Yarn Library)

With the `trigger`, `pool`, `variables` and `resources` of the Go example above:

```yaml
stages:
  - template: 'azure-devops/javascript/yarn-library.yaml@pipelines'
    parameters:
      NPM_SCOPE: 'your-scope'  # Optional: a private npm scope, without the `@`
      TEST_SHARDS: 2           # Optional: the default is 1
```

The code check, the security scans and the tests run together. A bump that passes all three on `main` is
tagged, and the build of that tag publishes the package.

The project uses Yarn 2 or newer, names its version in `packageManager`, and defines these scripts:

| Script          | Run by                    | What it does                                                         |
|-----------------|---------------------------|----------------------------------------------------------------------|
| `lint`          | `style:eslint`            | lints the sources                                                    |
| `test:coverage` | `test:all`, `test:shard`  | writes `junit.xml`, `coverage/lcov.info` and `coverage/cobertura-coverage.xml` |
| `pack:check`    | `test:package`, `publish:prod` | builds the library and checks what publishing it would ship     |
| `e2e`           | `test:e2e`, when turned on | runs `playwright test`                                              |
| `sonar`         | `report:sonarqube`        | runs the SonarQube scanner                                           |
| `sbom`          | `report:dependency-track` | writes the CycloneDX BOM to `build/reports/bom.json`                 |

A library whose screens are tested in a browser turns `test:e2e` on, which is off by default:

```yaml
      ENABLE_E2E_TESTS: true
      E2E_RUNNER: 'playwright'
      ENABLE_E2E_GATE: true  # Optional: a failing test keeps a bump from being tagged
```

`E2E_SHARDS` and `E2E_VM_IMAGE` are there too. The next section says what each option does and where the
job reads its reports.

`publish:prod` publishes with `yarn npm publish` only when all of this holds, since a published version
cannot be replaced:

- the tag is a version, `X.Y.Z` with an optional fourth segment, and is the `version` in `package.json`.
  A tag that is no version is skipped;
- the tagged commit is on `main`, where the tests ran;
- `package.json` does not say `"private": true`. A template repository says so, and only the projects
  made from it publish;
- with `NPM_SCOPE`, `package.json` names the registry in `publishConfig.registry`. Without it Yarn would
  send the package to the public one.

`NPM_SCOPE` signs every job in to a scope on an Azure Artifacts feed with the build's own identity,
which needs read access to the feed, and the right to publish to it on a tag. The project's
`.yarnrc.yml` keeps the scope's `npmRegistryServer` and `npmAlwaysAuth`; the token never enters the
checkout. The stage templates take the parameter too.

Every job that runs one of the scripts installs the project first, with `INSTALL_COMMAND`: by default
`corepack enable` and `yarn install --immutable --mode=skip-build`, which runs no lifecycle script. A
project whose dependencies need theirs passes the command without `--mode=skip-build`.

#### Usage Example (Yarn Application, Stage by Stage)

`yarn-docker.yaml` runs its stages one after the other and sets few of their options. An application that
needs more uses the stage templates themselves. This one runs its three gates together, tests with Vitest
and Playwright, and installs from a private npm scope, in its image too. With the `trigger`, `pool`,
`variables` and `resources` of the Go example above:

```yaml
stages:
  - template: 'azure-devops/javascript/stages/10-code-check/yarn.yaml@pipelines'
    parameters:
      RUN_BEFORE_CODE_CHECK: |
        corepack enable
        yarn install --immutable
      NPM_SCOPE: 'your-scope'
      DEPENDS_ON: []

  - template: 'azure-devops/javascript/stages/20-security/yarn.yaml@pipelines'
    parameters:
      NPM_SCOPE: 'your-scope'
      DEPENDS_ON: []

  - template: 'azure-devops/javascript/stages/30-tests/yarn.yaml@pipelines'
    parameters:
      WORKING_DIRECTORY: '$(Build.SourcesDirectory)'
      RUN_BEFORE_TESTS: |
        corepack enable
        yarn install --immutable
      COBERTURA_RELATIVE_PATH: 'coverage/cobertura.xml'
      LCOV_RELATIVE_PATH: 'coverage/lcov.info'
      TEST_RUNNER: 'vitest'
      TEST_SHARDS: 4
      E2E_RUNNER: 'playwright'
      E2E_SHARDS: 2
      ENABLE_E2E_GATE: true
      ENABLE_BUNDLE_BUDGET: true
      NPM_SCOPE: 'your-scope'
      DEPENDS_ON: []

  - template: 'azure-devops/javascript/stages/35-management/yarn.yaml@pipelines'
    parameters:
      WORKING_DIRECTORY: '$(Build.SourcesDirectory)'
      RUN_BEFORE_MANAGEMENT: |
        corepack enable
        yarn install --immutable
      LCOV_DOWNLOAD_SUBPATH: 'coverage'
      NPM_SCOPE: 'your-scope'
      # All three, because the delivery follows this stage: a gate missing here cannot stop it.
      DEPENDS_ON: [ 'code_check', 'security', 'tests' ]

  - template: 'azure-devops/javascript/stages/40-delivery/docker.yaml@pipelines'
    parameters:
      RUN_BEFORE_DELIVERY: |
        corepack enable
        yarn install --immutable
      RUN_BEFORE_BUILD: 'export FEED_TOKEN="$(System.AccessToken)"'
      DOCKER_BUILD_ARGS: '--secret id=feed_token,env=FEED_TOKEN'
      NPM_SCOPE: 'your-scope'
```

The tests stage takes these options, each of which leaves the other jobs as they are:

| Option                 | Default   | What it does                                                                               |
|------------------------|-----------|--------------------------------------------------------------------------------------------|
| `TEST_SHARDS`          | `1`       | splits the suite across that many jobs (see "Splitting `test:all` Across Runners")         |
| `TEST_RUNNER`          | `jest`    | `jest` or `vitest`, which decides how a split suite runs and is merged                     |
| `E2E_RUNNER`           | `cypress` | `cypress` runs the project's `cy:parallel`; `playwright` runs its `e2e`, on Chromium       |
| `E2E_SHARDS`           | `1`       | how many jobs share the Playwright tests                                                   |
| `E2E_VM_IMAGE`         | empty     | the hosted image of `test:e2e`, for a browser that does not support the pipeline's own yet |
| `ENABLE_E2E_TESTS`     | `true`    | `false` drops `test:e2e`                                                                   |
| `ENABLE_E2E_GATE`      | `false`   | `true` makes a failing end-to-end test fail the stage                                      |
| `ENABLE_PACKAGE_CHECK` | `false`   | `true` adds `test:package`, which runs `pack:check`                                        |
| `ENABLE_BUNDLE_BUDGET` | `false`   | `true` adds `test:budget`, which runs `build`, then `budget`                               |

A Playwright project's `e2e` script runs `playwright test`, and its configuration writes JUnit results to
`e2e-results.xml`. When a test fails, the job publishes `playwright-report/` and `test-results/`.

`RUN_BEFORE_BUILD` runs in the shell that builds the image, so what it exports is there for a BuildKit
secret. The Dockerfile mounts the secret for the one command that needs it
(`RUN --mount=type=secret,id=feed_token ...`), which keeps it out of the image unless that command writes
it there.

#### Usage Example (Dart / Flutter)

```yaml
resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      ref: 'refs/heads/main'
      endpoint: 'github-service-connection'

extends:
  template: 'azure-devops/dart/flutter-artifacts.yaml@pipelines'
  parameters:
    ENABLE_WEB_DELIVERY: true
    ENABLE_ANDROID_DELIVERY: true
```

Microsoft-hosted `ubuntu-latest` agents already carry the Android SDK and a JDK,
so the Android target works without extra setup.

#### Usage Example (Go with ARM Deployment)

```yaml
resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      endpoint: 'YOUR_GITHUB_SERVICE_CONNECTION'

stages:
  - template: 'azure-devops/golang/go-arm.yaml@pipelines'
    parameters:
      DOCKER_BUILD_ARGS: '--build-arg VERSION=$(Build.BuildNumber)'
      RUN_BEFORE_BUILD: 'echo "Preparing build environment"'
```

#### Usage Example (Go with AWS Lambda)

```yaml
trigger:
  branches:
    include: [ main ]
  tags:
    include: [ '*' ]

pool:
  vmImage: 'ubuntu-latest'

variables:
  - ${{ if startsWith(variables['Build.SourceBranch'], 'refs/tags/') }}:
      - group: 'production-variables'
  - ${{ else }}:
      - group: 'development-variables'

resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      endpoint: 'YOUR_GITHUB_SERVICE_CONNECTION'

stages:
  - template: 'azure-devops/golang/go-lambda.yaml@pipelines'
    parameters:
      LAMBDA_FUNCTION_NAME: 'my-go-lambda-function'
      AWS_REGION: 'us-east-1'
      AWS_SERVICE_CONNECTION: 'AWS-Service-Connection'  # Configure in Azure DevOps
      DEPLOY_STRATEGY: 'zip'  # or 'sam'
      GOARCH: 'amd64'  # or 'arm64'
      LAMBDA_TIMEOUT: '30'
      LAMBDA_MEMORY_SIZE: '128'
```

**For SAM-based deployments:**

```yaml
stages:
  - template: 'azure-devops/golang/go-lambda-sam.yaml@pipelines'
    parameters:
      S3_BUCKET: 'my-deployment-bucket'
      AWS_REGION: 'us-east-1'
      AWS_SERVICE_CONNECTION: 'AWS-Service-Connection'
      SAM_CONFIG_ENV: 'default'  # References samconfig.toml environment
```

#### Usage Example (Argo CD GitOps Repository)

For a repository of Helm charts that Argo CD reads: an app-of-apps umbrella chart, the charts it installs, and the manifests that bootstrap it. A broken chart is caught on the pull request rather than as an application that will not sync.

```yaml
resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      ref: 'refs/tags/4.23.0'
      endpoint: 'github-service-connection'
    - repository: 'example-platform'
      type: 'git'
      name: 'example-project/example-platform'

stages:
  - template: 'azure-devops/argocd/argocd.yaml@pipelines'
    parameters:
      CHART_ROOTS: 'charts'
      MANIFEST_DIRS: 'bootstrap'
      EXTRA_TEST_JOBS:
        - job: 'test_example_contract'
          displayName: 'test:example-contract'
          steps:
            - checkout: 'self'
            - checkout: 'example-platform'
            # beside a second checkout, each repository lands in a directory of its own name
            - script: ./example-charts/.ci/example-contract.sh
```

| Stage          | Jobs                                                                                        |
|----------------|---------------------------------------------------------------------------------------------|
| `code_check`   | `quality:basic-checks`, `style:helm-lint`                                                    |
| `security`     | `sast:semgrep` (`kubernetes`), `sast:gitleaks`                                               |
| `tests`        | `test:render`, `test:schema`, and the jobs of `EXTRA_TEST_JOBS`                              |
| `management`   | `report:sonarqube`                                                                           |
| `release`      | `release`: cuts the tag of a version-bump commit merged to `main`, a no-op on any other      |

| Parameter                       | Type       | Default                     | What it controls                                                                  |
|---------------------------------|------------|-----------------------------|-----------------------------------------------------------------------------------|
| `PRE_STEPS`                     | `stepList` | `[]`                        | Steps before anything that builds a chart's dependencies, such as a registry login |
| `CHART_ROOTS`                   | `string`   | `.`                         | Directories searched for charts, space-separated                                  |
| `MANIFEST_DIRS`                 | `string`   | empty                       | Directories of plain manifests `test:schema` validates too, space-separated       |
| `KUBERNETES_VERSION`            | `string`   | `master`                    | The Kubernetes version the core kinds are validated against, such as `1.33.0`     |
| `EXTRA_TEST_JOBS`               | `jobList`  | `[]`                        | The consumer's own jobs, added to the tests stage                                 |
| `DOWNLOAD_COVERAGE_ARTIFACT`    | `boolean`  | `false`                     | Whether the Sonar job downloads a coverage artifact first                         |
| `COVERAGE_ARTIFACT_NAME`        | `string`   | `coverage`                  | Which pipeline artifact to download                                               |
| `COVERAGE_ARTIFACT_TARGET_PATH` | `string`   | `$(Build.SourcesDirectory)` | Where it is unpacked                                                              |

**Charts and scenarios.** A chart is any directory with a `Chart.yaml` under `CHART_ROOTS`, except a subchart vendored in another chart's `charts/` directory. Each `ci/*-values.yaml` file in a chart, the chart-testing convention, is a scenario of its own and is linted and rendered separately, because the files of one chart can be alternative shapes that exclude each other. A chart with no `ci/` file runs once, with its defaults. A dependency a chart declares and does not have is built first, adding its https repository if nothing has; a private one needs its credentials from `PRE_STEPS`. A failing chart and scenario are named in the log and in the JUnit report, and the walk goes on, so one run names everything that is broken.

**Schemas.** `test:render` publishes what it rendered as the `argocd-render` pipeline artifact, and `test:schema` validates it, with the `MANIFEST_DIRS`, using kubeconform in strict mode against schemas pinned to a commit, Argo CD's `Application`, `ApplicationSet` and `AppProject` among them. A kind no schema location holds is skipped, because no catalog holds every custom resource; the kinds this check exists for are proven to resolve first, so a location that stops resolving fails the job instead of skipping everything. A consumer job that reads the rendered charts sets `dependsOn: 'test_render'` and downloads the artifact.

**No deploy stage.** Argo CD is the delivery: it reads the repository and reconciles what merged. The last stage is `release`, not `delivery`, so that id stays free for a consumer that has something of its own to deliver.

Azure DevOps only, like the `helm` family. The runners are plain scripts under `global/scripts/languages/argocd/`, so the same checks run on a developer's machine:

```bash
$SCRIPTS_DIR/global/scripts/languages/argocd/helm-lint/run.sh
$SCRIPTS_DIR/global/scripts/languages/argocd/render/run.sh
ARGOCD_MANIFEST_DIRS='bootstrap' $SCRIPTS_DIR/global/scripts/languages/argocd/schema/run.sh
```

#### Making the Security Stage Blocking

On Azure DevOps the security stage is **advisory by default**: Semgrep, Gitleaks, CodeQL and Hadolint run with `continueOnError`, and so do the JavaScript `sca:yarn-audit` and the Python `sca:safety` jobs. A failing scan marks the run `partiallySucceeded` and nothing waits for it, for every Azure toolchain at once (see `AGENTS.md`, "Do not make SAST advisory again"). Go's `sca:govulncheck` already blocks.

A consumer that wants findings to fail its runs, and therefore its pull requests, opts in with `ENABLE_SECURITY_GATE`, a boolean defaulting to `false`. The Go, JavaScript and Python security stages (`golang/stages/20-security/go.yaml`, `javascript/stages/20-security/yarn.yaml`, `python/stages/20-security/pdm.yaml`) declare it, and so do their entry points (`go-docker.yaml`, `yarn-docker.yaml`, `yarn-library.yaml`, `pdm-docker.yaml`), which forward it:

```yaml
stages:
  - template: 'azure-devops/golang/stages/20-security/go.yaml@pipelines'
    parameters:
      ENABLE_SECURITY_GATE: true
```

The stage forwards it to the four shared templates under `azure-devops/global/stages/20-security/`, whose scan step and the stage's dependency audit job then run with `continueOnError: false`. Each report is still published when its scan fails, so the findings stay available. A consumer that does not pass the parameter keeps its security stage advisory, as before.

Before turning it on, check the security jobs of the repository's latest default-branch run: a job that is `succeededWithIssues` today fails the stage the moment the gate is on. Triaged findings belong in the tool's own suppression file (`.semgrepignore`, `.semgrepexcluderules`, `.gitleaksignore`, `.hadolint.yaml`, `.codeql-false-positives`).

#### Freeing Disk Space for the Go Tests

A Microsoft-hosted agent (`vmImage: 'ubuntu-latest'`) starts with its disk most of the way full: Microsoft guarantees only about 10 GB free, and the disk cannot be enlarged. A Go test job that compiles a large module twice -- the unit phase, then the integration phase with coverage instrumentation -- and pulls several GB of images for its integration suites runs out of it: the agent warns `Free disk space on / is lower than 5%`, a database container's own disk guard turns read-only, and the next large write ends in `No space left on device`.

`FREE_DISK_SPACE`, a boolean defaulting to `false`, makes the `tests > test:all` job remove what a Go job never uses before the tests run. `go-docker.yaml` declares it and forwards it to the tests stage (`golang/stages/30-tests/go.yaml`), which declares it too:

```yaml
stages:
  - template: 'azure-devops/golang/go-docker.yaml@pipelines'
    parameters:
      FREE_DISK_SPACE: true
```

The `Free Disk Space` step runs `global/scripts/languages/golang/free-disk-space/run.sh` once the job has checked the scripts out and set Go up, and before `Run Tests`. It logs `df -h /` before and after, and what each removal freed:

| Removed | From |
|---------|------|
| the Android SDK | `/usr/local/lib/android` |
| the .NET SDKs, their packs, templates and manifests -- **not** the .NET runtime (`dotnet`, `host/`, `shared/`), which the job's `PublishCodeCoverageResults@2` needs: it skips the publication, with only a warning, when no `dotnet` is on `PATH` | `/usr/share/dotnet` |
| GHC | `/opt/ghc`, `/usr/local/.ghcup` |
| Swift | `/usr/share/swift` |
| the CodeQL bundles of the tool cache (the security stage's CodeQL job runs on an agent of its own) | `$AGENT_TOOLSDIRECTORY/CodeQL` |
| the pre-pulled Docker images, never one a container uses | `docker image prune --all --force` |

A path the image does not carry is skipped, and a removal that fails is reported and left: the step never fails the job. Turn it on only on Microsoft-hosted agents: it deletes toolchains from the machine, which a hosted agent throws away after the job, and a self-hosted agent would keep missing for every later one. `make test ONLY=go-free-disk-space` holds the script and the parameter's chain.

#### Required Variable Groups

Create these variable groups in Azure DevOps Library:

**Shared Variables (All Projects):**

| Variable         | Description                    |
|------------------|--------------------------------|
| `SONAR_HOST_URL` | SonarQube server URL           |
| `SONAR_TOKEN`    | SonarQube authentication token |

**Project-Specific Variables (.NET Example):**

| Variable             | Description                    |
|----------------------|--------------------------------|
| `SONAR_PROJECT_NAME` | SonarQube project display name |
| `SONAR_PROJECT_KEY`  | SonarQube project unique key   |

**Project-Specific Variables (Python Example):**

| Variable         | Description                 |
|------------------|-----------------------------|
| `SAFETY_API_KEY` | Safety authentication token |

Every credential above may be stored as a **secret** variable. Azure Pipelines
withholds secret variables from a step's process environment, so each template
that consumes one maps it explicitly through `env:` -- `make test ONLY=azure-secret-env`
holds that contract across the repository.

**AWS Lambda Deployment Variables (Optional):**

| Variable                | Description                                      | Required For           |
|-------------------------|--------------------------------------------------|------------------------|
| `AWS_ACCESS_KEY_ID`     | AWS access key (if not using service connection) | Lambda deployment      |
| `AWS_SECRET_ACCESS_KEY` | AWS secret key (if not using service connection) | Lambda deployment      |
| `LAMBDA_ROLE_ARN`       | IAM role ARN for Lambda function                 | Creating new functions |

**Note:** For AWS deployments, it is recommended to use Azure DevOps AWS Service Connection instead of storing credentials in variable groups. Configure the service connection in Azure DevOps Project Settings > Service Connections.

![Azure DevOps Example](.docs/azure-devops-golang.png)

## Supply-Chain Pinning

Third-party GitHub actions and container images are content-pinned, direct tool
installs declare an exact version, and standalone binary downloads are verified
against committed checksums. First-party GitHub actions declare whether they
intentionally follow `@main` or must follow the exact running workflow commit
through `$/path/to/action`. `make test ONLY=supply-chain` and
`make test ONLY=workflow-composition` enforce these guarantees and that distinction.

| What | Pinned to | Where |
|------|-----------|-------|
| Third-party GitHub Actions | 40-character commit SHA, with the version in a trailing `# vX.Y.Z` comment | every `uses:` except internal pipeline references and the two explicitly allowlisted organization-owned Claude workflows |
| First-party GitHub Actions | `$/path/to/action` where a consumer pin must cover the nested action; explicit `@main` otherwise | workflow-composition contract |
| Container images | `tag@sha256:<digest>` | every `image:` and every Dockerfile `FROM` |
| Downloaded binaries | exact version **and** a committed SHA-256 | `global/scripts/shared/pinned-versions.sh` |
| JSON schemas kubeconform reads | a 40-character commit, in the URL | `pinned-versions.sh`, as `# upstream: none`: neither repository releases what it holds, so they move by hand |
| `go install` / `pip` / `gem` / `npx` packages | exact version | `pinned-versions.sh`, mirrored inline where a template has no `SCRIPTS_DIR` |

These controls do not claim offline reproducibility for package-manager
transitive dependencies or live service content such as Semgrep Registry packs.
Lockfiles, hashes, or a mirrored registry are still required where that stronger
guarantee is part of a consumer's threat model.

### Knowing when a pin is stale

Pinning stops a dependency moving without a decision. It does not tell you when
to make one -- a pin never announces that it is three CVEs behind. That is what
`dependency-updates.yaml` is for: it runs **twice a week** (Sunday and Thursday,
06:00 UTC) and **opens a pull request** that moves every pinned dependency with a
newer release upstream, from the `chore/dependency-updates` branch. Nothing is
merged for you: the pull request is how you see the updates and decide.

| Surface | Question | What the pull request changes |
|---------|----------|-------------------------------|
| GitHub Actions | is there a newer release for that action? | the commit SHA the new release tag points at, and the `# vX.Y.Z` comment |
| Container images | does the pinned tag still resolve to the digest we pinned? | the digest the same tag resolves to now, once a scan shows the rebuild brings no new known vulnerability |
| Binaries and packages | is there a newer version upstream? | the version, and every SHA-256 of the new release's assets |
| Vendored files | is there a newer upstream release of a file copied here? | the file, upstream's change re-merged onto this repository's adjustments |
| The lock file of `wrangler` | does any package in it have a known vulnerability? is there a newer `wrangler`? | nothing: a person takes it, because only npm can write the file |
| Inline copies | do the two copies of a value still agree? | every copy, so a template that cannot read the manifest is not left behind |
| Go toolchain | is there a newer patch of the pinned Go line, and is the Go in use vulnerable? | the pin, every `go-version:` and `GoTool@0` input, and every `golang:<release>` image -- moved to the new release's tag at its digest, after a scan against the old image |
| Image tags a pin names | is there a newer release of an image whose tag names one exact build, such as the SonarQube scanner? | the pin, and every copy of the image -- moved to the new release's tag at its digest, after a scan against the old image |

**Nothing known to be unsafe is ever proposed.** Every pin here runs in every
repository that consumes this library, so a bad update is not one repository's
problem. Every release a pin could move to -- and the version it runs today --
is checked against [OSV.dev](https://osv.dev), which aggregates GitHub's reviewed
and malware advisories, the OpenSSF malicious-packages feed, the Go
vulnerability database, PyPA and RubySec:

| Situation | What the workflow does |
|-----------|------------------------|
| the newest release carries an advisory the pin does not already have | skips it for the newest older release that does not, and lists it as refused |
| a release is a known malicious publication (`MAL-*`, or a malware GHSA) | never proposes it, and no acceptance can change that |
| the pin in use has a known advisory | proposes the release that fixes it **at once** -- the cooldown does not apply -- as a `fix(deps)` pull request with a `Security` changelog entry, and the run stays **red** until it is merged |
| no release fixes it yet | the run stays red and the summary says so, until one does or the advisory is accepted (below) |
| a release is younger than the cooldown | holds it back and proposes the newest older release past it; most hijacked releases are found and pulled within days, and no advisory database knows about one published an hour ago |
| a container image rebuild carries a known vulnerability the pinned image does not | keeps the pinned digest, lists the rebuild as refused, and the run goes red; the vulnerabilities a rebuild *fixes* are listed in the pull request |

The cooldown is **seven days** by default, following the analysis behind it
(most 2024–2025 supply-chain compromises were pulled within a week; Dependabot's
own default is three days and, like this, it waives the wait for security fixes).
A pin's own `cooldown=<days>` option, or `.dependency-updates.json`, changes it.
GitHub Actions advisories are evaluated here rather than by OSV, which publishes
their ranges but does not order action versions -- asked about the compromised
`tj-actions/changed-files@v45.0.7` by version, OSV answers "no vulnerabilities".

**The golangci-lint configuration is tracked the same way.** The shared
`.golangci.yml` is Marat Reimers' [golden config](https://github.com/maratori/golangci-lint-config)
with this repository's adjustments on top. A new upstream release is re-merged
onto those adjustments with a three-way merge (from the upstream file the copy
was taken from, whose SHA-256 is committed), refused on any conflict, held at or
below the pinned golangci-lint binary -- a config naming a linter the binary
lacks fails every consumer -- and the pull request lists every linter it
switches on or off, because that changes what every Go consumer's lint job reports.

Images are checked by **digest, not tag**, because that is the question worth
asking of a container: `python:3.13-slim` is rebuilt with patched system packages
under the same tag, so "is there a newer tag" would miss every security rebuild.
Moving to a different tag stays your decision; the workflow never makes it,
except for an image `pinned-versions.sh` names with `# image:`. The SonarQube
scanner is one: SonarSource publishes each release as one exact tag and never
rebuilds it, so its digest never moves and only a pin can say a newer release
exists. Node.js is another: Docker stops rebuilding `node:24.22.1-trixie` the
day 24.22.2 ships, so the GitLab CI JavaScript images, and the Azure DevOps
`UseNode@1` inputs beside them, follow `NODE_PINNED_VERSION`. The pin's newest
release past the cooldown decides that image's tag, keeping the variant the tag
carries (`-trixie`), and every copy moves with it. A pin held to a line with
`track=` takes only the images of that line, so the deployment templates'
rolling `node:22-alpine` stays with the digest check, which keeps it current.
An image is read in every form it can be pinned in -- a scalar `image:`, the
`name:` of an `image:` mapping (GitLab CI's form for an image that carries an
`entrypoint:` or a `docker: user:`), a Dockerfile `FROM` -- and one reference is
one update however many files hold it.
A rebuild is usually a security refresh, but not always, so each one is
**scanned against the image it replaces**: both digests are exported straight
from the registry (no Docker daemon; every layer checked against its digest) and
scanned with [OSV-Scanner](https://google.github.io/osv-scanner/), which reads
the image's OS packages and the artifacts it ships against the same OSV.dev
database. Only the difference counts -- a Debian-based image always carries open
CVEs, and failing on those would block the rebuilds that fix them.

Each pull request lists every update with a link to its release, flags major
bumps, and says where every new digest came from -- the digest GitHub recorded
for the release asset, checked against the publisher's own checksum manifest
where there is one. To decide:

| You want to | Do this |
|-------------|---------|
| take every update | merge the pull request |
| decline this set for now | close it -- the same set is not proposed again, and a new pull request opens only once upstream releases something newer |
| never move one dependency | add its name to `.dependency-updates.json` (below) |
| take some and not others | push your own commits to the branch -- they are never overwritten; the workflow stops updating the branch until it is merged or closed |

The run goes **red** only when it needs you for something a pull request cannot
carry: an update it could not apply safely (an asset the new release renamed, a
checksum that disagrees with the release, a version name it will not write into
a shell file, a vendored file whose merge conflicts, an image rebuild that brings
a new known vulnerability), a pin with no annotation to check it by, an upstream
or the advisory database it could not reach, or a known vulnerability in a pin in
use. Everything else is in the pull request and the run
stays green.

**Setting it up: give it a token.** The default `GITHUB_TOKEN` can never change a
file under `.github/workflows/` -- GitHub does not offer that permission to it, by
design -- and nearly every update set bumps an action there. It also opens pull
requests only once Settings → Actions → General → *Allow GitHub Actions to create
and approve pull requests* is enabled, and those pull requests start no workflows,
so their checks never run until you close and reopen them. So create a
**fine-grained personal access token** (Settings → Developer settings → Personal
access tokens → Fine-grained tokens) for this repository only, with these
repository permissions set to *Read and write*: **Contents**, **Pull requests** and
**Workflows**. Store it as the `DEPENDENCY_UPDATES_TOKEN` repository secret
(Settings → Secrets and variables → Actions). A classic token works too, with the
`repo` and `workflow` scopes.

With it, the pull request is opened under your account and its checks run. Two
things follow from that, and neither is a fault: GitHub never signs the commits a
personal access token makes, and you cannot approve a pull request your own token
opened -- so a ruleset that requires signed commits or an approving review holds
the pull request, auto-merge included, until somebody bypasses it. A token from a
separate machine account fixes the second; a signing key, below, fixes the first.
A GitHub App would fix both, but an App token expires within the hour, so it
cannot simply be stored as the secret; the workflow would have to mint one on
every run, which it does not do yet. Fine-grained tokens also expire (at most a
year), so set a reminder to rotate it.

**Signing its commits.** Give the workflow the SSH signing key of the account
that owns the token, and it commits through git instead of GitHub's API, signed
as that account, so GitHub shows the commit as *Verified*:

1. Create a key without a passphrase:
   `ssh-keygen -t ed25519 -N '' -C 'dependency updates' -f signing_key`.
2. Add `signing_key.pub` to the token's account as a **Signing Key** (Settings →
   SSH and GPG keys → New SSH key, *Key type* set to *Signing Key*). The same key
   added only as an authentication key does not count: GitHub verifies a
   signature against the account's signing keys alone.
3. Store the whole private key file as the `DEPENDENCY_UPDATES_SIGNING_KEY`
   repository secret, and leave no copy of it on disk.

The run checks the key before it commits anything: a key that is not a
passphrase-free OpenSSH private key, or that is not one of the token owner's
signing keys, fails the run by name, since GitHub would hold an unverified commit
exactly like an unsigned one. The commit names the account at its
`<id>+<login>@users.noreply.github.com` address, which GitHub always counts as
one of its verified emails, and the key is written outside the checkout, so it
can never be committed. Without the secret nothing changes: the commit is
unsigned, and the run says so.

**From another repository**, it pins and proposes that repository's actions and
images. The caller has to grant both permissions -- GitHub checks a called
workflow's permissions before it starts, so granting less fails at startup even
with `report_only`:

```yaml
on:
  schedule:
    - cron: '0 6 * * 0'
  workflow_dispatch:

jobs:
  dependency-updates:
    uses: 'rios0rios0/pipelines/.github/workflows/dependency-updates.yaml@main'
    permissions:
      contents: 'write'
      pull-requests: 'write'
    secrets:
      # Required as soon as an update touches .github/workflows/ -- see above.
      dependency_updates_token: '${{ secrets.DEPENDENCY_UPDATES_TOKEN }}'
      # Optional: signs its commits as the token's owner -- see above.
      dependency_updates_signing_key: '${{ secrets.DEPENDENCY_UPDATES_SIGNING_KEY }}'
```

`report_only: true` reports without opening a pull request or failing, and a run
started by a pull request event checks without opening one -- it fails on stale
pins instead, as a gate.

```bash
make check-dependency-updates    # report what is stale (needs the network)
make apply-dependency-updates    # rewrite it in this working tree, as the pull request would
```

Set `GITHUB_TOKEN` before running either -- around forty of the lookups hit
`api.github.com`, which allows 60 requests/hour unauthenticated. A lookup that
cannot be completed exits `2` and is deliberately never reported as "up to date".

Each pin in `pinned-versions.sh` carries a `# upstream:` annotation naming where
its releases come from, and each digest an `# asset:` annotation naming the file
it is of (plus, where the publisher ships one, a `# checksums:` manifest). A
binary also names where its advisories are published -- `# osv: Go
github.com/gruntwork-io/terragrunt` -- or says `# osv: none` where no advisory
database covers it; a pypi, npm, rubygems or goproxy pin is already a package.
A pin or digest without its annotation is reported as untracked and fails,
rather than being skipped quietly: silence would read as "no known
vulnerabilities". Decisions about a repository's own pins live in
`.dependency-updates.json`:

```json
{
  "ignore": ["alpine:edge"],
  "cooldown": { "days": 7, "exempt": ["rios0rios0/*"] },
  "vulnerabilities": {
    "accept": [
      { "id": "GHSA-xxxx-xxxx-xxxx", "reason": "the vulnerable code path is never reached here", "until": "2026-12-31" }
    ]
  }
}
```

`ignore` silences a genuinely rolling reference such as `alpine:edge`, or a
dependency you have decided to stay on. An acceptance needs a reason and an
expiry date -- accepting a known vulnerability forever, or without saying why, is
not a decision anyone can review -- and it never covers a malicious package.

### Proving a dependency pull request

`dependency-updates-verify.yaml`, called from the workflow that validates every
pull request, proves from the pull request's **diff** rather than from the
generator's word that every pinned
dependency it moves is safe to merge. That covers the scheduled pull request, a
commit someone pushes onto it, and a bump a person writes by hand alike. Each
changed pin must pass every check that applies to it:

| Check | Fails when |
|-------|-----------|
| advisories | the new version carries an advisory the old one did not, or is a known malicious release |
| cooldown | the release is younger than the cooldown and fixes no known vulnerability of the version it replaces |
| integrity | a committed SHA-256 is not the one upstream published, or disagrees with the publisher's checksum manifest |
| provenance | an action's commit is not the commit its version tag names |
| history | an action's new commit does not descend from the one pinned before -- the shape of a re-pointed tag |
| vendored | a vendored file is not exactly upstream's change merged onto the base's adjustments |
| registry | an image digest does not exist in the repository it is pinned under |
| scan | a re-pinned image carries a known vulnerability, or a malicious package, that the image it replaces did not |
| copies | a moved `golang:` image names another release than its Go pin, or the pull request leaves any copy of a pin out of step with it |

A check that cannot be completed fails too: an unproven change is not a passing
one. The verdict is posted on the pull request as one comment, updated on every
push, and in the job summary. Make
**`<calling job> / security > verify:dependency-updates`** a
required status check to turn the proof into a gate, or require a pipeline's `gate`
that needs the calling job; the workflow has no path
filter on purpose, so it reports on every pull request, and one that moves no pin
passes in seconds without asking the network anything -- an outage of the
advisory database can hold up a pull request that moves a pin, never one that
does not. A brief one is ridden out: a gateway error or dropped connection is
retried twice before a lookup counts as failed. From another repository, as a
job of the workflow that validates its pull requests -- this repository's own
`default.yaml` calls it the same way, in its security stage:

```yaml
jobs:
  verify-dependency-updates:
    uses: 'rios0rios0/pipelines/.github/workflows/dependency-updates-verify.yaml@main'
    permissions:
      contents: 'read'
      pull-requests: 'write'
```

GitHub names a called workflow's job after the job calling it, so this one reports
as `verify-dependency-updates / security > verify:dependency-updates`, and that
whole name is the one to require. A required check naming anything else, the job
alone included, never receives a status: every pull request stays on "Expected —
Waiting for status to be reported". Renaming the calling job has the same effect
until the ruleset or branch protection rule is changed to match. This repository's
calling job is `dependency-updates`, so here the check reports as
`dependency-updates / security > verify:dependency-updates`. The one to require is
`gate`, the last job of `default.yaml`, which needs that job like every other: see
[One Required Check per Pipeline](#one-required-check-per-pipeline-gate).

The same check by hand, against any two checkouts:

```bash
./global/scripts/tools/dependency-updates/run.sh verify --base-dir ../main-checkout --repo-dir .
```

Container images are scanned with OSV-Scanner, installed at the pinned version
and verified by checksum, as every other tool here is, the first time an image
actually needs scanning; an
image it cannot scan -- one with no `linux/amd64` build, or with Windows layers --
is a warning that says so, never a pass. Snyk was considered and not used: it
needs an account token, which GitHub never gives a pull request from a fork, and
its free tier is metered, so the gate could go red for a reason that has nothing
to do with the change.

### Bumping a pinned tool

The scheduled pull request does this for you. By hand -- or to bump a tool to a
version the workflow would not choose, such as a new major you are moving to
deliberately:

1. Change the `*_PINNED_VERSION` value in `global/scripts/shared/pinned-versions.sh`.
2. Replace every `*_SHA256_*` for that tool, taken from the upstream checksum
   manifest. Never carry an old digest forward.
3. Run `make test ONLY=supply-chain`, and `./global/scripts/tools/dependency-updates/run.sh --verify-assets`
   if you touched an `# asset:` or `# checksums:` annotation. The pull request is then held to the
   same verification as the scheduled one (see above), so a version with a known vulnerability, or
   one younger than the cooldown, fails it.

Every version is also overridable from the environment, so an operator can
respond to an upstream CVE without waiting for a release here:

```bash
GITLEAKS_VERSION=8.31.0 GITLEAKS_SHA256_OVERRIDE=<digest> make gitleaks
```

Overriding the version **without** a digest is accepted but prints a warning and
skips verification -- a committed digest describes one exact build, so reusing
it against a different version would fail every time and read like an attack.

### Pinning this repository (consumers)

Pinning the entry point fixes the reusable workflow file. A nested first-party
action using `$/path/to/action` follows that exact commit; one using `@main`
deliberately continues to follow the latest first-party implementation. The Yarn
Semgrep chain uses `$/` for both the composite and its `scripts-repo` checkout,
so a workflow SHA pins the scanner wiring and script tree end to end. This
self-reference requires GitHub Actions runner 2.336.0 or newer and is not
available on GitHub Enterprise Server.

Before `scripts-repo` honoured explicit refs, even a directly pinned action
still fetched scripts from `main`. The abstracts now check out the ref the
action itself resolved.

```yaml
# GitHub Actions -- a release tag, or a commit SHA for full immutability
uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@4.23.0'
```

```yaml
# GitLab CI
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/4.23.0/gitlab/golang/go-docker.yaml'
variables:
  PIPELINES_REF: '4.23.0'   # pins the shared scripts too
```

```yaml
# Azure DevOps
resources:
  repositories:
    - repository: 'pipelines'
      type: 'github'
      name: 'rios0rios0/pipelines'
      ref: 'refs/tags/4.23.0'   # without this, Azure resolves the DEFAULT BRANCH
      endpoint: 'YOUR_GITHUB_SERVICE_CONNECTION'
variables:
  PIPELINES_REF: '4.23.0'   # pins the shared scripts too
```

This repository no longer moves a floating `vN` tag (see
[Build Provenance and Immutable Releases](#build-provenance-and-immutable-releases)):
`@v10` stays at the release it last moved to and receives nothing after it, like
every earlier `@vN`. Pin a release tag or a commit SHA, and move the pin to take
an update. Every example under `.docs/examples/` is pinned and shows the shape
for its platform.

## Available Tools & Scripts

### Shared Ignore Rules

The pipeline writes report files into the consuming repository's working tree, and until now each
consumer had to know their names and track them by hand — so a script that started writing a new report
leaked it into every repository at once, silently. `global/gitignore/` is the canonical list.

```bash
make gitignore         # write/refresh the shared block in this project's .gitignore
make gitignore-check   # fail when that block is out of date (wire into a PR check)
```

The block is delimited by `# >>> pipelines:begin` / `# <<< pipelines:end` and everything outside it is
yours and never touched. It is **generated rather than referenced** because git has no `include`
directive for ignore files and refuses to follow a symlinked `.gitignore`; the mechanisms that do take
an external file (`core.excludesFile`, `$GIT_DIR/info/exclude`) are local to a clone, so they never
reach CI or a bot running `git add -A`. The block sits first in the file on purpose — gitignore is
last-match-wins, so your own entries below it, including a `!` negation, still win.

Which language fragments the block carries follows the pipeline the project consumes, read from the two
places that declare it: the `makefiles/<language>.mk` its `Makefile` includes, and the pipeline its CI
imports, so a project with no `Makefile` still gets the rules of the language its CI runs:

| Platform       | Read from                                   | Names the language                                                       |
|----------------|---------------------------------------------|--------------------------------------------------------------------------|
| GitHub Actions | `.github/workflows/*.yml`, `*.yaml`         | a reusable workflow by its toolchain (`go-binary.yaml` → `golang`), a composite action by its directory (`github/python/...`) |
| Azure DevOps   | `azure-pipelines*.yml`, `*.yaml` at the root | a template by its directory (`azure-devops/terra/terra.yaml@pipelines`), whatever the resource alias |
| GitLab CI      | `.gitlab-ci.yml`, `.gitlab-ci.yaml`         | an include by its directory (`.../gitlab/dart/dart-library.yaml`)        |

A workflow that is itself reusable (`workflow_call`) defines a pipeline rather than importing one, so
it names no language, and neither does a language-neutral one (`checks.yaml`, `global/` stages).

**Every pipeline reports the block on pull requests**, in a `quality:gitignore` job beside
`quality:basic-checks` (on GitHub Actions, a step of that job). By default it warns and passes,
because a block goes stale through no change of the pull request it is checked on: a fragment
changes here, or the generator starts reading a language the project's CI already imports. The
weekly config-and-docs refresh of [`rios0rios0/config-automation`](https://github.com/rios0rios0/config-automation)
regenerates the block in every repository it reaches. `GITIGNORE_CHECK` (a pipeline, variable-group
or CI/CD variable, or on GitHub Actions the `gitignore_check` input of the basic-checks action) sets
how a stale or missing block is held:

| `GITIGNORE_CHECK` | A stale or missing block |
|-------------------|--------------------------|
| `warn` (default)  | warns and passes         |
| `enforce`         | fails                    |
| `off`             | is not checked           |

Set `enforce` in a project that wants the gate, such as one the refresh does not reach.

### Security & Analysis Tools

#### SAST (Static Application Security Testing)

| Tool                 | Purpose                       | Script Location                          | Configuration         |
|----------------------|-------------------------------|------------------------------------------|-----------------------|
| **Gitleaks**         | Secret detection              | `global/scripts/tools/gitleaks/`         | `.gitleaks.toml`      |
| **CodeQL**           | SAST security scanning        | `global/scripts/tools/codeql/`           | Auto-configured       |
| **Semgrep**          | Static analysis               | `global/scripts/tools/semgrep/`          | Auto-configured       |
| **Hadolint**         | Dockerfile linting            | `global/scripts/tools/hadolint/`         | `.hadolint.yaml`      |
| **Checkov**          | IaC misconfiguration (Terraform) — [advisory until opted in](#terra-security-stage-checkov) | `global/scripts/tools/checkov/` | `.checkov.yaml`, inline `#checkov:skip=<ID>:<reason>` |

#### SCA (Software Composition Analysis)

| Tool                       | Purpose                           | Languages  | Script / Integration                           |
|----------------------------|-----------------------------------|------------|------------------------------------------------|
| **govulncheck**            | Go vulnerability scanning         | Go         | `global/scripts/languages/golang/govulncheck/` |
| **Safety**                 | Python dependency scanning        | Python     | `pdm run safety-scan`                          |
| **OWASP Dependency-Check** | Java dependency scanning          | Java       | `global/scripts/languages/java/dependency-check/` |
| **yarn npm audit**         | JS/Node.js dependency scanning    | JavaScript | `yarn npm audit --all --recursive`             |
| **npm audit**              | JS/Node.js dependency scanning    | JavaScript | `npm audit --audit-level=high`                 |
| **Composer Audit**         | PHP dependency scanning           | PHP        | `composer audit`                               |
| **bundler-audit**          | Ruby dependency scanning          | Ruby       | `bundle-audit check --update`                  |

#### Quality & Management

| Tool                 | Purpose                                 | Script Location                                               | Configuration         |
|----------------------|-----------------------------------------|---------------------------------------------------------------|-----------------------|
| **Basic Checks**     | PR/MR rebase and changelog verification | Inline in each provider's `stages/10-code-check/basic-checks` template; `global/scripts/shared/rebase-check.sh` and `changelog-check.sh` are standalone helpers that no template calls | Auto-configured       |
| **ansible-lint**     | Ansible playbook, role and collection linting — [`make ansible-lint`](#make-ansible-lint-in-an-ansible-project) | `global/scripts/tools/ansible-lint/` | `.ansible-lint`       |
| **SonarQube**        | Code quality & security                 | `global/scripts/tools/sonarqube/`                             | Project settings      |
| **Dependency Track** | SBOM tracking                           | `global/scripts/tools/dependency-track/`                      | Environment variables |

#### SonarQube configuration

`global/scripts/tools/sonarqube/run.sh` completes the repository's `sonar-project.properties` before it
runs `sonar-scanner` -- the file is optional, and most repositories ship none. Every key below is a
**default**: a repository that declares the key in `sonar-project.properties` keeps its own value, and
that is how any of them is overridden. The four test-classification keys are the one exception -- they are
derived only as a set, as **Test classification** below explains.

| Key | Derived value | Derived from |
|-----|---------------|--------------|
| `sonar.projectKey` | `<owner>_<repo>` (characters outside `A-Za-z0-9._:-` become `_`) | `SONAR_PROJECT_KEY`, else `GITHUB_REPOSITORY`, `SYSTEM_TEAMPROJECT`/`BUILD_REPOSITORY_NAME` (Azure DevOps) or `CI_PROJECT_PATH` (GitLab CI) |
| `sonar.projectName` | `<repo>` | `SONAR_PROJECT_NAME`, else the same platform variables |
| `sonar.projectVersion` | the latest tag, or `latest` | `git describe --tags` (always written) |
| `sonar.*.reportPaths` | the Go or JaCoCo report the test stage left behind, or cleared when there is none | the files under `coverage/`, `build/reports/`, `target/site/jacoco/` and `TestResults/` |
| `sonar.sources` / `sonar.tests` | `.` / `.` | SonarSource's layout for sources and tests sharing one tree; derived only as part of the classification set below |
| `sonar.test.inclusions` | `**/*_test.go,**/test/**,**/tests/**,**/test_*.py,**/*_test.py,**/conftest.py,**/*.test.ts,**/*.test.tsx,**/*.spec.ts,**/*.spec.tsx,**/*.test.js,**/*.spec.js,**/__tests__/**,**/src/test/**,**/*Tests/**,**/*.Tests/**,**/spec/**` | the Go, Python, JavaScript/TypeScript, Java, .NET and Ruby test conventions |
| `sonar.exclusions` | the test patterns above plus `**/vendor/**,**/node_modules/**,**/build/**,**/dist/**,**/coverage/**,**/.pipelines/**` | a file matched by the test inclusions must not be indexed as a source file as well |
| `sonar.test.exclusions` | `**/vendor/**,**/node_modules/**` | vendored tests are not the repository's; an independent default, because it only ever shrinks the test set |
| `sonar.coverage.exclusions` | the `.tf`/`.hcl` outside `modules/`, plus the non-`.tf` types inside it | only in a tree holding `modules/**/*.tf`; mirrors what the Terraform coverage generator measures, as **Terraform coverage scope** below explains |

**Terraform coverage scope.** Only for a repository holding `modules/**/*.tf`. The Terraform coverage
generator walks `modules/` and reports one kind of file, `.tf`, with one `lineToCover` per declared block.
Everything else in such a tree is unmeasurable by construction -- not badly tested, never on the scale --
and an unmeasurable file left coverable reads as **0%**, which fails `new_coverage` on the default, shared
`Sonar way` gate for a repository that could never have satisfied it.

Every entry names an extension and none excludes a directory wholesale, so the list covers exactly what
SonarQube indexes as Terraform and the generator never measures: `.tf` and `.hcl` under `stacks/` and
`environments/`, which it does not walk, and everything but `.tf` under `modules/`. A source in another
language keeps its own analyser wherever it sits -- a Python Lambda under `stacks/`, a `.sh` at the
repository root with a shell coverage tool wired to it. `modules/**/*.tf` stays coverable: it is the
whole point.

Declaring `sonar.coverage.exclusions` keeps your value and skips the derivation entirely, which is how a
repository with a different layout -- a module tree somewhere other than `modules/`, or extra generated
files to leave out -- states its own scope:

```properties
sonar.coverage.exclusions=stacks/**/*.tf,environments/**/*.tf,**/*.hcl
```

**Test classification.** Without `sonar.tests`, every `*_test.go`, `test_*.py` or `*.spec.ts` is analyzed
as production code, and the scaffolding that table-driven tests legitimately repeat is what fails the
"Duplication on New Code" condition of the quality gate.

`sonar.sources`, `sonar.tests`, `sonar.test.inclusions` and `sonar.exclusions` are derived **as one unit**,
and only when `sonar-project.properties` declares none of them: they describe a partition of the tree, and
they are only valid together. When the main and test sets overlap, sonar-scanner does not warn -- it aborts
the analysis with `File <path> can't be indexed twice`. So a repository that declares any part of the
classification owns all of it, and nothing is derived onto its half. Describe your layout with the whole
set, for example:

```properties
sonar.sources=src
sonar.tests=qa
sonar.test.inclusions=qa/**
sonar.exclusions=qa/**,src/generated/**
```

**First-party workflow references (`githubactions:S7637`).** The rule "Use full commit SHA hash for this
dependency" flags every `uses:` that is not pinned to a 40-character commit, which includes this
repository's own reusable workflows referenced as `<owner>/pipelines/...@main` -- deliberate, because this
repository is the single source of truth and pins every third-party action itself (see
[Supply-Chain Pinning](#supply-chain-pinning)). The runner therefore ignores the rule for a workflow or
composite-action file (`.github/workflows/*.yml|yaml`, `.github/actions/**/action.yml|yaml`) **only when
every `uses:` in it** is first-party (`<owner>/...` with a trusted owner), local (`./...`) or pinned to a
commit SHA. A file with one unpinned third-party action keeps every finding it has, and the job log names
the reference that blocked it. The trusted owners come from `SONAR_FIRST_PARTY_OWNERS` (comma separated),
else the owner of `GITHUB_REPOSITORY` -- so GitHub Actions needs no configuration, while a pipeline on
another platform or a repository trusting several organizations sets the variable. Without either, nothing
is ignored.

The ignore rules are written as `sonar.issue.ignore.multicriteria.fp<N>` entries, and the
`sonar.issue.ignore.multicriteria` list is **merged** with the ids a repository already declares (a second
`sonar.issue.ignore.multicriteria=` line would replace the first). Keep per-repository ignore rules in
`sonar-project.properties` rather than in the SonarQube UI: a list in the file overrides the one on the
server.

**A server that is briefly away.** A SonarQube server that is restarting fails whichever call the scanner
makes next, and the scanner exits with the same code a broken analysis gets. The runner therefore starts it
through `global/scripts/tools/sonarqube/retry.sh`, which reads the scanner's output and runs it again only
when an `ERROR` or `Caused by` line names a refused or reset connection, a timeout, a host name that does not
resolve or a 5xx answer (Cloudflare's `521` included), and never once the quality gate has given its verdict.
Any other failure fails at once, with the scanner's exit code. The JavaScript templates of Azure DevOps and
GitLab CI run the project's own `sonar` script, which starts the npm scanner (`sonarqube-scanner`), through
the same script: `retry.sh yarn sonar`.

| Variable | Default | Purpose |
|----------|---------|---------|
| `SONARQUBE_ATTEMPTS` | `5` | Scanner runs while the server is briefly away |
| `SONARQUBE_RETRY_DELAY` | `30` | Seconds before the first retry, multiplied by the attempt number: five minutes in all |

#### Dependency-Track configuration

The Python CycloneDX generator keeps the static `[project].version` read from
`pyproject.toml`, including for PDM applications with `distribution = false`.
When CycloneDX has no root version, it resolves a dynamic version with
`pdm show --version`. Failed or empty version resolution stops the report with
an explicit error; PDM's original diagnostic remains visible. Validate this
contract locally with `make test ONLY=python-cyclonedx`.

The Go CycloneDX generator keeps every license `cyclonedx-gomod -licenses`
detects, and makes each `license.id` one the SPDX list Dependency-Track
validates against holds. Dependency-Track refuses a whole BOM (HTTP 400, "The
uploaded BOM is invalid") over one id outside that list. Its license detector
names a deprecated SPDX license after its license-list file
(`deprecated_GPL-2.0+`), and such an id is written as the SPDX id it stands
for (`GPL-2.0+`). Any other id the list does not hold becomes the license's
`name`, and a BOM with nothing to rewrite is left byte for byte. The list is
CycloneDX's `spdx.schema.json` for SPDX 3.27.0, which Dependency-Track 4.13.6
to 4.14.3 and 5.0.x validate with; later releases accept every id it holds.
Validate this contract locally with `make test ONLY=cyclonedx-licenses`.

The uploader is driven entirely by environment variables. Only the first two are required.

| Variable | Default | Purpose |
|----------|---------|---------|
| `DEPENDENCY_TRACK_HOST_URL` | — | Base URL of the instance. A trailing `/` or `/api` is stripped, so both forms work |
| `DEPENDENCY_TRACK_TOKEN` | — | API key. Sent through a `curl` config file on **stdin**, never on argv |
| `DEPENDENCY_TRACK_DEFAULT_BRANCH` | — | The repository's default branch, as `main` or `refs/heads/main`. Needed **only on Azure DevOps and GitHub Actions**, neither of which publishes it (see below) |
| `DEPENDENCY_TRACK_PARENT_NAME` / `_PARENT_VERSION` | — | Collection parent for **newly created** projects |
| `DEPENDENCY_TRACK_PROJECT_NAME` / `_PROJECT_VERSION` | from the BOM | Override the identity taken from `metadata.component`. With one BOM per Go module, the name is the repository's project and the version is every module's |
| `DEPENDENCY_TRACK_IS_LATEST` | auto-detected | Force the `isLatest` flag on or off |
| `DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST` | `false` | Upload from merge/pull-request builds too |
| `DEPENDENCY_TRACK_INSECURE` | unset | Skip TLS verification (prefer trusting the CA on the agent) |
| `DEPENDENCY_TRACK_ATTEMPTS` | `5` | Upload attempts while the server is briefly away: no response, `408`, `429` or `5xx` (Cloudflare's `521` included). Any other answer fails at once |
| `DEPENDENCY_TRACK_RETRY_DELAY` | `30` | Seconds before the first retry, multiplied by the attempt number: 30s, 60s, 90s and 120s, five minutes in all |

Four behaviours are worth knowing before adopting it, because each one is silent:

- **Merge/pull-request builds do not upload.** A project's identity in Dependency-Track is the pair
  `(name, version)`, so a pull request whose version file is already bumped would create that version's
  project *before* the merge — and keep it if the merge never happens. Set
  `DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST=true` if you want per-pull-request inventory.
- **`isLatest` is claimed only on a default branch or a tag.** GitLab CI publishes `CI_DEFAULT_BRANCH`, so
  it needs no help. **Azure DevOps publishes no variable carrying the repository's default branch**
  (`Build.Repository.DefaultBranch` does not exist), and GitHub Actions exposes it only through the
  `github.event.repository` context — on those two, set `DEPENDENCY_TRACK_DEFAULT_BRANCH` or a
  default-branch build will upload without claiming the flag.
- **A tag build uploads too.** A tag is the release, so its BOM carries the released version, and the
  uploader claims `isLatest` for it. GitLab CI uploads from the default branch and from tags. On Azure
  DevOps the `management` stage runs on a tag build for its `report:dependency-track` job alone:
  `report:sonarqube` stays off tags, because a tag build runs no tests stage to give it coverage. A
  pull request still uploads nothing. GitHub Actions has no Dependency-Track upload.
- **A collection parent applies only to projects being created.** Dependency-Track resolves `parentName`
  solely when it auto-creates the project; for one that already exists the field is read and ignored, with
  no error. Re-parenting an existing portfolio needs `PATCH /api/v1/project/{uuid}` from an administrative
  job.

**One project per Go module.** A Go repository with a `go.mod` at its root gets one BOM and one project,
as before. A repository with no `go.mod` at its root but modules below it, such as several services or
Lambda functions side by side, gets one BOM per module instead. They are written to
`modules/<module directory>/bom.json` under the report directory and uploaded as follows:

- Each module is uploaded as its own project. It is named after its module path, normalised like any
  name (`github.com/org/repo/api` becomes `github.com-org-repo-api`). Its version comes from its BOM, and
  `isLatest` follows the rules above.
- Every module project is created under one project for the repository, which keeps them together.
  The repository project is named after the repository: Azure DevOps' `Build.Repository.Name`, GitLab's
  `CI_PROJECT_NAME`, or the repository part of GitHub's `GITHUB_REPOSITORY`, else the directory.
  `DEPENDENCY_TRACK_PROJECT_NAME` overrides that name.
- The repository project is versionless and holds no component of its own. The uploader creates it, or
  keeps it, with a component-free BOM before the first module, because a child naming a parent that
  does not exist is refused. `DEPENDENCY_TRACK_PARENT_NAME` is where it is created, as for any project.
- An administrator may turn the repository project into a collection project, for example one that
  aggregates its latest children. The server then refuses BOMs for it, and the uploader takes that
  refusal to mean the project exists.
- A module directory is any directory holding a `go.mod`, nested modules included. Hidden directories
  (a `.go/` GOPATH, `.git/`), `vendor/`, `testdata/` and `node_modules/` are skipped. Each module is
  described by the same rules as a root module, except that a module with no `main` package is a
  library and takes `cyclonedx-gomod mod`.
- Two modules that declare the same module path, or a module BOM with no name, fail the job before
  anything is uploaded. A module the server refuses does not stop the others, and the job fails at the
  end, naming it. `DEPENDENCY_TRACK_PROJECT_VERSION`, when set, is every module's version.

`make test ONLY=cyclonedx-main-detection` holds the generator's side, and `make test ONLY=dependency-track`
the uploader's.

Verified against Dependency-Track `4.14.x` and `5.0.5`: the upload endpoint, its multipart parameters and
its authentication header are identical across both, so one code path serves them.

### Basic Checks

Every pipeline includes **basic checks** that run in parallel with linting during the **Code Check** stage. These checks verify:

1. **Rebase verification** — the PR/MR branch is rebased on top of the target branch (usually `main`). `REBASE_CHECK` (a pipeline, variable-group or CI/CD variable, or on GitHub Actions the `rebase_check` input of the basic-checks action) sets how a branch behind the target is held: `enforce` fails with clear instructions to rebase, `warn` reports it and passes, `off` skips the check. Azure DevOps defaults to `warn`, because its pull request build already runs on the merge with the target and a conflict blocks that merge on its own; failing there made every open pull request rebase, and lose its approvals, after each merge. GitLab CI and GitHub Actions default to `enforce`, because their check judges the branch alone. Under `enforce` this keeps a linear commit history and prevents merge conflicts from reaching the test and delivery stages. On Azure DevOps, whose pull request build checks out the merge commit `refs/pull/<id>/merge` (which always contains the target branch), the check judges the pull request's own source commit (`System.PullRequest.SourceCommitId`, else that merge commit's second parent), fetches the target branch with the job's `System.AccessToken` passed through the environment, and fails rather than passes when it cannot fetch the target or resolve either commit. GitLab's merged results pipelines and merge trains run on such a merge commit too, so there the check judges `CI_MERGE_REQUEST_SOURCE_BRANCH_SHA`, and in an ordinary merge request pipeline `HEAD`, which is the merge request's own commit; it fails the same way when it cannot fetch the target or resolve either commit.
2. **Changelog validation** — every branch carries its own changelog entry. Which form is required depends on the repository's layout, and the check decides by looking for a `.chlog.yaml` / `.chlog.yml`, or a `.changes/unreleased/` directory, at the root:
   - **[chlog](https://github.com/luizjhonata/chlog) repositories** — an ordinary branch must **add a new fragment** under `.changes/unreleased/`, and the failure message quotes the `chlog new --kind <Kind> --body "<description>"` that writes one. A `bump/*` or `chore/bump-*` branch carries no fragment — `chlog merge` has already folded the pending ones into `CHANGELOG.md` — so on those the requirement flips to an updated `CHANGELOG.md`.
   - **Every other repository** — the `CHANGELOG.md` file must be modified and the new entries must be placed under the `[Unreleased]` section. If entries appear below an existing version section (e.g., due to an erroneous rebase), the pipeline fails with instructions to fix the placement.

   Either way the check is skipped when the branch HEAD is already an ancestor of the target branch, since a branch that is already merged has nothing left to gate.

   **Automation branches** (`chore/autoupdate-*` by default, `$AUTOUPDATE_BRANCH_PREFIX` to change it) are held to a different requirement: **a new entry, or one already pending on the target branch.** [autoupdate](https://github.com/rios0rios0/autoupdate) deliberately does not restate an entry the target branch already records as pending — it runs unattended on a schedule against the same repositories, so without that check yesterday's bullet is written again verbatim on every run until a release moves it away. A correct scheduled dependency PR therefore carries no fragment and no `CHANGELOG.md` edit, and the strict rule above failed it. This is not a blanket skip: nothing added **and** nothing pending still fails, because then the change is written down nowhere. Only `.yaml`/`.yml` files count as pending, so a `.gitkeep` holding the directory open is not mistaken for an entry.

   **Dependency-bot branches** (`dependabot/*`) are exempt **outright** — no fragment, no `CHANGELOG.md` edit, no condition. The asymmetry with the automation branches above is deliberate: autoupdate *can* write an entry and merely declines to restate a pending one, while Dependabot cannot write one at all. Its branches carry a read-only token, so nothing running on them can commit a fragment back, and auto-appending one would mean a `pull_request_target` job holding a write credential on a bot branch. [autoupdate](https://github.com/rios0rios0/autoupdate) is not a substitute either: it deliberately skips SHA pins, and a SHA pin with a trailing `# vX.Y.Z` comment is exactly what a Dependabot `github-actions` update advances. Without this exemption a repository that adopts the stage makes every Dependabot pull request permanently red and loses the only mechanism that keeps its action pins current.

   **The weekly documentation refresh** (`chore/config-and-docs-refresh`, opened by [config-automation](https://github.com/rios0rios0/config-automation)) needs no entry, because an entry would make [AutoBump](https://github.com/rios0rios0/autobump) release the repository. It is exempt only while **every** file it changes is one the refresh may commit: the root `README.md`, `CONTRIBUTING.md`, any `AGENTS.md` or `CLAUDE.md`, the agent guidance under `.claude/` and `.github/`, and the root `.gitignore`; the exact patterns are in `global/scripts/shared/changelog-check.sh`. A fix, a dependency or a workflow pushed onto that branch needs its entry, and so does the same documentation on any other branch. The job prints the files it exempted, or the ones that need the entry, and an entry the pull request does carry is validated as usual.

   None of these exemptions extends to human branches, whose documentation changes need an entry too. "Something was already pending" is a defence only for a producer that actually compared before deciding; for a person who forgot the entry it is a coincidence, and catching that is the point of the check.

   The rule is implemented four times — once inline per platform template, plus the standalone `global/scripts/shared/changelog-check.sh` — because `quality:basic-checks` runs in a minimal image holding only the consumer's repository and cannot reach this repository's scripts. `.github/tests/test-basic-checks.sh` extracts the script each template runs and holds all four to the same fixtures, so the copies cannot drift apart quietly.

### Test Pyramid

Every pipeline with a test stage, except that of a site without a build, runs a **test-pyramid check** on pull requests: `tests > test:pyramid`
on GitHub Actions, `test:pyramid` on GitLab CI (merge requests) and Azure DevOps. It answers one
question: **does this pull request worsen the shape of the test suite?** Every test case of the
target branch (the merge base) and of the pull request is put in a tier — unit, integration,
functional or e2e — and the two suites are compared. Nothing is built or run: both trees are read
with git, so the job takes seconds, and the same two commits always give the same verdict.

#### The rules, by the book

| Source | What it says | Used as |
|---|---|---|
| [Software Engineering at Google](https://abseil.io/resources/swe-book/html/ch11.html), ch. 11 (2020) | "around 80% ... unit tests ... 15% ... integration tests ... 5% end-to-end tests", by test-case count, "a very rough guideline"; functional, end-to-end and system tests share the large scope | the default reference mix, `80/15/5` |
| [Google Testing Blog](https://testing.googleblog.com/2015/04/just-say-no-to-more-end-to-end-tests.html) (2015) | "As a good first guess, Google often suggests a 70/20/10 split" | the looser alternative, `mix 70/20/10` |
| [Martin Fowler](https://martinfowler.com/bliki/TestPyramid.html), [Ham Vocke](https://martinfowler.com/articles/practical-test-pyramid.html), [Mike Cohn](https://www.mountaingoatsoftware.com/blog/the-forgotten-layer-of-the-test-automation-pyramid) | "many more low-level UnitTests than high level BroadStackTests"; "the more high-level you get the fewer tests you should have" — no numbers | the shape rule |

Two rules, and a ratchet over each:

- **Shape** — no tier holds more test cases than every tier below it combined. It is measured against
  the sum of the lower tiers, not the tier right below, so a project that has no functional tier is
  not condemned for a tier it does not use (an inverted suite is Google's "ice-cream cone").
- **Mix** — the suite stays within the reference mix at two boundaries: integration and above
  (20% by default), and functional plus e2e (5%). Each allowance is rounded up to a whole test, so a
  small suite is never failed for holding one integration test. `mix off` judges the shape alone.
- **Ratchet** — a pull request fails only for what it **worsens**: a tier's excess over the tiers
  below it that grows, or a boundary's share that grows while the suite is past it. A target branch
  that already breaks a rule does not hold every later pull request hostage; a pull request may leave
  it as it is, or improve it.

The verdict names the shape too: `pyramid`, `ice-cream cone`, `hourglass` (thin integration tier,
large share past the mix — Google's other anti-pattern) or `top-heavy`.

#### The four tiers, decided deterministically

The tiers are ordered by **scope** — how much of the system a test exercises — and defined by the
boundary a test crosses, not by what it is called (Microsoft's [L0–L4](https://learn.microsoft.com/en-us/devops/develop/shift-left-make-testing-fast-reliable)
call a test with SQL "functional" where Google calls it "integration", so names cannot decide):

| Tier | Exercises | By the book |
|---|---|---|
| unit | one unit, in one process, no I/O | Google small/narrow, Bazel `small`, Microsoft L0/L1 |
| integration | a unit with a real collaborator beyond its process: a database, a container, a server on localhost | Google medium, Fowler's narrow integration test, Microsoft L2 |
| functional | the application booted and driven through its public interface, below the UI | Fowler's subcutaneous test, Microsoft L3 |
| e2e | the whole system through its outermost interface: a UI, a browser, a device | Fowler's broad-stack test, Google large, Microsoft L4 |

Each test file is in **one** tier, decided by the first of these that says anything:

1. a path rule of the target branch's `.test-pyramid` (first match wins, and may lower a tier);
2. **evidence** in the file — the highest tier it *declares* (the build tag, test category or marker
   the test runner selects on) or *crosses* (a browser driver, an in-process HTTP client of the
   application, a container); a test double never raises a tier;
3. its **path** — the language's naming conventions, then the shared ones, whole words only:
   `e2e/` or `acceptance/` anywhere, but `integration` and `functional` — ordinary package names
   too — only beside "test" (`integration-tests/`, `MyApp.IntegrationTests/`, `tests/integration/`),
   and a file name's token or suffix (`*_integration_test.*`, `*.e2e.ts`, `*IntegrationTest.*`);
4. otherwise, unit.

| Language | Test cases counted | Declarations | Signatures (examples) |
|---|---|---|---|
| Go | `func Test…`, suite methods; not `TestMain` | `//go:build integration` / `functional` / `e2e` (paths are not read) | Testcontainers, dockertest → integration; httpexpect → functional; chromedp, rod → e2e |
| Python | `def test…` | `@pytest.mark.integration` / `functional` / `e2e`; `medium` / `large` sizes; `django_db` | Testcontainers → integration; FastAPI's `TestClient`, Django's client → functional; Playwright, Selenium → e2e |
| Java/Kotlin | `@Test`, `@ParameterizedTest`, …; Spock features | `@Tag("integration")`, JUnit 4 categories; `src/integrationTest/`, `*IT.java` | `@SpringBootTest`, Testcontainers → integration; MockMvc, WebTestClient, RestAssured → functional; Selenium, Playwright → e2e |
| JavaScript/TypeScript | `it(…)`, `test(…)`, `.each`; not `describe` | `@group integration`; `*.int.test.*`; `cypress/e2e/`, `playwright/` (not `cypress/component/`) | Testcontainers → integration; supertest → functional; Playwright, `cy.visit`, WebdriverIO → e2e |
| PHP | PHPUnit `test…` methods, `@test`, `#[Test]` (once each); Pest | `@group`, `#[Group]`; `tests/Feature/` → functional | `RefreshDatabase` → integration; `$this->getJson()`, `WebTestCase` → functional; Dusk, Panther → e2e |
| Ruby | `it`, `specify`, `scenario`; Minitest | `type: :request` / `:system`; `spec/system/`, `spec/requests/` | Rails `IntegrationTest` → functional; Capybara `visit` → e2e |
| .NET | one per test method, however many attributes | `[Trait("Category", "Integration")]`, NUnit and MSTest categories; `*.IntegrationTests/` | Testcontainers → integration; `WebApplicationFactory` → functional; Playwright → e2e |
| Dart/Flutter | `test(…)`, `testWidgets(…)`, `blocTest(…)` | `@Tags(['integration'])`; `integration_test/` → e2e | `package:integration_test`, Patrol → e2e |
| Terraform | each `run` block, each Terratest test | `mock_provider` or `command = plan` → unit, any other run → integration; `tests/e2e/` → e2e | Terratest `InitAndApply` → e2e |

The full rules are data in `global/scripts/tools/test-pyramid/internal/domain/entities/profiles.go`,
each pinned by a unit test. The report records, for every test file of both trees, its tier and the
rule that put it there (`<language>-target.tsv`, `<language>-pull-request.tsv`).

#### Where it runs, and why

A job of its own in the **tests stage**, beside `test:all` — neither inside `basic-checks` nor
inside `test:all`:

- `basic-checks` is change hygiene: language-agnostic, pure git plumbing in a minimal image that
  never fetches this repository's scripts. A check that knows every language's test conventions is
  a different concern, and inlining it there four times over is not maintainable.
- `test:all` *executes* the suite; this *judges its shape*, with no build. Folding it in would make
  one red check mean two things, and `test:all` also runs on the default branch, where there is no
  pull request to judge.
- Not the code-check stage either: a failed code-check job stops the security and test stages, so
  the very pull request that changed the tests would get no test results. In the tests stage it
  costs no wall-clock time — `test:all` is the long pole — and it still blocks delivery.

#### Advisory first, and the target branch decides

The check reports a worsened pyramid — in the log, a warning annotation, the job summary and the
`test-pyramid` report — and **passes**, until the target branch's `.test-pyramid` says
`blocking true`. The policy is read from the **target branch**, never from the pull request, so a
pull request cannot turn blocking off, or reclassify its own tests, to get past the rules it is
judged by; a change to the file applies once it is merged, and the pull request that makes it is
only checked for being valid. `TEST_PYRAMID_BLOCKING: 'true'`, a CI/CD variable on GitLab or a
pipeline variable on Azure DevOps, makes the check blocking whatever the file says.

```text
# .test-pyramid, at the repository's root. A comment is a line of its own.
blocking true
# unit / integration / functional+e2e, by test-case count; `off` judges the shape alone
mix 80/15/5
# the suites to judge, instead of the one the pipeline names
languages go javascript
# path rules, `<tier> <regular expression>`, the first match winning; `ignore` leaves a file out
e2e ^qa/
ignore ^benchmarks/
```

An unknown setting, a value it does not take or a setting given twice is an error, never a setting
quietly ignored; a `#` after a setting is part of its value, since a path rule may need one. Locally, `make test-pyramid` (`common.mk`, with the language from your language
fragment) judges the committed branch against `TARGET_BRANCH`.

### OWASP Dependency-Check and the NVD Database

The Java `sca:dependency-check` job scans dependencies against a local copy of the [NVD](https://nvd.nist.gov/) (~350,000 CVE records). Building that copy is the only slow part of the job, and the NVD API rate limits it **per source IP**: 5 requests per rolling 30 seconds anonymously, 50 with an API key. Hosted CI runners share their egress IPs with every other project on the platform, so an unauthenticated first run spends most of its time in `429` backoff.

**Set `NVD_API_KEY`.** Request a free key at [nvd.nist.gov/developers/request-an-api-key](https://nvd.nist.gov/developers/request-an-api-key), then expose it to the pipeline:

| Platform       | How to provide it                                                                  |
|----------------|------------------------------------------------------------------------------------|
| GitHub Actions | Repository secret `NVD_API_KEY`; the wrapper workflows already forward it           |
| GitLab CI      | Masked CI/CD variable `NVD_API_KEY`                                                 |
| Azure DevOps   | Pipeline variable (or variable group) `NVD_API_KEY`                                 |

Without a key the scan still works: it falls back to NIST's gzipped [JSON data feeds](https://nvd.nist.gov/vuln/data-feeds), which are not rate limited, and logs a warning. A key is still recommended — it is faster and keeps findings fresher.

The database is cached at `.owasp/` on every platform and reused for 24 hours before Dependency-Check refreshes it, so the usual run is an incremental update rather than a rebuild. On GitHub Actions the cache key rotates daily and falls back to the most recent snapshot; note that a cache written on a PR branch is visible only to that branch, so the snapshot every PR restores from is the one written by the default branch. The API only tops up a snapshot completed in the last seven days (`NVD_API_MAX_AGE_DAYS`); an older one is refreshed from the data feeds instead, in a few minutes, because its delta can be most of the NVD. The job is capped at 45 minutes on all three platforms.

**A scan that writes no report, or a report recording an exception, fails the job.** The database counts as complete, and is cached, only when Dependency-Check wrote `dependency-check-report.json` with nothing under `scanInfo.analysisExceptions`. A build that sets `failOnError=false` exits 0 when the NVD download fails, having scanned nothing or scanned against a partial database; that run now fails instead of passing, and its database is not cached. Remove `failOnError=false` from your Dependency-Check configuration. A build that fails on findings (`failBuildOnCVSS`) still fails, but its database is kept, so the next run only fetches the update.

Optional environment variables:

| Variable                    | Default                                             | Purpose                                                              |
|-----------------------------|-----------------------------------------------------|----------------------------------------------------------------------|
| `NVD_API_KEY`               | *(unset)*                                           | Authenticates against the NVD API, raising the rate limit tenfold     |
| `NVD_DATAFEED_URL`          | NIST's public feeds when no key is set              | Points at a self-hosted [`vulnz`](https://github.com/jeremylong/open-vulnerability-cli) mirror; `{0}` expands to each year |
| `NVD_VALID_FOR_HOURS`       | `24`                                                | How long a cached database is reused before refreshing               |
| `NVD_API_MAX_AGE_DAYS`      | `7`                                                 | Oldest cached database the API tops up; an older one is refreshed from the data feeds |
| `DEPENDENCY_CHECK_DATA_DIR` | `./.owasp`                                          | Where the CVE database lives — this is the directory to cache        |

### Language-Specific Tools

#### Go Tools

| Tool                | Purpose                             | Script Location                                    |
|---------------------|-------------------------------------|----------------------------------------------------|
| **golangci-lint**   | Go linting suite                    | `global/scripts/languages/golang/golangci-lint/`   |
| **Go Test Runner**  | Comprehensive testing               | `global/scripts/languages/golang/test/`            |
| **CycloneDX**       | SBOM generation                     | `global/scripts/languages/golang/cyclonedx/`       |
| **Migration order** | goose migration order, per PR       | `global/scripts/languages/golang/migration-order/` |

**The Go checks block.**

- A golangci-lint or govulncheck failure fails a Go pipeline on all three platforms.
- govulncheck fails on a vulnerability the code **calls**. A vulnerability only in a package the code imports, or a
  module it requires, is listed in the log but does not fail the job. The verdict is read from the report, because
  `govulncheck -json` exits 0 whatever it finds.
- A Hadolint finding fails it on GitHub Actions and GitLab CI. Azure DevOps keeps Hadolint advisory,
  like the platform's other shared SAST templates, for every toolchain.
- golangci-lint gives up after `30m` by default. On a busy self-hosted runner, raise it with
  `GOLANGCI_LINT_TIMEOUT` (for example `45m`).
- Exit code 4 means the time ran out, not that anything was found.
- A test under `//go:build integration` is linted only with the `integration` build tag, which
  `GOLANGCI_LINT_BUILD_TAGS=integration` passes to the lint. A project can set `run.build-tags` in
  its own `.golangci.yml` instead, which works on every platform. The variable is empty by default
  for now, so no project's lint changes until it opts in. It becomes `integration` once every
  project lints clean with it.

**A project's own `.golangci.yml`** is merged onto the shared configuration, and the result is
checked with `golangci-lint config verify` before the lint runs, so an invalid key fails with its
name. From a version 2 file, every section arrives:

- `linters.enable` and `formatters.enable` add to the shared lists.
- `linters.disable` is written, and its linters leave `enable`. That is what turns off a linter of
  v2's default set, such as `errcheck`.
- `linters.default` is the project's.
- `linters.settings`, `formatters.settings` (its goimports `local-prefixes`, say), `run`, `issues`,
  `output` and `severity` are deep-merged. The project's keys win, and a list replaces the shared
  one.
- In `linters.exclusions` and `formatters.exclusions`, the project's `rules`, `paths`,
  `paths-except` and `presets` are added to the shared ones, never replacing them.
- The lint's own flags still win: `--timeout`, `--max-issues-per-linter` and `--max-same-issues`.

A version 1 file contributes `linters.enable`, `linters.disable` and `linters-settings` only, because
its other sections mean something else in version 2. `golangci-lint migrate` converts it.
`make test ONLY=yaml-merge` holds the merge.

##### Goose Migration Order (`quality:migration-order`)

Every Go pipeline fails a pull request whose new [goose](https://github.com/pressly/goose) migration
is not newer than the newest migration its target branch already holds in the same directory. goose
refuses to apply a migration older than the version a database has reached ("found N missing
migrations before current version"). Two branches that each name a migration when they start, and
merge in the opposite order, leave exactly such a file behind. Review does not see it, and neither
do the tests, which migrate an empty database. The first deploy after the second merge stops at the
migrations, and the service does not start until the file is renamed. On the pull request, the
rename costs nothing.

- **Pull requests only**, on all three platforms: `code-check > quality:migration-order` on GitHub
  Actions, `quality:migration-order` on GitLab CI (merge requests) and Azure DevOps. The verdict is
  relative to the branch being merged into, which the check fetches first, so a target that moved
  after the branch was opened is the one judged against.
- **No configuration.** A directory is a goose directory when one of its tracked
  `<version>_<name>.sql` files carries the `-- +goose Up` annotation, or one of its
  `<version>_<name>.go` files calls `goose.AddMigration...`. `testdata` and `vendor` trees are
  skipped. A repository without goose migrations passes in seconds, without fetching anything.
- **Each directory on its own**, because goose reads one directory at a time: a seeders directory
  is compared with its own newest migration, not with the schema's.
- **Versions as goose reads them**: the number before the first `_`, so timestamps
  (`20260101120000_`) and sequential numbers (`00042_`) both work, leading zeros included. Two new
  migrations sharing a version fail too, and a renamed migration is judged by its new name.
- **The fix** is to rename the file so its version is newer: a fresh timestamp
  (`date -u +%Y%m%d%H%M%S`) or, with sequential numbering, the next free number.

`GOOSE_MIGRATION_DIRS` (space-separated) checks the named directories instead of the detected ones,
and `none` turns the check off, for a service that runs goose with missing migrations allowed
(`goose.WithAllowMissing()`, `-allow-missing`) and applies an older file on purpose. Set it as a
pipeline variable on Azure DevOps or a CI/CD variable on GitLab CI. GitHub Actions does not hand a
caller's environment to a reusable workflow, so there it is read only from the runner's own
environment, such as a self-hosted runner's `.env` file. A named directory that holds no migration
fails the check rather than passing it unexamined.

Run it before pushing with `make migration-order` (`golang.mk`); `TARGET_BRANCH=<branch>` compares
with a branch other than the remote's default one.

#### Static Site Tools

| Tool               | Purpose                                              | Script Location                             |
|--------------------|------------------------------------------------------|---------------------------------------------|
| **html-validate**  | Invalid HTML                                         | `global/scripts/languages/static/html/`     |
| **stylelint**      | Unknown properties and values, invalid CSS           | `global/scripts/languages/static/css/`      |
| **browser checks** | Every page in Chromium, axe, Lighthouse for phones   | `global/scripts/languages/static/browser/`  |
| **actionlint**     | Mistakes in GitHub Actions workflow files            | `global/scripts/tools/actionlint/`          |

A project's own `.htmlvalidate.json` or `.stylelintrc.json` replaces the default configuration.

#### JavaScript / TypeScript Tools

| Tool         | Purpose                                                          | Script Location                                  |
|--------------|-------------------------------------------------------------------|--------------------------------------------------|
| **format**   | Prettier gate (`--fix` rewrites in place)                        | `global/scripts/languages/javascript/format/`    |
| **knip**     | Unused exports and unused files detection (advisory)             | `global/scripts/languages/javascript/knip/`      |

The `style:format` job is **blocking**, while `style:eslint` beside it is
advisory, and the difference is deliberate rather than an oversight.
`eslint-config-prettier` — which almost every JavaScript project installs —
switches off every ESLint rule that overlaps with Prettier, so the ESLint job is
silent about formatting by design. With no formatting job the two halves cancel
out and nothing checks it at all: a repository can hold a committed
`.prettierrc`, a curated `.prettierignore`, hundreds of unformatted files and a
green pipeline at the same time. A linter's findings need judgement, so it is
right that they do not fail a build; `prettier --write .` needs none.

A project with **no Prettier configuration and no `prettier` dependency is
skipped**, so adopting these workflows cannot fail a repository for a tool it
never chose. A project that does use it runs its OWN Prettier — the version in
its lockfile — because a formatter's output is the verdict, and a floating
resolve would reformat the whole tree on a major release nobody asked for.

> **Adopting this on an existing repository**: run `make format` (or
> `yarn format`) once and commit the result, in its own commit. Until then the
> job reports every file the formatter would rewrite, which on a repository that
> has never run it is most of them.

#### Dart / Flutter Tools

| Tool             | Purpose                                                    | Script Location                              |
|------------------|------------------------------------------------------------|----------------------------------------------|
| **setup**        | Installs the Dart or Flutter SDK from Google's archive      | `global/scripts/languages/dart/setup/`       |
| **format**       | `dart format` gate (`--fix` rewrites in place)             | `global/scripts/languages/dart/format/`      |
| **analyze**      | `dart analyze` with JUnit/JSON reports and a severity gate  | `global/scripts/languages/dart/analyze/`     |
| **test**         | Tests + coverage → JUnit, Cobertura and LCOV               | `global/scripts/languages/dart/test/`        |
| **unused**       | Unused code and unused file detection (`dart_code_linter`)  | `global/scripts/languages/dart/unused/`      |
| **sca**          | OSV-Scanner over `pubspec.lock` (Pub advisory database)     | `global/scripts/languages/dart/sca/`         |
| **build**        | Release artifacts (APK, AAB, web, exe, …)                   | `global/scripts/languages/dart/build/`       |
| **publish**      | pub.dev publication with validation gate                    | `global/scripts/languages/dart/publish/`     |

The toolchain is detected from the project's own `pubspec.yaml` — a `flutter:
sdk: flutter` dependency selects `flutter`, anything else selects `dart` — so
the same eight scripts serve a Flutter app and a pure Dart package. Override with
`DART_TOOLCHAIN=dart|flutter`.

The SDK is downloaded from `storage.googleapis.com` rather than pulled as a
Docker image, for the same reason every other tool here is installed natively:
Docker Hub rate-limits anonymous pulls, and a large SDK image is exactly what
trips that limit.

**A pinned Flutter is the Flutter every step runs.** When `FLUTTER_VERSION`
(`flutter_version` on GitHub Actions) names an exact version such as `3.50.1`,
the scripts use the first SDK they find that *is* that version -- the `flutter`
already on `PATH`, then `<install dir>/flutter-versions/<version>`, then
`<install dir>/flutter` (`DART_SDK_INSTALL_DIR`, `~/.local/share` by default)
-- and otherwise install it into `flutter-versions/<version>`, beside whatever
is already there. The version is read from the SDK's own
`bin/cache/flutter.version.json` (or the root `version` file older SDKs keep),
with `flutter --version --machine` as the fallback, and a version that cannot be
read does not count as the pin. The chosen SDK goes first on `PATH`, and the
setup step hands it to later steps the same way. When another Flutter was
found, one line says so:

```text
FLUTTER_VERSION is 3.50.1, but the Flutter at /home/runner/.local/share/flutter is 3.47.0; this job uses Flutter 3.50.1 from /home/runner/.local/share/flutter-versions/3.50.1.
```

Nothing already installed is changed: an SDK that is not the pin -- a runner's
own, one from `subosito/flutter-action`, one an earlier pin unpacked -- is left
as it is, and so are the `~/.local/bin` links other jobs may be running through.
Runner instances that share a `$HOME` may run Dart jobs at the same time, so an
SDK is downloaded and unpacked in a directory of the job's own and renamed into
place in one step: another job sees no SDK there or a whole one, and two jobs
that race to the same version each download it and keep whichever was renamed
first. Because nothing is ever deleted, a self-hosted runner keeps one directory
per version pinned on it (2.5 GB for Flutter 3.50.2 once it has run, from a
1.5 GB download); remove the ones no pipeline pins any more while no job is
running. Without a pin -- `FLUTTER_VERSION` unset, or not an exact version,
which is warned about -- nothing changes: the `flutter` on `PATH` is used,
whatever its version.

##### Dart & Flutter Tool Coverage

**Three tools in this repository's standard stack do not support Dart.** Each
gap is handled by a deliberate absence or substitution, not by a job that
silently checks nothing:

| Tool                       | Dart support                                                                 | What the pipeline does                                                                                  |
|----------------------------|------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------|
| **CodeQL**                 | ❌ No extractor ([dart-lang/sdk#52953](https://github.com/dart-lang/sdk/issues/52953)) | The `sast:codeql` job is **omitted** from every Dart template. `make sast` skips it with an explanation.  |
| **Semgrep** (registry)     | ⚠️ Engine parses Dart (experimental); registry publishes **zero** Dart rules — `p/dart` is a 404 and `r/dart` returns an empty `rules: []` | The job runs. The shared runner skips the unpublished pack instead of failing, and loads the **first-party Dart ruleset** shipped at `global/scripts/tools/semgrep/rules/dart.yaml`. |
| **OWASP Dependency-Check** | ❌ No pub analyzer                                                            | Replaced by **OSV-Scanner**, which queries the Pub advisory database directly.                            |
| **Semgrep** (engine)       | ✅ Experimental                                                               | Runs the language-agnostic packs plus the shipped Dart rules.                                             |
| **Gitleaks / Hadolint / ShellCheck** | ✅ Language-agnostic                                               | Run unchanged.                                                                                            |
| **SonarQube**              | ✅ First-party Dart analyzer (Server 10.7+/Cloud); community `sonar-flutter` on older servers | Both `sonar.dart.lcov.reportPaths` and `sonar.flutter.coverage.reportPath` are written, so either implementation finds the coverage. |
| **Dependency-Track**       | ❌ No BOM generator                                                           | **No SBOM job.** pub has no native CycloneDX generator (`package:sbom` emits SPDX only; `cdxgen` would need a Node.js toolchain), and the Trivy-backed generator was removed with Trivy. |

The shipped Semgrep ruleset covers the Dart and Flutter issues that are both
high-consequence and reliably expressible as a pattern — TLS verification
bypass via `badCertificateCallback`, WebView JavaScript and file-URL access,
shell and SQL injection through string interpolation, weak randomness for
security-sensitive values, and secrets written to `SharedPreferences`. Style and
correctness lints are deliberately left to `dart analyze`, which does them
better with the project's own `analysis_options.yaml` deciding what counts.

Because CodeQL is absent, `dart analyze` carries more weight here than the
equivalent job does in other pipelines. Its gate is therefore configurable:
`DART_FATAL_WARNINGS` (default `true`) and `DART_FATAL_INFOS` (default `false`,
since that is where every lint lands).

#### Terraform / Terra Tools

| Tool             | Purpose                                              | Script Location                                       |
|------------------|------------------------------------------------------|-------------------------------------------------------|
| **order-check**  | File-ordering checker/auto-fixer (see below)         | `global/scripts/languages/terraform/order-check/`     |
| **tftest-gen**   | Smoke-test generator for single-module repos         | `global/scripts/languages/terraform/tftest-gen/`      |
| **terra-test**   | `terraform test` runner over module test suites      | `global/scripts/languages/terraform/terra-test/`      |
| **validate**     | `terraform validate` over root modules (opt-in)      | `global/scripts/languages/terraform/validate/`        |

`order-check`, `tftest-gen`, `var-catalog` and the terra-test tier's generic coverage report (`terra-test/coverage/`) are standard-library-only Go helpers, built from the pipelines checkout on every run through `global/scripts/shared/go-helper.sh`: they need a Go at least as new as the `go` directive of the root `go.mod`, and nothing else. Every template that runs one provisions that Go (`make test ONLY=go-module-toolchain` holds it per job), `test:structural` included, since a consumer's `tests/structural.sh` is where `var-catalog --check` runs; running one locally -- `run.sh --fix`, the `tftest-gen` generator -- needs Go on `PATH`.

**Hadolint blocks the Terra pipeline**, as it blocks the Go one: a Dockerfile finding fails the run
on GitHub Actions and GitLab CI, and a repository with no Dockerfile passes. Azure DevOps keeps
Hadolint advisory, like the platform's other shared SAST templates, for every toolchain.

#### Argo CD Tools

| Tool           | Purpose                                                                                     | Script Location                                  |
|----------------|---------------------------------------------------------------------------------------------|--------------------------------------------------|
| **helm-lint**  | `helm lint` over every chart, once per `ci/*-values.yaml` scenario                          | `global/scripts/languages/argocd/helm-lint/`     |
| **render**     | `helm template` over every chart, once per scenario, into `build/reports/argocd-render/`    | `global/scripts/languages/argocd/render/`        |
| **schema**     | kubeconform, strict, over the rendered charts and `ARGOCD_MANIFEST_DIRS`                    | `global/scripts/languages/argocd/schema/`        |
| **Helm**       | Pinned, checksum-verified installer, run by the two runners that need it                    | `global/scripts/languages/argocd/helm/`          |
| **kubeconform**| Pinned, checksum-verified installer, run by `schema`                                        | `global/scripts/languages/argocd/kubeconform/`   |

#### MVP Hosting Providers

See [MVP Hosting & Deployment](#mvp-hosting--deployment) for the ranked comparison and usage.

| Provider       | Deploys via                             | Script Location                        |
|----------------|-----------------------------------------|----------------------------------------|
| **Cloudflare** | `wrangler` (Pages or Workers)           | `global/scripts/deploy/cloudflare/`    |
| **Vercel**     | `vercel` CLI                            | `global/scripts/deploy/vercel/`        |
| **Render**     | REST API (polled to a terminal state)   | `global/scripts/deploy/render/`        |
| **Netlify**    | `netlify-cli`                           | `global/scripts/deploy/netlify/`       |
| **Fly.io**     | `flyctl` (delivered image or remote build, no local Docker) | `global/scripts/deploy/flyio/` |

##### File-Ordering Standard (`order-check`)

Dense Terragrunt monorepos keep their `*.hcl` / `*.tf` files in a consistent order. The `order-check` job runs in the **Code Check** stage of the `terra` and `terraform` pipelines (all three platforms) and enforces:

- **`environments/**/root.hcl`** — `dependency` blocks and the `inputs` block ordered ascending by dependency number (the `environments/NN_` prefix).
- **`stacks/*/variables.tf`** — a `// SET ON .HCL` section before a `// SET ON .ENV` section; dependency-derived variables ordered by dependency number inside `.HCL`.
- **`**/providers.tf`** (stacks + modules) — `required_providers` and `provider` blocks ordered heaviest → lightest (cloud → data → orchestration → network → utility → trivial like `random`/`null`/`local`).
- **`stacks/*/outputs.tf`** — outputs ordered to follow the declaration order of the modules/resources their `value` references in `main*.tf` (a resource named in a description does not count).
- **dead inputs** — every `inputs = {}` key (in a `root.hcl` or a leaf `terragrunt.hcl`) must be declared as a `variable` in the target stack. An undeclared input is dead code: Terraform silently drops the `TF_VAR_` Terragrunt exports for it, so the value is passed and never read. These are **reported only, never auto-removed** — the finding names the exact keys so you can delete them before pushing.
- **argument order** — inside every `variable` and `output` block of every `.tf` file (stacks, modules, a single-module repository's root alike), the arguments follow the [Terraform style guide](https://developer.hashicorp.com/terraform/language/style): a variable takes `type`, `description`, `default`, `sensitive`, then its `validation` blocks; an output takes `type`, `description`, `value`, `sensitive`. The guide leaves the other arguments unordered, so they follow `sensitive` in the order each block's reference lists them (`nullable`, `ephemeral`, `const`, `deprecated` for a variable; `ephemeral`, `depends_on`, `deprecated` for an output, whose `precondition` blocks come last). An argument the rule does not know is never moved, and a comment directly above an argument moves with it. The declarations in a `.terraform-var-catalog.hcl` are held to the same order; the `variables-shared.tf` files `var-catalog` generates from them are not checked, so after a `--fix` that rewrites the catalog, regenerate them with `var-catalog/run.sh`.

```hcl
variable "image_tag" {
  type        = string
  description = "The image tag to deploy."
  default     = "v1.0.0"

  validation {
    condition     = length(var.image_tag) > 0
    error_message = "The image tag must not be empty."
  }
}

output "endpoint" {
  description = "The service's public endpoint."
  value       = module.service.endpoint
}
```

```bash
# check (CI gate; writes build/reports/junit-order-check.xml)
"$SCRIPTS_DIR/global/scripts/languages/terraform/order-check/run.sh"

# auto-sort, then re-align with your formatter
"$SCRIPTS_DIR/global/scripts/languages/terraform/order-check/run.sh" --fix
terra format   # or: terraform fmt -recursive && terragrunt hcl format
```

The provider ranking and path exclusions can be overridden per-repo with an optional `.terraform-order.json` in the repo root:

```json
{
  "provider_order": ["azurerm", "helm", "kubernetes", "random"],
  "ignore": ["modules/legacy/**"]
}
```

Only a Go at least as new as the root `go.mod`'s `go` directive is required (no Terraform binary): the checker is a Go helper built from the pipelines checkout on every run, and the CI templates provision Go for its job. The `--fix` rewriter is round-trip-safe: it only reorders existing blocks and arguments, and leaves any file or block it cannot parse cleanly untouched (a block whose arguments it cannot read is a warning, not a failure). Dead inputs are the one exception to `--fix` — they are reported but never deleted, since removing content would break that invariant. Moving an argument past one whose value spans several lines changes which attributes `terraform fmt` aligns together, so run the formatter after `--fix`, as above.

### Usage Examples

#### Run Security Scanning Locally (via Makefile)

```bash
make setup      # Clone/update pipelines repo
make lint       # Run golangci-lint
make test       # Run Go tests with coverage
make security   # Run all security tools (CodeQL, Gitleaks, Hadolint, Semgrep)
```

#### Configure Go Linting Globally

```bash
# Symlink the shared golangci-lint config for IDE integration
SCRIPTS_DIR=$HOME/Development/github.com/rios0rios0/pipelines
ln -s $SCRIPTS_DIR/global/scripts/languages/golang/golangci-lint/.golangci.yml ~/.golangci.yml
```

`make lint` runs with `--fix`: the formatters (goimports, golines) and the linters' suggested fixes
rewrite what they can in place, and golangci-lint reports only what is left. CI lints without
`--fix` and fails on every one of those findings, so a `--fix` run that rewrote a file fails too,
naming each file it rewrote (`fixed: <path>`): review the changes, commit them, and run the lint
again, which then passes. Both runs reach the same verdict about the same code, and the fixes stay
in the working tree. `.github/tests/test-golangci-fix-verdict.sh` holds that in place.

nolintlint fixes an unused `//nolint` directive by deleting the
whole comment it sits in. The shared config therefore leaves that finding alone on any line that also
carries a scanner's allow marker (`//gitleaks:allow`, `// nosemgrep`, `ggignore`), so a fixture such
as `"..." //nolint:gosec //gitleaks:allow` keeps its marker even though gosec never runs on tests.
`.github/tests/test-golangci-scanner-markers.sh` holds that in place.

`run.sh` uses a `golangci-lint` that reports the pinned version (`GOLANGCI_LINT_VERSION` in
`global/scripts/shared/pinned-versions.sh`): the one on `PATH` first, then `./bin/golangci-lint`.
Otherwise it downloads the pinned release, verifies its checksum and installs it into `./bin`. Each
run downloads and extracts in its own `mktemp -d` directory, removed when the run ends, and renames
the binary into place, so concurrent runs on one host never touch each other's files. Before linting
it logs the Go the binary was built with next to `go env GOVERSION`, and it stops when the toolchain
is on a newer Go minor line: golangci-lint supports Go versions up to the one it was built with. A
newer patch release is not stopped, because the build Go does not predict it -- golangci-lint 2.13.2
and 2.14.0 were both built with go1.27.0, and only 2.13.2 fails on go1.27.2. When a run fails with
`could not load export data`, the script says so: the `typecheck` errors are a tooling mismatch, and
the fix is to bump the pin. `.github/tests/test-yaml-merge.sh` holds all of this in place.

## MVP Hosting & Deployment

The `50-deployment` stage ships ready-made jobs for the five platforms most worth using to host an
MVP cheaply. Each provider is wired identically on **GitHub Actions**, **GitLab CI** and **Azure
DevOps**, and all three delegate to one shared script under `global/scripts/deploy/<provider>/`, so
the deploy behaves the same wherever the pipeline runs.

### The Top 5, Ranked

Ranked by a composite of the three dimensions below, weighted for the MVP case: **price 50%,
reliability 30%, popularity 20%**. Each dimension is scored separately so the ranking can be
re-derived under different weights. Figures verified August 2026 — free tiers in this market change
often, so treat the vendor's own pricing page as authoritative before committing.

| # | Platform | Free tier (price) | Reliability | Popularity | Best for |
|---|----------|-------------------|-------------|------------|----------|
| **1** | **Cloudflare** Pages + Workers | **Best.** Permanently free, **commercial use allowed**, bandwidth **unmetered** on Pages. Workers: 100k req/day, 10ms CPU/invocation. D1 5 GB, R2 10 GB, KV 1 GB | **Best.** Global anycast edge, no cold starts, no sleep | 3rd of the frontend trio, rising | Static sites, SPAs, and APIs that fit the edge runtime |
| **2** | **Vercel** | Free Hobby: 100 GB transfer, 1M edge requests, 6k build min, 1M function calls. **Non-commercial only** — revenue means Pro at $20/seat/mo | Excellent; 45-min build cap, 1 concurrent build | **#1 — ~33% market share** | Next.js and frontend-first projects, pre-revenue |
| **3** | **Render** | Free web service: 512 MB RAM, 0.1 CPU. **Sleeps after 15 min idle** (30–60s cold start). Free Postgres **expires after 30 days**. Commercial use allowed | Good when warm; the sleep is the caveat | Moderate | Full-stack apps — the closest true **Heroku replacement** |
| **4** | **Netlify** | 300 credits/mo. Deploys cost 15 each, bandwidth 20/GB, compute 10/GB-hr, requests 2/10k. Roughly **20 deploys/month** if nothing else draws on it | Very good; mature platform | **#2 — ~19.5% market share** | Jamstack and content sites with infrequent deploys |
| **5** | **Fly.io** | **No free tier** (withdrawn 2024; new accounts get a 2-hour trial). ~**$2/mo** for shared-cpu-1x/256 MB — the cheapest always-on option here | Very good; ~35 regions | Moderate | Containers that **must not cold-start**: webhooks, bots, daemons |

**Picking one:**

- **Cloudflare** unless you have a reason not to. It is the only free tier here that is permanent,
  permits commercial use, and does not sleep — which is exactly the combination an MVP needs.
- **Vercel** if the project is Next.js and pre-revenue. Move to Cloudflare or pay for Pro *before*
  you turn on billing, not after.
- **Render** if you need a long-running server process and a database on a free tier, and can live
  with cold starts. Budget for the Postgres expiry at day 30 — it is a trial, not a free tier.
- **Fly.io** if ~$2/month is acceptable and cold starts are not. It is the only one that runs an
  ordinary `Dockerfile` across many regions.
- **Netlify** if you are already on it. Its free tier is now the tightest of the five.

Two things changed recently enough to catch people out: **Railway removed its free tier** (a one-off
$5 trial credit replaced it) and **Fly.io withdrew its permanent free allowance in 2024**. Neither is
a "free" option today, whatever older comparisons say.

### Usage

| Platform | Reference |
|----------|-----------|
| GitHub Actions | `rios0rios0/pipelines/github/global/stages/50-deployment/<provider>@main` |
| GitLab CI | `remote: '.../main/gitlab/global/stages/50-deployment/<provider>.yaml'` |
| Azure DevOps | `template: 'azure-devops/global/stages/50-deployment/<provider>.yaml@pipelines'` |

**GitHub Actions** — deploy to Cloudflare Pages after building:

```yaml
jobs:
  deployment-cloudflare:
    name: 'deployment > cloudflare'
    runs-on: 'ubuntu-latest'
    steps:
      - uses: 'rios0rios0/pipelines/github/global/stages/50-deployment/cloudflare@main'
        with:
          cloudflare_api_token: '${{ secrets.CLOUDFLARE_API_TOKEN }}'
          cloudflare_account_id: '${{ secrets.CLOUDFLARE_ACCOUNT_ID }}'
          project_name: 'my-mvp'
          build_command: 'npm ci && npm run build'
          output_directory: 'dist'
    if: "github.ref == 'refs/heads/main'"
```

**Gating a tag-triggered deploy.** If your CI skips its expensive jobs on tags — the usual optimisation, since the commit already passed on `main` — add `require-checks` ahead of the deploy. Nothing otherwise stops a tag cut from an untested or red commit, and the delivery job still runs because GitHub counts a skipped `needs:` as satisfied:

```yaml
    permissions:
      contents: 'read'
      checks: 'read' # not in the restricted default set
    steps:
      - uses: 'rios0rios0/pipelines/github/global/stages/50-deployment/require-checks@main'
        with:
          # the delivery job's own `needs:` list — one definition of "fit to ship".
          # Write the stage names as this repository publishes them: the gate matches a whole
          # trailing ` / ` segment, so it does not matter that GitHub records a check called
          # through a reusable workflow as `<caller job> / <callee job> / tests > test:all`.
          required_checks: |
            code-check > style:golangci-lint
            tests > test:all
      - uses: 'rios0rios0/pipelines/github/global/stages/50-deployment/render@main'
        # `render_service_name` names the service instead of identifying it, which suits a name
        # derived per environment (`api-staging` / `api-production`) — no per-environment secret,
        # and a stale name fails loudly where a stale id deploys the wrong service and reports
        # success. `render_service_id` still works and wins when both are given.
        with: { render_api_key: '${{ secrets.RENDER_API_KEY }}', render_service_name: 'api-staging' }
```

**On a branch, the jobs the deploy `needs:` decide.** When the deploy job `needs:` the jobs that run your checks, also pass `needs: "${{ toJSON(needs) }}"` to `require-checks`. A branch run verifying its own commit then requires every one of those jobs to have finished `success` and reads no check runs. The checks ran inside those jobs in the same run, and a check run is a separate record that GitHub can update late. During one GitHub Actions incident, a finished job's check run read `in_progress` for almost an hour, and the gate refused a deploy whose every check had passed. A tag still reads check runs, because there the checks are skipped and the workflow that skipped them reports `success` anyway. So does a run verifying another `commit`, and any run when `needs` is left out. Every `<toolchain>-<provider>.yaml` here passes it.

**On a rollback, the tag's release can stand in for check runs that are gone.** GitHub deletes check runs when the repository's Actions retention ends ([since 2026-10-01](https://blog.github.com/changelog/2026-08-27-actions-retention-will-cover-checks-workflow-runs-and-statuses/)): after 90 days by default, and after as little as one where it was shortened. What an older tag has left is the `skipped` its own run records for each check it does not repeat, and the gate refuses that. So also pass `require-checks` the dispatch input the release guard takes, `allow_rollback: "${{ inputs.allow_rollback }}"`. A check recorded as `skipped` and as nothing else then passes when the tag's GitHub Release is immutable, a workflow of the repository cut it, and the tag is on the commit the run deploys. A check still recorded as failed, cancelled or pending, or not recorded at all, refuses the run as ever, and so does one whose job name holds an expression, which GitHub records unevaluated for a job it skips. The action honours the input on a `workflow_dispatch` run of a tag only, and reading the release needs `contents: read` and `curl`. Every `<toolchain>-<provider>.yaml` here passes it; in a hand-written job, pass it only if your release is cut after the workflow that holds your required checks has succeeded. The `*-library.yaml` workflows here also release a tag that was pushed, on a run that skipped every check, so their releases prove nothing to this gate. A release does not prove every required check, so roll back only to one that has already run in production: "Rolling back on purpose", under [A Tag Older Than the Newest Release Is Not Deployed](#a-tag-older-than-the-newest-release-is-not-deployed), says why.

**GitLab CI** — add the include and set the CI/CD variables; the job self-gates on them:

```yaml
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/global/stages/50-deployment/render.yaml'
```

**Azure DevOps**:

```yaml
stages:
  - template: 'azure-devops/global/stages/50-deployment/flyio.yaml@pipelines'
    parameters:
      APP_NAME: 'my-mvp'
```

### A Tag Older Than the Newest Release Is Not Deployed

Every `<toolchain>-<provider>.yaml` deploys `production` from a tag run, and a tag run starts
whenever a tag is pushed, whoever pushes it and whatever version it names. One consumer's weekly
reconciliation job re-pushed the tags of bumps that had failed their gate and been superseded
(example-org/backend `2.1.0` and `2.1.1` after `2.1.2`), and each push started a production deploy
of a release weeks old. So `deployment > release-guard` runs before the deployment job and compares
the run's tag with the highest [SemVer](https://semver.org/) tag in the repository:

| The run's tag | Deployed? |
|---------------|-----------|
| the newest release, or a tag of equal precedence (a re-run, `v1.2.3` beside `1.2.3`) | yes |
| older than the newest release | **no**: the deployment job is skipped, and the guard's job summary and a warning annotation say why |
| older, on a `workflow_dispatch` run with `allow_rollback: true` | yes: a rollback, on purpose |
| a name that is not a SemVer version (`release-2026`, `app/1.2.3`), or the repository has no SemVer tag | yes, exactly as before |
| any, on a commit that is not in the default branch, when the caller sets `require_default_branch: true` | **no**, a rollback included |
| none: a branch run | yes, exactly as before |

Precedence is SemVer's own (section 11): `1.0.0` outranks `1.0.0-rc.1`, which `sort -V` and a plain
`git tag --sort=v:refname` both get backwards. The tags are listed from the remote with
`git ls-remote`, not read from the checkout, which holds only what CI fetched. A guard that cannot
list them reaches no verdict: its job fails and nothing is deployed.

It is a job of its own rather than a step of the deployment job, and it declares no
`environment:`. A refused tag therefore skips `deployment > <provider>` whole: no environment is
entered, no protection rule asks anyone to approve a rollback nobody requested, and GitHub records no
`production` deployment of the old tag. A step could only fail the deployment job after all three
had happened, or skip the remaining steps and leave a deployment record saying the old tag shipped.
On a branch run the guard runs no step and answers yes; it runs there at all because `require-checks`
wants every job the deployment `needs:` to have finished `success`.

**Only commits of the default branch.** A tag can be put on any commit, also on one that was never
reviewed or merged, and its run deploys that commit. `require_default_branch: true` refuses it:

```yaml
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/go-flyio.yaml@main'
    with:
      require_default_branch: true
```

The guard asks GitHub to compare the default branch with the tagged commit, and deploys only when
the branch holds it. It judges every tag, one that names no version included, and a rollback too: an
older release of the default branch is still in it. When GitHub does not answer there is no verdict,
the guard's job fails and nothing is deployed. The jobs before the guard run as before, so
`go-flyio.yaml` and `go-render.yaml` still push the tag's image to the registry. It is off by
default, because a repository that releases from a maintenance branch tags commits the default
branch never holds.

It stops **mistakes**, not a person who means to get around it. Whoever can push a branch can change
the workflow in that branch, take the input out, tag the commit, and still read the secrets the run
can read. Only GitHub's own rules close that: an environment that limits who and what may deploy, and
protected tags. A private repository has them only on a paid plan.

**Rolling back on purpose.** Declare a dispatch input and pass it through. The guard honours it on a
`workflow_dispatch` run only, so a constant `true` wired by mistake cannot reopen the hole:

```yaml
on:
  push:
    branches: [ 'main' ]
    tags: [ '*' ]
  workflow_dispatch:
    inputs:
      allow_rollback:
        description: 'Deploy this tag even though a newer release exists'
        type: 'boolean'
        default: false

jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/go-flyio.yaml@main'
    with:
      allow_rollback: ${{ github.event_name == 'workflow_dispatch' && inputs.allow_rollback }}
```

Then run the workflow by hand on the older tag: `gh workflow run default.yaml --ref 2.1.0 -f allow_rollback=true`.
GitHub runs the calling workflow as it is AT that tag, so a tag cut before the caller declared the
input cannot take it. While that commit's check runs are still on record, roll the release forward
instead: tag its commit with a new, higher version. Once they are gone the new tag is refused as
well, and what is left is to revert on the default branch and release again. Declare the input now,
so that later releases can be rolled back to.

**When the check runs are gone.** The deployment job's `require-checks` step asks for a successful
run of every `deployment_required_checks` name on the tagged commit, and GitHub deletes check runs
when the repository's Actions retention ends (90 days by default, and as little as one). A rollback
later than that finds only the `skipped` its own run has just recorded. The same `allow_rollback`
then lets the tag's GitHub Release stand in for such a check, on four conditions:

| The release must be | Because |
|---------------------|---------|
| immutable | its tag cannot have moved to another commit since. Only releases published after the setting was switched on are, so [turn it on](#turning-immutable-releases-on) before you need it |
| cut by `github-actions[bot]` | in the deployment workflows here, `delivery > release` cuts it with its job's token, on the default branch alone, once the workflow it `needs:` has succeeded. A person can cut a release of any commit |
| the published release of this very tag | a draft was never released, and another tag's release says nothing about this commit |
| of the commit this run deploys | a re-run keeps the commit it was created with, so one created before its tag was deleted and cut again would deploy the old commit on the new release. Dispatch the workflow again instead |

Otherwise the run is refused, and so is one with a required check still recorded as failed,
cancelled or pending, or not recorded at all, however good the release. Revert on the default
branch and release again instead. A required check whose job name holds an expression, such as
`tests > test:${{ inputs.extra_test_name }}`, counts as not recorded: GitHub does not evaluate the
name of a job it skips.

**Roll back only to a release that has already run in production.** A release does not prove every
required check. It proves the ones that block the workflow its release job waited for, and a job
that only reports, with a job-level `continue-on-error`, cannot stop a release. In `yarn.yaml`,
`security > sca:yarn-audit` is one: the release is cut although the audit failed. Naming it in
`deployment_required_checks` does make it block a tag's deployment, but once the check runs are gone
the gate cannot tell the release it blocked from any other, and accepts a rollback to it. Nor does a
release prove a check that runs outside that workflow, in a job of your own, or one the default
branch skipped too, and a release that another workflow of the repository publishes without waiting
for the checks proves none of them. None of this matters for a release that has run in production,
because the gate read the checks themselves when it first did. The log names every check the release
stood in for, and so does a warning on the run.

**Going forward again** after a rollback is the same dispatch on the newest tag,
`-f allow_rollback=true` included. The guard deploys the newest tag either way. The input is for its
check runs, which may be gone by then as well, and it changes nothing while they are still there.

The verdict comes from `global/scripts/deploy/release-guard/run.sh`, which reads the run's tag the
way GitHub Actions, GitLab CI and Azure DevOps each name it, so any of the three can call it
(`require_default_branch` alone asks GitHub, and works there only). Only the
six GitHub deployment workflows run it. The GitLab CI and Azure DevOps hosting templates deploy on
the default branch, or wherever a consumer includes them. The infrastructure deployments that do run
on a tag (GitLab CI's `k8s-deployment` and `sam` `deployment:prod`, Azure DevOps' Go and JavaScript
`deployment` stages) deploy to environments their consumers name, and adding the guard to them is
those consumers' decision. `make test ONLY=release-guard` holds the precedence, every verdict above,
the remote listing (against a fixture remote, offline), the default branch and the wiring of every deployment workflow.

### Credentials

Every provider reads its token from an environment variable and **never** takes it on the command
line. That is deliberate: argv is readable via `ps` for the process's lifetime on a shared or
self-hosted runner, and each job publishes `build/reports/deploy-<provider>/` as an artifact, so a
token on argv would also be written into `command.txt` and kept for the artifact's retention period.
Render, which publishes no CLI, is driven with `curl --config -` so its bearer token arrives on
stdin instead.

| Provider | Required | Optional |
|----------|----------|----------|
| Cloudflare | `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_PROJECT_NAME` (Pages) | `CLOUDFLARE_TARGET` (`pages`\|`workers`), `CLOUDFLARE_OUTPUT_DIRECTORY`, `CLOUDFLARE_BRANCH`, `CLOUDFLARE_PRODUCTION_BRANCH` |
| Vercel | `VERCEL_TOKEN`, `VERCEL_ORG_ID`, `VERCEL_PROJECT_ID` | `VERCEL_WORKING_DIRECTORY`, `VERCEL_COMMERCIAL`, `VERCEL_PLAN` |
| Render | `RENDER_API_KEY` + `RENDER_SERVICE_ID`, **or** `RENDER_DEPLOY_HOOK_URL` | `RENDER_POLL_TIMEOUT`, `RENDER_POLL_INTERVAL` |
| Netlify | `NETLIFY_AUTH_TOKEN`, `NETLIFY_SITE_ID` | `NETLIFY_OUTPUT_DIRECTORY`, `NETLIFY_DEPLOY_MESSAGE` |
| Fly.io | `FLY_API_TOKEN` | `FLY_APP_NAME`, `FLY_ORG`, `FLY_MACHINE_COUNT`, `FLY_CONFIG`, `FLY_STRATEGY`, `FLY_VERSION_BUILD_ARG`, `FLY_APP_VERSION`, `FLY_IMAGE`, `FLY_IMAGE_REGISTRY_USERNAME`, `FLY_IMAGE_REGISTRY_PASSWORD` |

**On GitHub Actions, `go-flyio.yaml` deploys the image `delivery > docker` pushed, not a second
build of it.** The deploy copies that image's linux/amd64 build from GHCR into `registry.fly.io/<app>`
with [`crane`](https://github.com/google/go-containerregistry) — registry to registry, no Docker
daemon — under a tag named after its digest, and deploys it by that digest:
`flyctl deploy --image registry.fly.io/<app>@sha256:…`. The artifact CI produced is the one that
runs, and Fly's remote builder is out of the deploy path: rebuilding the Dockerfile there took about
two of the two and a half minutes a deploy spent, and gave production an image with another digest.
Machines pull from Fly's registry rather than GHCR because they pull again on every restart, long
after the job token that reads GHCR has expired. The deployment job is granted `packages: read` to
pull the image, which asks a caller for nothing new: the delivery job already pushes with
`packages: write`. `deployment.json` names the image deployed and the delivered image it came from.

This changes what is deployed wherever `fly.toml` builds something other than the delivery job's
`.ci/stages/40-delivery/app.Dockerfile` — another Dockerfile, a build target, build arguments of its
own. Set `fly_build_from_source: true` to keep deploying what `fly.toml` builds
(`flyctl deploy --remote-only`).

Any platform does the same when `FLY_IMAGE` names an image already pushed, by digest, with
`FLY_IMAGE_REGISTRY_USERNAME` / `FLY_IMAGE_REGISTRY_PASSWORD` for the registry holding it (a public
image needs neither). GitLab CI and Azure DevOps build from source unless it is set: their deploy
templates are included on their own, after delivery templates that record no digest, so there is no
image to hand over automatically. The credentials go into a throwaway Docker configuration, removed
as soon as the copy is done, and reach `crane` on stdin, never on its command line.

Set `FLY_MACHINE_COUNT` to pin how many machines the app runs. Fly adds a spare machine the first
time it fills a process group, which is right for a stateless app and wrong for a process that is
not safe to run twice — an in-process event bus, an in-memory rate limiter, background workers with
no leader election. Such an app is silently *wrong* on two machines rather than broken, so nothing
reports it, and `min_machines_running` in `fly.toml` is a floor that cannot express a ceiling. A
count of `1` also passes `--ha=false` so the spare is never created in the first place.

On GitHub Actions, `go-flyio.yaml` also accepts `fly_app_name_var` / `fly_org_var` / `fly_machine_count_var` — the *name* of a
caller variable rather than a value — so one repository can deploy a differently-named app per
environment without spelling either name in a workflow file. A calling job cannot declare
`environment:`, so an environment-scoped variable has to be named by the caller and read inside the
job that has the environment; passing `vars.FLY_APP_NAME` as an input would silently resolve to the
repository-level value instead. A named variable that resolves to nothing fails the job.

Set `FLY_ORG` to have the Fly.io deploy **create the app when it does not exist yet** — `flyctl
deploy` does not create apps, so without it the first pipeline of every new environment is red for a
reason that is fixed by hand and never written down. It is opt-in because of what it costs in token
scope: an app-scoped deploy token (`flyctl tokens create deploy --app <app>`) cannot create apps, so
auto-creation requires an org-scoped token (`flyctl tokens create org --org <org>`) that manages
every app in the organisation. Leave `FLY_ORG` unset to keep the tighter app-scoped token, one per
environment, and create the apps deliberately.

`deployment > flyio` runs with that token, so `flyctl` and `crane` are never ones that the runner already
has. Each deploy downloads the pinned versions, compares them with their checksums and deletes them
afterwards. A runner that is kept between jobs still shares one machine with the jobs before. So keep
production's token away from it: give each environment the token of its own app, and send the deploy of a
tag to a runner that is thrown away. This needs `FLY_ORG` unset and both apps created:

```yaml
    with:
      runs_on: '["self-hosted"]'
      deployment_runs_on: "${{ github.ref_type == 'tag' && '[\"ubuntu-latest\"]' || '' }}"
      fly_app_name_var: 'FLY_APP_NAME'
    secrets:
      fly_api_token: "${{ github.ref_type == 'tag' && secrets.FLY_PRODUCTION_TOKEN || secrets.FLY_STAGING_TOKEN }}"
```

Keep the order of the two secrets. When production's is missing, a tag gets the token of staging, which
cannot touch the production app. The other way round, staging would get production's.

The app to create is named by `FLY_APP_NAME`, or by `app = "..."` in the committed `fly.toml` when
that variable is unset — the same two sources the deploy itself uses, so the configuration
`fly_app_name` documents as optional is not one where `FLY_ORG` quietly does nothing. When neither
yields a name the step is skipped with a warning rather than in silence.

Set `FLY_VERSION_BUILD_ARG` to the name of a Dockerfile `ARG` (e.g. `VERSION`) to hand the app its
version with `--build-arg` when the deploy builds from source on Fly's builder, where a Dockerfile
that compiles its version in otherwise reports its default on every deploy. With `FLY_IMAGE` nothing
is passed: that image was built before the deploy, with its version already in it. The version is
`FLY_APP_VERSION` when set; otherwise it is the tag on a tag build, or the commit's first 7
characters on any other, read from whichever of the three platforms is running. It is opt-in because the name
is the project's to choose. A malformed name, or a version that is not one word, fails the job
before anything is deployed, and a Dockerfile that declares no such `ARG` — the one `fly.toml`'s
`[build] dockerfile` names, else the `Dockerfile` beside it — gets a warning. On GitHub Actions
this is `go-flyio.yaml`'s `version_build_arg` (see Version Build Argument above), which also passes
the release a bump merge has just cut, so the deploy and the image pushed beside it agree.

Prefer Render's **API key** over its deploy hook. A deploy hook is fire-and-forget — Render returns
success for "request accepted", so the job goes green even when the build that follows fails. With
an API key the script polls the deploy to a terminal state, and the job's status means something.

Set `DEPLOY_ENVIRONMENT` to anything other than `production` to get a preview/draft deploy where the
provider supports one. Set `DEPLOY_DRY_RUN=true` to resolve and record the deploy command without
performing it — this is how `make test ONLY=deploy-providers` exercises all five offline.

## Amazon ECS on Fargate (`aws-ecs.yaml`)

Releases an image that is already delivered to one or more services of Amazon ECS, and is red unless
each service really runs what was released. GitHub Actions only: the sign-in is GitHub's short-lived
identity, and there is no input for an access key.

**Amazon's "stable" is not "released".** When a new version does not start, Amazon goes back to the old
one and calls the service stable, so a step that waits for "stable" ends green with the old version
running. This one follows its own deployment to the end and then compares the definition that runs with
the one it registered. Something else than that is red, with the reason Amazon gave.

### Who Owns What

| The infrastructure code makes | This step changes |
|---|---|
| Cluster, network, roles, secrets, log groups, ECR repository | Images in the repository: one tag for each digest |
| The service | Only its task definition, its way of changing when a `service.json` gives one, and its number of copies when `desired_count` gives one |
| The function that moves the address, when there is no balancer | Nothing: it calls the function |

The infrastructure code must therefore **ignore changes of `task_definition` and `desired_count`** of the
service, and of `deployment_configuration` when there is a `service.json`. Without that, its next run puts
an old version back. The repository's clean-up rule must keep the images of the versions you may go back to.

### The Files

One folder for each environment, and in it one folder for each service or task, in the project's own
repository:

```
.ci/ecs/staging/
├── web/                      # the exact name of the ECS service
│   ├── task-definition.json  # what `aws ecs register-task-definition --cli-input-json` reads
│   └── service.json          # optional: {"deploymentConfiguration": {...}} and nothing else
└── migrate/                  # a task that runs once before the change
    ├── task-definition.json  # with its own command and its own secrets
    └── run-task.json         # optional: {"networkConfiguration": {...}}; else the first service's
```

```json
{
  "family": "shop-web",
  "networkMode": "awsvpc",
  "requiresCompatibilities": ["FARGATE"],
  "cpu": "512",
  "memory": "1024",
  "runtimePlatform": { "cpuArchitecture": "ARM64", "operatingSystemFamily": "LINUX" },
  "executionRoleArn": "shop-execution",
  "containerDefinitions": [{
    "name": "web",
    "image": "<IMAGE>",
    "stopTimeout": 90,
    "environment": [{ "name": "LOG_LEVEL", "value": "info" }],
    "secrets": [{ "name": "DATABASE_URL", "valueFrom": "/shop/DATABASE_URL" }]
  }]
}
```

`<IMAGE>` is the only place-holder, and it stands as the whole value. A role's short name and a parameter's
name are enough, so no account number needs to be in the files. Refused before anything is asked:

- a plain `environment` value under a name that looks like a secret, and a password inside an address. A
  harmless name (`TOKEN_TTL`) goes on `plain_names`. The value is never shown, and neither is the definition;
- a `stopTimeout` over 120 seconds, which is Fargate's limit;
- another image without `@sha256:`;
- a value that is still a mark to fill in, such as `<OPEN>`;
- blue/green without a bake time, or rolling without its two percentages.

**Check the files before the first release**, in every pull request, by the same rules and without signing in
anywhere. It names every setting that looks like a secret, so you see at once which ones are missing in
`plain_names`:

```yaml
  ecs-files:
    runs-on: 'ubuntu-latest'
    permissions: { contents: 'read' }
    steps:
      - uses: 'rios0rios0/pipelines/github/global/stages/10-code-check/ecs-files@<commit>'
        with:
          directories: |
            .ci/ecs/staging
            .ci/ecs/production
          plain_names: |
            TOKEN_TTL
```

On your own machine, with a clone of this repository:

```bash
ECS_DIRECTORY='.ci/ecs/staging .ci/ecs/production' ECS_PLAIN_NAMES='TOKEN_TTL' \
  <pipelines>/global/scripts/deploy/ecs/run.sh files
```

Hand both calls the same `plain_names`. Put a name on that list only after reading what the setting holds.

Each service has its own way of changing:

```json
{ "deploymentConfiguration": { "strategy": "BLUE_GREEN", "bakeTimeInMinutes": 5, "minimumHealthyPercent": 100, "maximumPercent": 200 } }
```

```json
{ "deploymentConfiguration": { "strategy": "ROLLING", "bakeTimeInMinutes": 0, "minimumHealthyPercent": 0, "maximumPercent": 100, "deploymentCircuitBreaker": { "enable": true, "rollback": true } } }
```

The second one is for a service that may never run twice: the old copy ends before the new one starts. Amazon
refuses it while the service has Availability Zone rebalancing, so the infrastructure code must turn that off
(`availability_zone_rebalancing = "DISABLED"`).

Write every field. One that is left out keeps the value the service has: a rolling change without
`bakeTimeInMinutes` can wait for the minutes of an earlier blue/green setting.

### Usage

It builds nothing and repeats no check, so it is a job of its own beside the workflow that delivers the
image. With `go-flyio.yaml`, one run releases the same image to both hosts, which is what a move needs:

```yaml
on:
  push:
    branches: ['main']
    tags: ['*']
  workflow_dispatch:
    inputs:
      ecs_image:
        description: 'Go back: the older image. Start the run on the older tag.'
        required: false

# Never cancel a run of `main`, of a tag or of a dispatch: a one-time task may be changing the database.
concurrency:
  group: '${{ github.workflow }}-${{ github.ref }}'
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  pipeline:
    if: "!inputs.ecs_image"
    uses: 'rios0rios0/pipelines/.github/workflows/go-flyio.yaml@<commit>'
    # ... as before

  ecs:
    needs: ['pipeline']
    # Also after a failed deployment to the other host: a called workflow that failed still hands its image
    # on, and it has one only when every check before the delivery passed. The run stays red, and each
    # job says what it did.
    if: "!cancelled() && (needs.pipeline.outputs.image != '' || inputs.ecs_image != '')"
    permissions:
      contents: 'read'
      checks: 'read'
      packages: 'read'
      id-token: 'write'
    uses: 'rios0rios0/pipelines/.github/workflows/aws-ecs.yaml@<commit>'
    with:
      image: ${{ inputs.ecs_image || needs.pipeline.outputs.image }}
      directory: ${{ github.ref_type == 'tag' && '.ci/ecs/production' || '.ci/ecs/staging' }}
      services: |
        web
        worker
      run_once: 'migrate'
      desired_count: '1'
      aws_region_var: 'AWS_REGION'
      aws_role_var: 'AWS_RELEASE_ROLE'
      ecs_cluster_var: 'ECS_CLUSTER'
      ecr_repository_var: 'ECR_REPOSITORY'
      check_url_var: 'ECS_CHECK_URL'
      allow_rollback: ${{ inputs.ecs_image != '' }}
```

A name ending in `_var` is the name of a variable of the GitHub environment (`production` on a tag,
`staging` otherwise). An input that is empty, or a named variable that is not set, ends the job with a
sentence that names it.

A tag is released only when its commit is in the default branch (`require_default_branch`, on by default here).

Use `go-docker.yaml` in place of `go-flyio.yaml` when there is one host. Any other workflow that hands on a
pushed image works the same way.

**What runs, in order:**

1. The files are checked, before the sign-in.
2. The image is copied to ECR with `crane`, by digest and never rebuilt, all its platforms or the one in
   `image_platform`. Nothing is copied when the digest is already there.
3. The one-time task runs, and its **exit code** decides. "Stopped" alone is no success, and a task that never
   started is a failure. Nothing is replaced when it fails, and no other definition was registered yet. Past
   `run_once_timeout` the release is red and the task is **not** stopped; the next release waits for it.
4. The definitions of the services are registered. This has a price for a one-time task that is a database
   migration: if Amazon refuses a service's definition, the migration has already run. The old version goes on
   running, so a migration must leave a database that both versions can read.
5. All services change. Nothing is forced.
6. With `address_function` or `check_url`, the public address is checked as soon as the new copy runs,
   while the old one still does. When it does not answer in time, the step asks Amazon to go back.
7. What runs is compared with what was registered.
8. Only when every service was released, the ones in `definitions` are registered, which have no service and are
   not started. Whoever starts the newest one never gets the version of a release that failed.

**Nothing that a program said is in the run.** Of the one-time task it has the exit code, Amazon's reason and the
exact command that reads the log at Amazon; of the public address and the function, whether they agreed. An error
of a database can carry a person's data. `show_log: true` shows the log, for a product without any, and only then
the role needs `logs:GetLogEvents`.

**On a release tag, the image is the one of that version.** Its registry must have the same digest under the tag
`<version>`, as `go-docker.yaml` pushes it, or nothing is changed. `allow_other_version: true` is for an image that
is published under another name.

**A cancelled run orders nothing.** Amazon goes on with the change, and its own guard decides how it ends. The last
step says what runs, gives a service that was started for the check only its zero copies back, and prints the exact
commands to go back. Amazon does not know your `check_url`: after a cancelled run nobody has asked it.

**How long a start may take.** `address_timeout` (240 seconds) counts from the moment the new copy *runs*, not
from the moment it is healthy. A program that migrates its database when it starts must be healthy, and the
address moved, within that time, or the step goes back in the middle of the migration. Raise it together with
`startPeriod` of the container's health check (300 seconds at most), and keep the bake time longer.

**Count three copies.** In a release that goes wrong, three can run at once: the old one, the sick one that is
still ending, and the next try. Whoever shares a database counts its connections times three.

**All waits fit in one sign-in.** The one-time task (900 seconds), the change (1200), the address (240), going
back (600), the copy of the image (300) and the short work around them (360) are one hour together, which is how
long the sign-in to Amazon is good for. Limits that add up to more are refused at the start: past the sign-in the
step could neither go back nor say what runs. For longer ones raise `aws_role_duration`, and the role's longest
session with it.

When one of several services fails, the job is red, the others are still followed to their end, and the
summary says which version each one runs. The outputs `before`, `after` and `definitions` are JSON, without
the account's number, because GitHub drops an output that holds a masked value.

**A service with zero copies proves nothing**, and Amazon calls it stable at once. So it is refused, before
anything is changed, unless `desired_count` gives a number (one for all, or `<service>=<number>` lines) or
`check_stopped` asks for one copy during the check only. An empty `desired_count` leaves every number alone.

### Without a Balancer: `address_function`

A Lambda function of yours moves the DNS record to the new copy. The step calls it with

```json
{ "source": "release", "cluster": "<name>", "service": "<name>", "taskDefinition": "<ARN of the new definition>" }
```

and reads two fields of its answer, both for what the record holds **now**:

```json
{ "taskDefinitions": ["<ARN>"], "addresses": ["192.0.2.10"] }
```

It asks again until `taskDefinitions` is exactly the new one. Then `check_url` must answer 200 at each of
`addresses`, with its certificate checked as always, and once more by its name alone. The name by itself is no
proof: a resolver may remember the old address, and the old copy, which still runs, answers well. Keep
`address_timeout` shorter than the bake time.

### One Copy and No Balancer: What an Unplanned End Costs

This step covers a release. What happens when the one copy ends by itself is decided in the task definition and in the
DNS record. Measured on Fargate on 1 January 2027, with test visitors who asked once a second:

| What ends the copy | With | Errors for a visitor |
|---|---|---|
| Amazon or a person stops the task | health check every 30 s, 90 s of answering on, a record of 30 s | 3 to 40 s |
| The same | health check every 10 s, 100 s of answering on, a record of 10 s | none; 2 s for one that keeps the address for a minute |
| The program ends | nothing set: a new task | not measured; the address is away until the new task is healthy |
| The program ends | `restartPolicy` on the container | 12 s |

- **The address moves 45 to 67 seconds after a stop**: 2 to 20 until Amazon makes a new task, about 17 until its program
  runs, 25 to 30 until Amazon calls it healthy. So the old copy must go on answering for longer than that plus the life of
  the record. Let it answer on after `SIGTERM`, and keep `stopTimeout` (120 at most) above that time plus the stop itself.
- **`"healthCheck": {"interval": 10, "retries": <as many as the slowest start needs>}`** finds a new copy healthy sooner. `interval`
  times `retries`, plus `startPeriod`, is the time a start may take, so raise `retries` when you lower `interval`.
- **`"restartPolicy": {"enabled": true, "restartAttemptPeriod": 60}`** starts a program that ended again in the same task, under the
  same address. One that ends within its first 60 seconds is not started again, so a broken release still goes back. No event
  and no change of the task shows such a start: `RestartCount` in the task's metadata counts it, and so does Container Insights,
  which is billed by the metric.
- **Amazon's own circuit breaker is slow with a long stop.** It counts a sick copy only once that copy has ended, and wanted
  three: 20 minutes, with the old copy serving all the time. This step does not wait for it (`address_timeout`).

### Going Back

Start the workflow by hand **on the older tag**, with that version's image:

```bash
gh workflow run <workflow>.yaml --ref 1.4.2 -f ecs_image=ghcr.io/<owner>/<repository>:1.4.2
```

The run takes the definitions of that tag, its one-time task included, and every service goes back. It builds
nothing and repeats no check. The workflow file of that tag is the one that runs, so this works for tags
made after the call above was added. The one-time task of an older version must be able to run against the
newer database, or end well without doing anything.

A caller that uses `deployment_required_checks` leaves it empty for such a run. GitHub deletes the checks of a commit
after the repository's retention, a run that skips the pipeline records none of them again, and the way back
would be refused for that.

**When your own check after the release fails**, call the workflow again with the release's output `before`:

```yaml
  ecs-back:
    needs: ['ecs', 'my-check']
    if: "!cancelled() && needs.ecs.result == 'success' && needs.my-check.result == 'failure'"
    permissions: { contents: 'read', checks: 'read', packages: 'read', id-token: 'write' }
    uses: 'rios0rios0/pipelines/.github/workflows/aws-ecs.yaml@<commit>'
    with:
      before: ${{ needs.ecs.outputs.before }}
      # and the same `aws_*`, `ecs_cluster*`, `address_*` and `check_url*` as above
```

Every service goes back to the definition it ran before, which Amazon still has, and is followed to its end in the
same way. No image, file or one-time task is used. A way back that fails ends red and orders nothing more. Two
things stay as the release left them: the number of copies, and the newest revision of the `definitions` without a
service. Keep the `concurrency:` of the example above, so that no other release comes in between.

### The Role

One role for each environment, trusted only for that environment of that repository:

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::<account>:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": { "StringEquals": {
    "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
    "token.actions.githubusercontent.com:sub": "<prefix>:environment:<environment>"
  } }
}
```

**Ask for the prefix, do not guess it.** It is `repo:<owner>/<name>` for older repositories. GitHub gives a
repository made after 15 July 2026 one with the numbers of owner and repository,
`repo:<owner>@<number>/<name>@<number>`, and there the short form never matches:

```bash
gh api repos/<owner>/<name>/actions/oidc/customization/sub
```

**Where the job runs, and what its keys can do.** By default on one of GitHub's own machines (`ubuntu-latest`),
which is thrown away after the job. Keep it there: whoever shares a machine of your own with this job could
use its sign-in to Amazon while it is good. So do not hand `runs_on` a shared runner. GitHub's token in this
job can only read (`contents`, `checks`, `packages`). `id-token: write` lets the job ask GitHub for its
identity and writes nothing in the repository. The sign-in to Amazon ends by itself after `aws_role_duration`.

**What may release.** The action refuses, before its checkout, every run that was not started by a push or by
hand, and every ref that is neither the default branch nor a release tag (`1.2.3`, `v1.2.3-rc.1`). So neither a
pull request, one from a fork included, nor an unmerged branch started by hand is ever released, also when the
caller's own `if:` is wrong.

That guard is in code, and somebody who can push a branch can write a workflow without it. Limit the
environment to the branch and the tags that may release, in its settings on GitHub: the role trusts
the environment, and not the branch. The role's longest session must be at least `aws_role_duration` (3600
seconds). Its permissions, with `R` the region, `A` the account and `C` the cluster:

| Action | Resource |
|---|---|
| `ecr:GetAuthorizationToken` | `*` |
| `ecr:DescribeRepositories`, `ecr:BatchCheckLayerAvailability`, `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage` | the repository |
| `ecs:RegisterTaskDefinition` | `arn:aws:ecs:R:A:task-definition/<family>:*`, for each family |
| `ecs:DescribeServices`, `ecs:UpdateService`, `ecs:ListServiceDeployments` | `arn:aws:ecs:R:A:service/C/<service>` |
| `ecs:DescribeServiceDeployments`, `ecs:StopServiceDeployment` | the service, and `arn:aws:ecs:R:A:service-deployment/C/<service>/*` |
| `ecs:DescribeServiceRevisions` | the service, and `arn:aws:ecs:R:A:service-revision/C/<service>/*` |
| `iam:PassRole` | the execution role and the task roles, when `iam:PassedToService` is `ecs-tasks.amazonaws.com` |
| `lambda:InvokeFunction` | the function, with `address_function` |
| `ecs:RunTask`, with `run_once` | `arn:aws:ecs:R:A:task-definition/<its family>:*`, when `ecs:cluster` is the cluster |
| `ecs:ListTasks`, with `run_once` | `*`, when `ecs:cluster` is the cluster |
| `ecs:DescribeTasks`, with `run_once` | `arn:aws:ecs:R:A:task/C/*` |
| `logs:GetLogEvents`, only with `show_log` | `arn:aws:logs:R:A:log-group:<group>:log-stream:*` |

`ecs:DescribeTaskDefinition` is not needed: it cannot be limited to one family, and it shows every setting.

## Container Images

Pre-built container images optimized for CI/CD environments:

| Image                      | Purpose                         | Registry                       |
|----------------------------|---------------------------------|--------------------------------|
| `golang.1.27-awscli`       | Go 1.27 + AWS CLI               | `ghcr.io/rios0rios0/pipelines` |
| `python.3.14-pdm-trixie`   | Python 3.14 + PDM               | `ghcr.io/rios0rios0/pipelines` |
| `python.3.15-pdm-trixie`   | Python 3.15 + PDM               | `ghcr.io/rios0rios0/pipelines` |
| `awscli.latest`            | AWS CLI tools                   | `ghcr.io/rios0rios0/pipelines` |
| `bfg.latest`               | BFG Repo-Cleaner                | `ghcr.io/rios0rios0/pipelines` |
| `mssql-tools18.latest`     | Microsoft SQL Server tools      | `ghcr.io/rios0rios0/pipelines` |
| `tor-proxy.latest`         | Network proxy with health check | `ghcr.io/rios0rios0/pipelines` |

### Building Custom Images

```bash
# Build and push a custom container
make build-and-push NAME=awscli TAG=latest

# Build both architectures without publishing anything (the verification mode)
make build NAME=awscli TAG=latest

# Local build for testing
docker build -t my-image -f global/containers/awscli.latest/Dockerfile global/containers/awscli.latest/
```

The delivery stage of this repository's `default.yaml` builds these, once every
stage before it has passed, on every push to `main` that changes a folder under
`global/containers/`, and on demand via `workflow_dispatch` with `container_folder`
(a folder name such as `tor-proxy.latest`; empty builds all of them), four images at
a time. Its `push` input is **off** by default, so a dispatch verifies a Dockerfile
from a branch: both architectures are still built, and nothing is pushed over the tag
`main` publishes. Turn it **on** only to republish an image by hand — pushes to `main`
publish either way, since they never read the input.

## Makefile Integration

The recommended way to use this repository locally is through the includable `.mk` files. GNU Make's `-include` directive imports targets from the pipelines repository, so your project Makefile only needs to declare `SCRIPTS_DIR` and the includes:

**Before** (repeated in every project):

```makefile
SCRIPTS_DIR = $(HOME)/Development/github.com/rios0rios0/pipelines

.PHONY: lint
lint:
	${SCRIPTS_DIR}/global/scripts/languages/golang/golangci-lint/run.sh --fix .

.PHONY: test
test:
	${SCRIPTS_DIR}/global/scripts/languages/golang/test/run.sh .

.PHONY: sast
sast:
	${SCRIPTS_DIR}/global/scripts/tools/codeql/run.sh "go"
```

**After** (include once, get all targets):

```makefile
# Pipeline targets: setup, sast, lint, test
SCRIPTS_DIR ?= $(HOME)/Development/github.com/rios0rios0/pipelines
-include $(SCRIPTS_DIR)/makefiles/common.mk
-include $(SCRIPTS_DIR)/makefiles/golang.mk

build:
	go build -o bin/app .

run:
	go run .
```

This gives you the following targets for free:

| Target       | Source            | Description                              |
|--------------|-------------------|------------------------------------------|
| `make setup` | `common.mk`       | Clone or update the pipelines repository |
| `make sast`  | `common.mk`       | Run all security SAST tools — **fails** on findings |
| `make ansible-lint` | `common.mk` | Lint an Ansible project with the pinned ansible-lint — **fails** on violations; not part of `sast` |
| `make test-pyramid` | `common.mk` | Judge whether the branch worsens its test pyramid against `TARGET_BRANCH` (see "Test Pyramid") |
| `make lint`  | `<language>.mk`   | Run language-specific linter             |
| `make test`  | `<language>.mk`   | Run language-specific tests              |

Available language files:

| File            | Language          | `lint`                                | `test`                          |
|-----------------|-------------------|---------------------------------------|---------------------------------|
| `golang.mk`     | Go                | `golangci-lint --fix`, failing when it rewrote a file | Go test + coverage |
| `python.mk`     | Python (PDM)      | `isort` + `black` + `flake8` + `mypy` | `pytest`                        |
| `java.mk`       | Java (Gradle)     | `./gradlew check`                     | `./gradlew test`                |
| `javascript.mk` | JavaScript (Yarn) | `prettier --write` + `yarn lint` + unused-code scan | `yarn test`   |
| `dotnet.mk`     | .NET/C#           | `dotnet format`                       | `dotnet test`                   |
| `dart.mk`       | Dart / Flutter    | `dart format --fix` + `dart analyze` + unused-code scan | `dart`/`flutter test` + coverage → JUnit, Cobertura, LCOV |
| `static.mk`     | HTML/CSS          | html-validate + stylelint + actionlint | every page in a real browser + Lighthouse |
| `terraform.mk`  | Terraform         | `terraform fmt` + `validate`          | `terraform plan`                |
| `terra.mk`      | Terra CLI         | `terra format` + git diff check       | unified `test-all` runner (`terraform test` on all modules + Terratest suite when present) |

`dart.mk` adds `make sca` (OSV-Scanner over `pubspec.lock`) to the suite `make sast` runs, by
appending to `SAST_TOOLS_EXTRA`, and leaves `CODEQL_LANGUAGE` unset so `make sast` skips CodeQL
with an explanation rather than failing — CodeQL has no Dart extractor. Include order does not
affect which tools run.

The `-include` prefix means Make silently skips the includes if the repository is not cloned yet. Run `make setup` (or `curl ... | bash`) to bootstrap.

#### `make sast` Is a Gate

`make sast` runs **every** tool, then exits non-zero if any of them reported findings, ending with
a line that names them:

```console
$ make sast
...
SAST FAILED: semgrep gitleaks
Reports are under build/reports/. Fix the findings, or record the
ones you have triaged in that tool's suppression file (.codeql-false-positives,
.semgrepignore, .semgrepexcluderules, .hadolint.yaml, .gitleaksignore).
$ echo $?
2
```

Each individual target fails on its own tool too, so `make lint && make sast` short-circuits the
way the standard assumes, and `make gitleaks` is safe to put in a hook.

| Variable           | Default                                      | Purpose                                              |
|--------------------|----------------------------------------------|------------------------------------------------------|
| `SAST_TOOLS`       | `codeql semgrep hadolint shellcheck gitleaks` | The suite `sast` runs. Override to narrow it         |
| `SAST_TOOLS_EXTRA` | *(empty)*                                    | Appended to by language fragments; never set by hand. `terra.mk` and `terraform.mk` add `checkov` |
| `CHECKOV_BLOCKING` | *(advisory)*                                 | `true` makes `make checkov` fail on findings — see [Terra Security Stage](#terra-security-stage-checkov) |
| `CHECKOV_DIRECTORIES` | `.`                                       | Space-separated directories `make checkov` scans     |

Findings a team has accepted belong in the tool's own suppression file — that is what those files
are for, and a reviewer can see them. If a pipeline genuinely wants SAST to be advisory, it says so
at its own call site (`make sast || true`, or the platform's `continueOnError` / `continue-on-error`
/ `allow_failure`), which is where this repository's published templates already make that choice
and where it stays visible.

#### `make codeql` on a Developer's Machine

A working tree holds more than the repository ships -- an agent's worktrees under `.claude/worktrees`,
vendored builds, old databases -- and CodeQL's extractors take everything under the directory they
are given. So when it runs outside CI, `make codeql` builds its database from a scratch copy of the
files git would ship: the tracked files still on disk plus untracked ones no `.gitignore` rule
excludes. It also uses every core. Report locations and `.codeql-false-positives` fingerprints come
out exactly as on CI.

| Variable              | Default on CI | Default elsewhere | Purpose                                                                |
|-----------------------|---------------|-------------------|------------------------------------------------------------------------|
| `CODEQL_SOURCE_SCOPE` | `tree`        | `git`             | `git` scans the copy; `tree` scans the directory as it is              |
| `CODEQL_THREADS`      | `1`           | `0` (every core)  | Threads for `database create` and `database analyze`                  |
| `CODEQL_BUILD_MODE`   | unset         | unset             | `none` extracts C# or Java without building it; unset, the CLI builds a compiled language |

CI is recognised by `CI` (GitHub Actions, GitLab CI) or `TF_BUILD` (Azure DevOps). If a project's
build needs a file `.gitignore` keeps out of the repository, scan it with
`CODEQL_SOURCE_SCOPE=tree make codeql`.

For Go, the scan sources the project's `config.sh` -- the file that sets `GOPRIVATE` and the git
settings that authenticate private module fetches -- in its own process, so the build it runs sees
whatever the file exports. A `config.sh` should hand git those settings through the environment
(`GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_<n>`, `GIT_CONFIG_VALUE_<n>`) on a developer's machine, and
write the global configuration only on a CI runner, where the job's later steps read it. One that
still runs `git config --global` everywhere keeps working, but off CI its write lands in a file of
the scan (`GIT_CONFIG_GLOBAL`, which includes the developer's own global configuration, so a
credential helper still answers) and is removed with it: `make sast` never writes a token, or an
`Authorization` header with an empty one, into `~/.gitconfig`. The Gitleaks scan likewise trusts the
checkout (`safe.directory`) through its own environment on a developer's machine, and adds it to
the global configuration, once, only on a CI runner.

#### `make ansible-lint` in an Ansible Project

There is no `ansible.mk`: an Ansible project includes `common.mk` and calls the target from its own
`lint`, so `make lint` never depends on whichever `ansible-lint` a machine has installed:

```makefile
SCRIPTS_DIR ?= $(HOME)/Development/github.com/rios0rios0/pipelines
-include $(SCRIPTS_DIR)/makefiles/common.mk

lint: ansible-lint
```

It installs the release pinned in `pinned-versions.sh` (the wheel verified against its committed SHA-256)
into `~/.local/share/ansible-lint-venv` and runs it with that virtualenv's `bin` first on `PATH`, so
the `ansible-playbook --syntax-check` it runs is the ansible-core installed beside it. The project's
own configuration (`.ansible-lint`, or any name ansible-lint looks for) decides the profile and the
rules; a violation fails the lint (exit 2), a warning only under `strict: true`. It neither refreshes ansible-lint's
schemas nor looks up its latest release, both of which would change the verdict or the advice under
an unchanged pin, but it does let ansible-lint provision the project -- the collection a `galaxy.yml`
defines, so its playbooks can name its roles by their fully qualified names, and the collections it
depends on -- which ansible-lint keeps in `.ansible/` at the project root (covered by
`make gitignore`). The report is `build/reports/ansible-lint/ansible-lint.sarif`; a project with no
Ansible content skips with an empty one.

See the [`.docs/examples/`](.docs/examples) directory for complete per-provider examples including Makefiles.

### Direct Script Usage

If you prefer calling scripts directly without Makefile includes:

```bash
export SCRIPTS_DIR=$HOME/Development/github.com/rios0rios0/pipelines

# Dart/Flutter: format, analyze, test with coverage, dependency scan
$SCRIPTS_DIR/global/scripts/languages/dart/format/run.sh --fix
$SCRIPTS_DIR/global/scripts/languages/dart/analyze/run.sh
$SCRIPTS_DIR/global/scripts/languages/dart/test/run.sh
$SCRIPTS_DIR/global/scripts/languages/dart/sca/run.sh

# Go linting
$SCRIPTS_DIR/global/scripts/languages/golang/golangci-lint/run.sh --fix

# Go tests
$SCRIPTS_DIR/global/scripts/languages/golang/test/run.sh

# goose migration order against the remote's default branch (what pull requests run)
$SCRIPTS_DIR/global/scripts/languages/golang/migration-order/run.sh

# Security scans
$SCRIPTS_DIR/global/scripts/tools/gitleaks/run.sh
$SCRIPTS_DIR/global/scripts/tools/codeql/run.sh go
$SCRIPTS_DIR/global/scripts/tools/hadolint/run.sh
$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh

# Ansible linting (playbooks, roles, collections)
$SCRIPTS_DIR/global/scripts/tools/ansible-lint/run.sh
```

### Testing Pipeline Changes

When developing pipeline modifications, you can test against development branches:

#### Switch to Development Branch

```bash
export BRANCH=your-feature-branch-name

# Update all pipeline references to use your branch
find . -type f -name "*.yaml" -exec sed -i.bak -E "s|(remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/)[^/]+(/.*)|\\1$BRANCH\\2|g" {} +
```

#### Test Your Changes

```bash
# Update your project's pipeline reference
# Before:
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/main/gitlab/golang/go-docker.yaml'

# After:
include:
  - remote: 'https://raw.githubusercontent.com/rios0rios0/pipelines/your-feature-branch/gitlab/golang/go-docker.yaml'
```

## Release Promotion

A bump merged to `main` cuts the tag and the GitHub Release (`delivery > release`), and that is where it used to stop. Every deploy job in this library resolves `production` from `github.ref_type == 'tag'`, so production ships from the **tag run** -- and the tag the release job creates never started one: it is pushed with the job's `GITHUB_TOKEN`, and GitHub creates no workflow run from an event that token caused. A merged bump therefore deployed `staging` from its `main` run and then waited for a human to push the same tag again by hand.

The tag is pushed from the release job's own checkout and so points at `github.sha`, the bump merge that run verified. Creating it through the Releases API tags the default branch's *current* head instead, and the release job runs last: on example-org/frontend on 2026-09-14 a second pull request merged during the 36 minutes the quality gate took, 0.3.0 landed on it, and the promotion was refused by `require-checks` because that commit's own run had not started. A tag that already exists on that commit is kept, so pushing one by hand before the run remains the recovery path; one that exists on another commit fails the job by name rather than being released again. The GitLab and Azure DevOps templates already tagged the pipeline's own commit; GitHub was the outlier.

`promote_release: true` closes that gap. `workflow_dispatch` is the one event GitHub exempts from the rule, so the release job dispatches the **calling** workflow on `refs/tags/X.Y.Z` with the same token (`global/scripts/shared/promote-release.sh`). The run that starts has `github.ref_type == 'tag'` -- the deploy resolves `production`, `require-checks` verifies the tagged commit, the quality jobs skip as on any tag -- and differs from a pushed tag's run only in `github.event_name`, which every gate here already accepts.

Where the workflow builds an image, both runs build it, at the same time. **Only the tag's run publishes it under the version's names** (`X.Y.Z` and `X.Y`); the default-branch run publishes `latest` alone. If both gave the version's names, they would stay with whichever build ended last, and a deploy that holds an image to its version (`aws-ecs.yaml`) would refuse the other one. `delivery > docker` decides it by its input `version_tags`, and `go-docker.yaml` sets that.

Available on the workflows that deploy on a tag or feed one that does: `yarn-cloudflare.yaml`, `npm-cloudflare.yaml`, `dart-cloudflare.yaml` and `static-cloudflare.yaml` (which now carry `delivery > release` as the `*-docker.yaml` family does), `go-docker.yaml`, `go-flyio.yaml` and `go-render.yaml`. Off by default. The caller needs three things:

```yaml
on:
  push:
    branches: [ 'main' ]
    tags: [ '*' ]
  workflow_dispatch:        # 1. the promotion IS a dispatch of this file, on the tag

permissions:
  contents: 'write'         # 2. the release itself
  actions: 'write'          # 3. the dispatch

jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/yarn-cloudflare.yaml@main'
    with:
      promote_release: true
```

`contents: write` is required of **every** caller of these three workflows now, not only of one that promotes: the release job is not gated on `promote_release` -- a bump merge cuts the tag either way, exactly as it does on `go-docker.yaml` -- and creating a GitHub Release needs it. A caller still on `contents: read` fails that job on its next bump merge, which is why this ships as a breaking change.

A refused dispatch fails the release job with the fix spelled out -- `actions: write` not granted, no `workflow_dispatch:` at the tag, the file not found at the tag -- and leaves the release in place; `gh workflow run <file> --ref <tag>` starts the same run by hand. A tag ref is never dispatched again: that run is the promotion.

## Build Provenance and Immutable Releases

`go-binary.yaml` publishes a release LAST. `delivery > release` creates it as a draft, with its generated notes; `delivery > binary` has GoReleaser build the archives and upload them and `checksums.txt` into that draft, attests the archives' build provenance and attaches the attestation to the draft as `attestation.jsonl`, and publishes the release only then. Until it was published last, the release job published the release first and GoReleaser uploaded into it afterwards. That order cannot work with GitHub's [immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases), which lock a release, its assets included, the moment it is published. It was not right without them either: while GoReleaser ran, the published release lacked its archives, and a failed build left a published release with nothing in it. A failed build now leaves a draft, which nobody else sees, and a re-run of `delivery > binary` uploads into it (replacing what the failed attempt uploaded), attests it and publishes it. Nothing reads the repository setting: the flow is the same with immutable releases on or off. The release's tag, title, notes, `tag_name` output and Latest flag are what they were.

`delivery > binary` reads the tag's release before it builds:

| Release of the tag | What happens |
|--------------------|--------------|
| none published (a draft, or nothing on a tag run) | GoReleaser uploads into the draft (`release.draft`, `use_existing_draft`, `replace_existing_artifacts` set on a copy of the project's configuration, outside the checkout), the archives are attested and the attestation attached, `Publish the release` publishes it |
| published, not immutable (by hand, or before this flow) | GoReleaser uploads into it as before, and the attestation is attached to it; nothing publishes |
| published and immutable | the job fails with the error below |

Every other workflow that runs `delivery > release` publishes its release there and never touches it again, so it needs no change to work with immutable releases. `.github/workflows/update-major-version-tag.yaml` (`update_major_tag: true` on `release.yaml`) is the exception: it force-moves the `vN` tag and deletes and recreates the `vN` release on every release, which an immutable `vN` release forbids. A repository that runs it must keep immutable releases off. This repository ran it until it switched its floating tag off, so that its own releases can be made immutable: `@v10` stays at the release it last moved to, and the input and the workflow remain for any repository that wants a floating tag.

### Attesting the Release Archives

With two permissions granted by the caller, `delivery > binary` attests every archive the release lists. It runs [`actions/attest`](https://github.com/actions/attest) with `subject-checksums` set to GoReleaser's checksums file, before the release is published, so the release never exists without its provenance:

```yaml
permissions:
  checks: 'write'
  security-events: 'write'
  contents: 'write'
  id-token: 'write'      # signs the attestation (Sigstore, against the job's OIDC token)
  attestations: 'write'  # stores it with the repository
```

Only the caller can grant them. A job in a called workflow that asks for a permission its caller did not grant fails the whole run at startup, so `go-binary.yaml` asks for neither. `delivery > binary` reads what the job holds at run time and attests only when the repository is public, the job has an OIDC token (`id-token: write`), and its token may store attestations (`attestations: write`, probed with an empty request the API refuses either way). Each reason not to attest is a `::notice::` naming it, never a failure, so a caller without the grants releases exactly as before. A private repository is never attested: attestations there need GitHub Enterprise Cloud, which a job cannot detect. Once the job can attest, a failed attestation fails the job, and the draft stays unpublished until a re-run. Like every permission a caller grants, the two reach every job of the called workflow, the `go` pipeline's checks included, whether they are granted on the workflow or on the calling job.

Verify a downloaded archive with the GitHub CLI:

```bash
gh attestation verify tool-1.2.3-linux-amd64.tar.gz \
  --repo 'owner/tool' \
  --signer-workflow 'rios0rios0/pipelines/.github/workflows/go-binary.yaml'
```

`--repo` is the repository the release belongs to. `--signer-workflow` is the reusable workflow that built it, because the attestation is signed by `go-binary.yaml`, not by the caller's workflow. A consumer that verifies fails closed: grant the permissions, and wait until an attested release is the latest one before adding the check.

#### Verifying Without a Token

Without more, `gh attestation verify` fetches the attestation from the GitHub API, which answers 60 requests an hour to an address without a token. So every attested release also carries the attestation itself: `Attach the attestation bundle` (`global/scripts/shared/attestation-asset.sh`) attaches the Sigstore bundle `actions/attest` wrote to the draft, before it is published, as the asset `attestation.jsonl`. Given that file, `gh attestation verify` needs no token and sends no request to the API. It fetches only the trust roots of Sigstore and of GitHub's Sigstore instance (TUF metadata), and from 2.51.0 on it skips its login check when given `--bundle`:

```bash
curl -fsSLO 'https://github.com/owner/tool/releases/download/1.2.3/attestation.jsonl'
gh attestation verify tool-1.2.3-linux-amd64.tar.gz \
  --bundle 'attestation.jsonl' \
  --repo 'owner/tool' \
  --signer-workflow 'rios0rios0/pipelines/.github/workflows/go-binary.yaml'
```

The bundle proves the same thing as the copy the API serves: gh checks its signature, its subject digest against the archive, the repository and the signer workflow either way, so a tampered archive or a bundle from another repository fails just the same. The asset's name is fixed, like `checksums.txt`, so a consumer builds its URL from the tag alone. Its `.jsonl` extension tells gh to read it as JSON Lines, one bundle a line; gh reads a `.json` file as a single document. A re-run of `delivery > binary` attests the archives again and replaces the bundle an earlier attempt attached. A bundle that cannot be attached fails the job like a failed attestation, and the draft stays unpublished until a re-run. Releases cut before the bundle was attached carry none: verify those without `--bundle`, through the API.

### Turning Immutable Releases On

Immutable releases are a repository setting, not a pipeline flag. An administrator turns them on in Settings > General > Releases, or with:

```bash
gh api -X PUT 'repos/<owner>/<repo>/immutable-releases'
gh api 'repos/<owner>/<repo>/immutable-releases'   # {"enabled":true,...}
```

The setting applies only to releases published after it is switched on, and [a rollback](#a-tag-older-than-the-newest-release-is-not-deployed) to a release whose check runs GitHub has deleted needs that release to be immutable. Turn it on only in a repository whose releases already run this flow, and not in one that runs `update-major-version-tag.yaml`. Start with one repository, verify its next release end to end, then do the rest:

```bash
gh release verify 1.2.3 --repo 'owner/tool'                       # the release attestation GitHub makes on publishing
gh release verify-asset 1.2.3 tool-1.2.3-linux-amd64.tar.gz --repo 'owner/tool'
gh attestation verify tool-1.2.3-linux-amd64.tar.gz --repo 'owner/tool' \
  --signer-workflow 'rios0rios0/pipelines/.github/workflows/go-binary.yaml'
```

Once a release is immutable, it is never cut again. Re-running the release of that version (re-running `delivery > release` or `delivery > binary`, or dispatching the workflow on its tag), or merging a bump that names a version whose release is immutable, fails before the tag is touched:

```
::error::release '1.2.3' is immutable because immutable releases are enabled on owner/tool: its tag and its assets can no longer change, so this run cannot cut or complete it again, and deleting the tag or the release would not free the version -- a deleted immutable release's tag can never be used again. The fix is to release a new version: merge a bump to the next one.
```

It replaces the advice `delivery > release` gives for a tag on another commit, which is to delete the tag and re-run, because that is exactly what an immutable release forbids. The check reads the release itself (`immutable` on the REST release object), not the repository setting. A release published before the setting was turned on stays open, and `delivery > release` keeps its usual behaviour for it. The check runs in `delivery > release` for every workflow that uses it, and in `delivery > binary`.

## Release Reconciliation

Releases are cut by the `delivery-release` job, which runs only on a push to `main` whose commit message is a bump (`chore(bump)` / `chore/bump-`) **and** depends on the quality gate (`go` / `composer` / `maven` / `yarn` / `npm` / `dart`). When a bump PR merges but that `main` run fails the gate, the tag and GitHub Release are never created — yet the PR already committed `[X.Y.Z]` to `CHANGELOG.md`. The changelog then runs ahead of the tags: **bumped, but never released.**

Three mechanisms guard against this:

1. **Tag-push recovery.** Pushing a version tag runs only the delivery step (the quality-gate jobs skip on tags), and the release stage derives the version from the tag ref — so a failed bump is recovered by re-pushing its tag. This is wired across all three platforms: GitHub Actions (`github/global/stages/40-delivery/release` + the `go-library`/`composer-library`/`maven-library` workflows; `go-binary` already delivered on tags via GoReleaser), GitLab CI (`gitlab/global/stages/40-delivery/release.yaml`, which now fires on a `$CI_COMMIT_TAG`), and Azure DevOps (`azure-devops/global/stages/40-delivery/release.yaml`, whose `condition` now also matches `refs/tags/*`). Recover a failed bump with:

   ```bash
   git tag 1.2.3 <bump-commit-sha> && git push origin 1.2.3
   ```

2. **Scheduled reconciliation.** `global/scripts/shared/reconcile-releases.sh` diffs the released `CHANGELOG.md` versions against the git tags and resolves each gap to its bump commit, matching a version only as a whole: `3.8.0` is never resolved to a fork's later `chore/bump-3.8.0.5` or `3.8.0-1` bump, which it used to be. It is run org-wide on a schedule by [`config-automation`](https://github.com/rios0rios0/config-automation) — the same place the compliance audit and config/docs refresh already run — which enumerates every `rios0rios0` repo, (re-)pushes any missing tag at its bump commit (triggering the recovery path above), and reports the result. Run it against any repo locally with:

   ```bash
   global/scripts/shared/reconcile-releases.sh /path/to/repo
   ```

   It prints one `version<TAB>commit<TAB>status` row per gap (empty output means the changelog and tags agree). A tag re-pushed to recover a release must be pushed with a PAT, not the default `GITHUB_TOKEN`, for it to re-trigger delivery; a `GITHUB_TOKEN`-pushed tag is still created (enough for tag-driven ecosystems such as Go modules and Packagist) but starts no workflow. `promote_release` (see Release Promotion above) is the automated form of that hand push: the release job dispatches the workflow on the tag with the same `GITHUB_TOKEN`, which GitHub does allow to start a `workflow_dispatch` run.

   A gap BELOW the newest tag is not a lost release but a superseded one: a bump that failed its gate and was replaced by a later version. Re-pushing its tag starts a tag run like any other, and on a deployment workflow that run would deploy the superseded release to production. `deployment > release-guard` refuses it (see A Tag Older Than the Newest Release Is Not Deployed).

3. **Batched runs (Azure DevOps).** A CI trigger with `batch: true` builds every merge that landed while a run was in progress in one run, at the newest commit, so a bump merged among them is not the commit the run builds, and reading that commit's message alone would never tag it. The release job (`azure-devops/global/stages/40-delivery/release.yaml`) therefore also walks the first-parent history below HEAD, newest first, and tags every bump that is newer than the newest version tag and has no tag yet, each on its own commit with its own `CHANGELOG.md` notes, oldest first. The walk ends at the commit the CI run queued before this one built (read from the builds API with the job's own token): what this run carries is what came after it. A bump at or before it had a run of its own, so a bump whose own run failed its gate is still released only by re-pushing its tag, never by whichever later run passes. The first bump that is already released, or older, also ends the walk, so a superseded bump below the newest tag is never tagged, and when the previous run cannot be read or placed below HEAD the job tags nothing below HEAD and says so in a warning. A run whose HEAD is the bump tags it as before, a run with no new bump and a tag that already exists stay no-ops, a tag run releases only its own tag, and a repository with no version tag yet is left as it was. The job checks out the whole history and every tag (`fetchDepth: 0`, `fetchTags: true`) for the walk. Two bumps in one batch give two tags a few seconds apart, oldest first, so a pipeline that deploys on every tag push starts one deploy per tag; `global/scripts/deploy/release-guard/run.sh` is wired into the GitHub workflows only, so such an Azure DevOps pipeline has to keep the older deploy from finishing last itself. `make test ONLY=release-batched-bumps` holds every case.

The Azure DevOps release job tags what is merged to `main`, with the notes `CHANGELOG.md` holds. A fork that keeps both for the upstream project names its own when it includes the job:

```yaml
jobs:
  - template: 'azure-devops/global/stages/40-delivery/release.yaml@pipelines'
    parameters:
      RELEASE_BRANCH: 'custom'
      CHANGELOG_PATH: 'CHANGELOG_FORK.md'
      FETCH_DEPTH: 50  # Optional, see below
```

The job clones the whole history. A repository too large for that on every merge sets `FETCH_DEPTH` to a number of commits that reaches the one its previous run built: a bump below what was cloned is not seen.

A bump is read from the merged commit's subject, its first line, in one of three formats -- a branch merge (`Merge branch 'chore/bump-X.Y.Z'`), a conventional commit (`chore(bump): bumped version to X.Y.Z`, which Azure DevOps prefixes with `Merged PR N: `) or a pull request merge (`Merge pull request N from chore/bump-X.Y.Z`, the owner before the branch in a GitHub merge commit) -- and on a tag run from the tag ref. On all three platforms the version may carry a fork's fourth segment, `X.Y.Z.N` or `X.Y.Z-N`, and is released whole. A `1.0.0.1` bump used to be tagged `1.0.0` (from every format on GitHub, from the conventional commit on GitLab and Azure DevOps) or, from a branch merge on GitLab and Azure DevOps, not at all. Nothing below the subject is read: an Azure DevOps merge commit carries the pull request's description there, a squash merge the commits it squashed and a GitHub merge commit the pull request's title, and a description line that read like a bump used to release the merge of a pull request that was not one. A bump pull request merged with a GitHub merge commit is therefore found by its `chore/bump-X.Y.Z` branch, not by its title. On GitHub Actions a tag that names no version (`latest`) releases nothing, where the step used to fail. On GitLab CI the release's description is the newest `CHANGELOG.md` section, and empty in a repository without one, whose request used to be invalid JSON. `make test ONLY=release-bump-formats` runs each platform's step on every format and version shape.

## Troubleshooting

### Common Issues & Solutions

#### Pipeline Failures

**Issue: "No directories found to test it" (Go projects)**

- **Cause:** a Go module that uses none of the `cmd/`, `pkg/`, or `internal/` directories -- for example one that keeps its packages at the repository root or under a differently named directory
- **Solution:** none required -- the test runner now falls back to testing the whole module (`./...`) when none of those directories exist, so the run proceeds instead of aborting
- **Note:** modules that do use `cmd/`, `pkg/`, or `internal/` keep their existing, narrower test scope

**Issue: "golangci-lint: command not found"**

- **Cause:** golangci-lint not installed or not in PATH
- **Solution:** none required -- the script uses a `golangci-lint` on `PATH` or in `./bin` that reports the pinned version, and otherwise downloads, verifies and installs the pinned release into `./bin`

**Issue: every package fails `typecheck` with `could not load export data` (Go projects)**

- **Cause:** the pinned golangci-lint cannot read the export data the Go toolchain writes; the script names this as a tooling mismatch after the run, and stops before linting when the toolchain is on a newer Go minor line than the binary's build
- **Solution:** bump `GOLANGCI_LINT_VERSION` in `global/scripts/shared/pinned-versions.sh` to a release that supports the toolchain -- the findings are not in the code

**Issue: Docker build fails with SSL certificate errors**

- **Cause:** Network restrictions in CI environment
- **Solution:** This is expected in restricted environments; contact your platform administrator

#### Security Tool Issues

**Issue: CodeQL analysis fails**

- **Cause:** CodeQL CLI not installed or language not supported
- **Solution:** Ensure network access to download CodeQL CLI bundle; supported languages: go, python, java, javascript, csharp, ruby (PHP is not supported)

**Issue: Gitleaks takes too long or fails**

- **Cause:** Large repository or network issues
- **Solution:** Increase timeout values, ensure network access to GitHub releases for the Gitleaks binary download

**Issue: Semgrep timeout or hangs**

- **Cause:** Large codebase, downloading security rules
- **Solution:** Allow 10+ minutes for completion, do not cancel the operation

**Issue: Hadolint skips analysis**

- **Cause:** No Dockerfiles found in the project. Discovery lints regular files named `Dockerfile`, `Dockerfile.*`,
  `*.Dockerfile` or `*.dockerfile` (so `.ci/stages/40-delivery/app.Dockerfile` is included), skipping `*.dockerignore`
  and anything under `.git/`, `node_modules/`, `vendor/` or `.codeql-db/`
- **Solution:** This is expected for projects without Dockerfiles; Hadolint auto-skips gracefully. A Dockerfile under
  any other name is not linted: rename it to one of the forms above

#### Platform-Specific Issues

**GitHub Actions:**

- **Issue:** Workflow does not trigger
- **Solution:** Check repository permissions, ensure workflow file is in `.github/workflows/`

**GitLab CI:**

- **Issue:** "Remote file could not be fetched"
- **Solution:** Verify the remote URL is accessible, check branch name in URL

**Azure DevOps:**

- **Issue:** "Template not found"
- **Solution:** Ensure GitHub service connection is configured correctly

### Environment Requirements

**Minimum Requirements:**

- Docker (for container builds and security tools)
- Git (for repository operations)
- Network access (for downloading tools and dependencies)
- GitHub Actions runner 2.327.1+ — every third-party action pinned here declares
  `runs.using: node24`, which older runners cannot execute. GitHub-hosted runners already
  satisfy this; self-hosted runners must be upgraded before consuming these workflows.

**Language-Specific Requirements:**

- **Go:** Go 1.18+ (automatically installed in CI)
- **Python:** Python 3.8+ (automatically managed in CI)
- **Java:** JDK 11+ (automatically managed in CI)
- **Node.js:** a project that runs on Node 24, which the GitLab CI and Azure DevOps JavaScript jobs
  install (automatically managed in CI); on GitHub Actions the `node_version` input picks it, and
  its default, 20, is past its end of life

### Performance Expectations

| Operation         | Expected Duration | Notes                                  |
|-------------------|-------------------|----------------------------------------|
| Script downloads  | 1-5 seconds       | First-time tool downloads              |
| Go linting        | 10-30 seconds     | Depends on codebase size               |
| Security scanning | 2-10 minutes      | Depends on tools and project size      |
| Container builds  | 5-30 minutes      | Depends on base image and dependencies |
| Semgrep analysis  | 5-15 minutes      | Downloads large rule sets              |

**Important:** Never cancel operations that appear to be hanging - they may be downloading large Docker images or rule sets.

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

## License

This project is licensed under the [MIT](LICENSE) License.

---

> **Note:** This repository provides **pipeline templates and automation scripts**, not a runnable application. Users consume these templates in their own projects to establish comprehensive CI/CD pipelines with security, quality, and testing automation.
