#!/usr/bin/env sh
# shellcheck shell=sh
# shellcheck disable=SC2034  # every value here is consumed by a script that SOURCES this file
#
# Single source of truth for every third-party binary these pipelines download
# and execute. SOURCED, never executed -- it carries no `run.sh` name and no
# executable bit.
#
# WHY THIS FILE EXISTS
#
# Every tool here used to resolve its own version at run time, almost always
# through GitHub's `releases/latest` redirect, and then run whatever bytes came
# back. Two independent problems followed from that:
#
#   1. NO INTEGRITY. Nothing checked what was downloaded. A compromised upstream
#      account, a hijacked release asset or a CDN able to answer the redirect
#      could put arbitrary code on the runner, which then executed it with the
#      job's credentials in scope -- including, on the SAST jobs, a token that
#      can write to the repository being scanned.
#   2. NO REPRODUCIBILITY. The same pipeline, re-run on the same commit, could
#      install a different tool version and produce a different verdict, so a
#      red build could not be reproduced and a green one proved nothing about
#      what will run tomorrow.
#
# Pinning here fixes both: the version is fixed, the SHA-256 of the exact
# artifact is committed alongside it, and `verify-download.sh` refuses anything
# that does not match. Every value below was recorded from the upstream
# publisher's own checksum manifest where one exists, and computed from the
# published artifact where it does not (ShellCheck, stoml and ProGuard publish
# none).
#
# THE `# upstream:` ANNOTATIONS
#
# Every pin below carries one, and it is what lets
# `global/scripts/tools/dependency-updates/` tell you when the pin is stale --
# pinning stops a dependency moving without a decision, and the annotation is
# how the decision gets prompted. The shape is:
#
#   # upstream: <kind> <coordinate> [track=<line>] [ceiling=<PIN>] [cooldown=<days>]
#
#   kind         one of github-release, github-tag, gitlab-tag, pypi, npm,
#                rubygems, goproxy, go-toolchain, or `none` for a pin with
#                nothing to follow, which says why and moves by hand
#   coordinate   owner/repo, a project path, or a package/module name
#   track=<n>    only report releases INSIDE the line <n> names: a major (`1`)
#                or a minor line (`1.27`). Used where a pin is deliberately
#                held back: GoReleaser is on 1.x because 2.x is a breaking
#                configuration change, so reporting 2.x every run would be
#                reporting a migration as an update until somebody muted the
#                check; Go is held to a minor line because moving every
#                consumer's builds to a new Go is a decision, not a patch.
#   ceiling=PIN  never move past the version of another pin here: the golden
#                golangci-lint configuration must not name a linter the pinned
#                golangci-lint binary does not have.
#   cooldown=<n> this pin's minimum release age in days, instead of the
#                default seven. A release younger than its cooldown is held
#                back -- most hijacked releases are found and pulled within days
#                -- unless it fixes a known vulnerability in the pinned version.
#
# A pin with NO annotation is reported as untracked and fails the check, rather
# than being skipped quietly -- otherwise coverage shrinks one forgotten
# annotation at a time while the job stays green.
#
# THE `# osv:` ANNOTATION
#
# Every release a pin could move to -- and the version it runs today -- is
# checked against OSV.dev, which aggregates GitHub's reviewed and malware
# advisories, the OpenSSF malicious-packages feed, the Go vulnerability
# database, PyPA and RubySec. A release that would introduce an advisory the
# pin does not already have, or that is a known malicious publication, is never
# proposed; a pin with an advisory gets its fix proposed at once. A pypi, npm,
# rubygems or goproxy pin IS a package, so it needs nothing more. A binary
# names the package it is built from:
#
#   # osv: <ecosystem> <package>...  e.g. `# osv: Go github.com/gruntwork-io/terragrunt`;
#                                    Go itself is `# osv: Go stdlib toolchain`, the
#                                    standard library's advisories and the `go`
#                                    command's, which are filed apart
#   # osv: none                      no advisory database covers it -- say why
#
# A binary with neither is reported as untracked, for the same reason a pin
# with no `# upstream:` is: silence would read as "no known vulnerabilities".
#
# THE `# vendored:` ANNOTATION
#
#   # vendored: <repository path>    a file copied from the release and adjusted
#
# The pin's one digest is the UPSTREAM file the copy was taken from. Bumping
# the pin re-applies this repository's adjustments to the new release with a
# three-way merge -- `git merge-file` from that verified base to the new
# release -- and refuses on any conflict, so a person resolves it.
#
# THE `# image:` ANNOTATION
#
#   # image: <image repository>      the container image whose TAG this pin is
#
# An image is pinned by digest where it is written, and the scheduled check
# asks of it only whether its tag still resolves to that digest -- the question
# that catches a rebuild. It never asks whether a newer tag exists, so an image
# whose tag names one exact build that is never rebuilt is never moved at all.
# Naming the image here hands its tag to the pin: every image of that
# repository, in every file and in every form, follows the pin, and moving the
# pin moves each of them to the new release's tag, at the digest that tag
# resolves to, after the scan a rebuild gets. A copy tagged anything else is
# drift. Such a pin has no override and no digest: nothing sources it, and the
# digests live beside each copy.
#
# THE `# asset:` AND `# checksums:` ANNOTATIONS
#
# A digest describes one file, so bumping a version means re-deriving every
# digest beside it. These two annotations are what let that be done by the
# scheduled workflow rather than by hand:
#
#   # checksums: <url>    under `# upstream:` -- the publisher's checksum
#                         manifest, where the release ships one
#   # asset: <url>        above each *_SHA256* -- the file that digest is of
#
# Both are URLs with `{version}` standing for the pin's value, written exactly
# as the installer composes its download, so reviewing one against the other is
# a matter of reading two lines. A new digest is taken from the asset of the new
# version and must match the checksum manifest when one is named. Before that,
# the template has to reproduce the digest committed here for the CURRENT
# version, which is what proves it names the file the installer really fetches
# -- a template that has drifted from its installer refuses the bump instead of
# writing a digest of the wrong file. A digest with no `# asset:` is reported as
# untracked, for the same reason a pin with no `# upstream:` is.
#
# After editing an annotation, check every template against its committed
# digest (network):
#
#   ./global/scripts/tools/dependency-updates/run.sh --verify-assets
#
# HOW TO BUMP A TOOL
#
# The scheduled `dependency-updates.yaml` workflow does this twice a week and
# opens a pull request with the result; `make apply-dependency-updates` does the
# same in a working tree. By hand:
#
#   1. Change the *_VERSION value.
#   2. Replace every *_SHA256_* value for that tool. Take them from the
#      upstream checksum manifest; do not carry an old digest forward.
#   3. Run `make test ONLY=supply-chain`, which re-asserts the shape of every entry.
#
# `make check-dependency-updates` reports which of them currently have a newer
# release without changing anything.
#
# Each version is overridable from the environment so an operator can respond to
# an upstream CVE without waiting for a release here. Overriding the version
# WITHOUT also supplying the matching checksum is refused by
# `verify-download.sh` rather than silently downgraded to an unverified
# download -- see `download_verified` for how to opt out deliberately.

# --- Security tooling (20-security stage) ------------------------------------

# upstream: github-release gitleaks/gitleaks
# osv: Go github.com/zricethezav/gitleaks/v8
# checksums: https://github.com/gitleaks/gitleaks/releases/download/v{version}/gitleaks_{version}_checksums.txt
GITLEAKS_PINNED_VERSION="8.30.1"
GITLEAKS_VERSION="${GITLEAKS_VERSION:-${GITLEAKS_PINNED_VERSION}}"
# asset: https://github.com/gitleaks/gitleaks/releases/download/v{version}/gitleaks_{version}_linux_x64.tar.gz
GITLEAKS_SHA256_X64="551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"
# asset: https://github.com/gitleaks/gitleaks/releases/download/v{version}/gitleaks_{version}_linux_arm64.tar.gz
GITLEAKS_SHA256_ARM64="e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080"
# asset: https://github.com/gitleaks/gitleaks/releases/download/v{version}/gitleaks_{version}_linux_armv7.tar.gz
GITLEAKS_SHA256_ARMV7="8d39f0d94ba0d774b2282187656fb039a2d82893ec1fd6be7d7121aae759a57d"

# ShellCheck publishes no checksum manifest, so its digests rest on the asset
# alone.
# upstream: github-release koalaman/shellcheck
# osv: Hackage ShellCheck
SHELLCHECK_PINNED_VERSION="0.12.0"
SHELLCHECK_VERSION="${SHELLCHECK_VERSION:-${SHELLCHECK_PINNED_VERSION}}"
# asset: https://github.com/koalaman/shellcheck/releases/download/v{version}/shellcheck-v{version}.linux.x86_64.tar.xz
SHELLCHECK_SHA256_X86_64="28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754"
# asset: https://github.com/koalaman/shellcheck/releases/download/v{version}/shellcheck-v{version}.linux.aarch64.tar.xz
SHELLCHECK_SHA256_AARCH64="ce1d8583a588c1065afc6808ee2d80746d463228323281e625300b3c5df35491"
# asset: https://github.com/koalaman/shellcheck/releases/download/v{version}/shellcheck-v{version}.linux.armv6hf.tar.xz
SHELLCHECK_SHA256_ARMV6HF="ebefe1e1ec65f38e6679d8158e3f67bb5554415e8b2ff1e8252e5265bd7b2bef"

# actionlint, the linter of GitHub Actions workflow files.
# upstream: github-release rhysd/actionlint
# osv: Go github.com/rhysd/actionlint
# checksums: https://github.com/rhysd/actionlint/releases/download/v{version}/actionlint_{version}_checksums.txt
ACTIONLINT_PINNED_VERSION="1.7.12"
ACTIONLINT_VERSION="${ACTIONLINT_VERSION:-${ACTIONLINT_PINNED_VERSION}}"
# asset: https://github.com/rhysd/actionlint/releases/download/v{version}/actionlint_{version}_linux_amd64.tar.gz
ACTIONLINT_SHA256_AMD64="8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8"
# asset: https://github.com/rhysd/actionlint/releases/download/v{version}/actionlint_{version}_linux_arm64.tar.gz
ACTIONLINT_SHA256_ARM64="325e971b6ba9bfa504672e29be93c24981eeb1c07576d730e9f7c8805afff0c6"

# v2.15.1 also RENAMED the release assets from `hadolint-Linux-x86_64` to
# `hadolint-linux-x86_64` (lower-case "l"). The previous installer resolved
# "latest" and then composed the old capitalised name, so every run since that
# release 404ed on the real latest and silently fell back to its hard-coded
# v2.14.0 -- a pin nobody chose, reached through a failure nobody saw. Pinning
# the version fixes the asset name along with it.
# upstream: github-release hadolint/hadolint
# osv: Hackage hadolint
# checksums: https://github.com/hadolint/hadolint/releases/download/v{version}/checksums.sha256
HADOLINT_PINNED_VERSION="2.17.0"
HADOLINT_VERSION="${HADOLINT_VERSION:-${HADOLINT_PINNED_VERSION}}"
# asset: https://github.com/hadolint/hadolint/releases/download/v{version}/hadolint-linux-x86_64
HADOLINT_SHA256_X86_64="f6b18723466c74b16396a3d9a7018a7822592978a7246ddb6f4e2de1357706b3"
# asset: https://github.com/hadolint/hadolint/releases/download/v{version}/hadolint-linux-arm64
HADOLINT_SHA256_ARM64="10253e832d05a2a0abeae267260d2b046517b7e6249340f55672b6eb300f6ecf"

# The CodeQL CLI ships as one ~1 GB bundle. `releases/latest/download/...` was a
# double moving target: a new bundle every few weeks AND no way to state which
# one a given scan used. The same repository also releases the CodeQL ACTION
# (`v4.x`), which is why the checker compares tags within one release line --
# the bundle is only ever moved to another `codeql-bundle-v*` release.
# The bundle is no package in any advisory database; advisories against the
# CodeQL ACTION are tracked through its own `uses:` pins.
# upstream: github-release github/codeql-action
# osv: none
# checksums: https://github.com/github/codeql-action/releases/download/{version}/codeql-bundle-linux64.tar.gz.checksum.txt
CODEQL_BUNDLE_PINNED_VERSION="codeql-bundle-v2.27.7"
CODEQL_BUNDLE_VERSION="${CODEQL_BUNDLE_VERSION:-${CODEQL_BUNDLE_PINNED_VERSION}}"
# asset: https://github.com/github/codeql-action/releases/download/{version}/codeql-bundle-linux64.tar.gz
CODEQL_BUNDLE_SHA256_LINUX64="3305b7323394d5a0e31b1804bdb6869ecb79417d14b8a7d1ae66e5fdc347ff60"

# upstream: github-release google/osv-scanner
# osv: Go github.com/google/osv-scanner/v2
# checksums: https://github.com/google/osv-scanner/releases/download/v{version}/osv-scanner_SHA256SUMS
OSV_SCANNER_PINNED_VERSION="2.8.1"
OSV_SCANNER_VERSION="${OSV_SCANNER_VERSION:-${OSV_SCANNER_PINNED_VERSION}}"
# asset: https://github.com/google/osv-scanner/releases/download/v{version}/osv-scanner_linux_amd64
OSV_SCANNER_SHA256_AMD64="57f5f728d1d2e5fe74c38e9e900d3ce707316b206360cfc3a798eb997d183b1f"
# asset: https://github.com/google/osv-scanner/releases/download/v{version}/osv-scanner_linux_arm64
OSV_SCANNER_SHA256_ARM64="883a9bd165b837e92a745ec87d7a307d663420009f553d1a78415a399a7d63fc"

# Checkov, the IaC misconfiguration scanner. It ships no binary -- it is a PyPI
# package -- so it is written as a pinned version with a digest rather than as a
# `*_SPEC` like Semgrep: `checkov/run.sh` downloads the release's universal wheel
# by name, refuses it unless its SHA-256 matches the one below, and only then
# hands that file to pip. The asset is PyPI's by-name download path, which
# redirects to the file's content-addressed location, so a bump re-derives the
# digest the way it does for any release binary. The wheel's dependencies are
# resolved by pip within the ranges the wheel declares, binary-only.
# upstream: pypi checkov
CHECKOV_PINNED_VERSION="3.4.16"
CHECKOV_VERSION="${CHECKOV_VERSION:-${CHECKOV_PINNED_VERSION}}"
# asset: https://files.pythonhosted.org/packages/py3/c/checkov/checkov-{version}-py3-none-any.whl
CHECKOV_SHA256="a95ac79cca034a6c96a6a3e12607103e4d3380dd169c4ed02e1d6bf443fb1a38"

# --- Language tooling --------------------------------------------------------

# Go itself, one pin per release line. No template can source this file for it,
# so the dependency-update checker keeps every copy on the pin of its line:
# `go-version:` (GitHub Actions), the `GoTool@0` `version:` (Azure DevOps) and
# every `golang:<release>` image (GitLab CI, Dockerfiles), which moves to the
# new release's tag at the digest that tag resolves to. A copy on a line no pin
# holds fails the check. The Go vulnerability database files the `go` command's
# advisories apart from the standard library's, so both are asked about.
# One line is held, the one everything here builds on. That includes
# `global/containers/golang.1.27-awscli`, whose folder and published tag are
# named after it, so moving to a new line renames that image too.
# upstream: go-toolchain golang.org/toolchain track=1.27
# osv: Go stdlib toolchain
GO_PINNED_VERSION="1.27.5"

# upstream: github-release golangci/golangci-lint
# osv: Go github.com/golangci/golangci-lint/v2
# checksums: https://github.com/golangci/golangci-lint/releases/download/v{version}/golangci-lint-{version}-checksums.txt
GOLANGCI_LINT_PINNED_VERSION="2.16.0"
GOLANGCI_LINT_VERSION="${GOLANGCI_LINT_VERSION:-${GOLANGCI_LINT_PINNED_VERSION}}"
# asset: https://github.com/golangci/golangci-lint/releases/download/v{version}/golangci-lint-{version}-linux-amd64.tar.gz
GOLANGCI_LINT_SHA256_AMD64="9bb2f6f4a1d527a30f4dbf185efcb6435e86578f3bef62eb0a476467ca15e758"
# asset: https://github.com/golangci/golangci-lint/releases/download/v{version}/golangci-lint-{version}-linux-arm64.tar.gz
GOLANGCI_LINT_SHA256_ARM64="528fd13315d32c624407cbd1f8e0193cbb469c3911ff5c998fbc5a40091e1066"

# The shared golangci-lint configuration is Marat Reimers' "golden config" with
# this repository's adjustments on top. It is vendored, not fetched at run time,
# so a consumer's lint verdict changes only when a reviewed pull request
# changes it -- and vendoring is how a copy goes stale without anyone noticing,
# which is what this pin prevents. A bump re-applies the adjustments to the new
# release with a three-way merge from the upstream file the copy was taken from
# (its SHA-256 below), refuses on any conflict, and never moves past the
# golangci-lint binary pinned above: a configuration naming a linter that binary
# does not have fails every consumer's lint job. A release that switches a
# linter on or off says so in the pull request, because it changes what every
# consumer's lint job reports.
# upstream: github-release maratori/golangci-lint-config ceiling=GOLANGCI_LINT
# vendored: global/scripts/languages/golang/golangci-lint/.golangci.yml
# osv: none
GOLANGCI_LINT_CONFIG_PINNED_VERSION="2.16.0"
# asset: https://raw.githubusercontent.com/maratori/golangci-lint-config/v{version}/.golangci.yml
GOLANGCI_LINT_CONFIG_SHA256="545cbf0088908dcf408eb1b4801eef69953360dfe7a61e726088da31ec5e1a8c"

# Guardsquare publishes no checksum manifest, so this digest rests on the asset
# alone.
# upstream: github-release Guardsquare/proguard
# osv: Maven com.guardsquare:proguard-base
PROGUARD_PINNED_VERSION="7.10.0"
PROGUARD_VERSION="${PROGUARD_VERSION:-${PROGUARD_PINNED_VERSION}}"
# asset: https://github.com/Guardsquare/proguard/releases/download/v{version}/proguard-{version}.tar.gz
PROGUARD_SHA256="fbff4dfe037d0724ff767ad555c06ebd14063ccf99a657cf05a69e6f2610da21"

# GoReleaser is deliberately held at 1.x: the v2 release is a breaking
# configuration change, so bumping it is a migration for every consumer, not a
# version bump. Pinning it here does not decide that migration either way.
# upstream: github-release goreleaser/goreleaser track=1
# osv: Go github.com/goreleaser/goreleaser
# checksums: https://github.com/goreleaser/goreleaser/releases/download/v{version}/checksums.txt
GORELEASER_PINNED_VERSION="1.26.2"
GORELEASER_VERSION="${GORELEASER_VERSION:-${GORELEASER_PINNED_VERSION}}"
# asset: https://github.com/goreleaser/goreleaser/releases/download/v{version}/goreleaser_{version}_amd64.deb
GORELEASER_SHA256_AMD64_DEB="2710e9740185be82b6929c78b695b455a09975e231bddbb8e295f1cc1b591d4b"

# --- Ansible tooling ---------------------------------------------------------

# ansible-lint, the linter `make ansible-lint` runs over playbooks, roles and
# collections. Like Checkov it is a PyPI package with no binary, so it is pinned
# the same way: `ansible-lint/run.sh` downloads the release's universal wheel by
# name, refuses it unless its SHA-256 matches the one below, and only then hands
# that file to pip, binary-only, in a virtualenv of its own. Its dependencies --
# ansible-core among them, whose `ansible-playbook --syntax-check` the lint runs
# -- are resolved by pip within the ranges the wheel declares.
# upstream: pypi ansible-lint
ANSIBLE_LINT_PINNED_VERSION="26.11.1"
ANSIBLE_LINT_VERSION="${ANSIBLE_LINT_VERSION:-${ANSIBLE_LINT_PINNED_VERSION}}"
# asset: https://files.pythonhosted.org/packages/py3/a/ansible-lint/ansible_lint-{version}-py3-none-any.whl
ANSIBLE_LINT_SHA256="c1d2c1cec0448ffae4df0d8960114936c403343fe988dccd9e609726fe851ffa"

# --- Terraform / Terragrunt tooling ------------------------------------------

# upstream: github-release terraform-linters/tflint
# osv: Go github.com/terraform-linters/tflint
# checksums: https://github.com/terraform-linters/tflint/releases/download/v{version}/checksums.txt
TFLINT_PINNED_VERSION="0.66.0"
TFLINT_VERSION="${TFLINT_VERSION:-${TFLINT_PINNED_VERSION}}"
# asset: https://github.com/terraform-linters/tflint/releases/download/v{version}/tflint_linux_amd64.zip
TFLINT_SHA256_AMD64="22be11cadc25cd02401e94c0ccc91aa63467debb8485c2a755d98f4c0a9d1e2e"
# asset: https://github.com/terraform-linters/tflint/releases/download/v{version}/tflint_linux_arm64.zip
TFLINT_SHA256_ARM64="1105a0a5ddee7cdac7957a3475571a946b839192ea1bc0c722c6c4686001067e"

# upstream: github-release gruntwork-io/terragrunt
# osv: Go github.com/gruntwork-io/terragrunt
# checksums: https://github.com/gruntwork-io/terragrunt/releases/download/v{version}/SHA256SUMS
TERRAGRUNT_PINNED_VERSION="1.2.4"
TERRAGRUNT_VERSION="${TERRAGRUNT_VERSION:-${TERRAGRUNT_PINNED_VERSION}}"
# asset: https://github.com/gruntwork-io/terragrunt/releases/download/v{version}/terragrunt_linux_amd64
TERRAGRUNT_SHA256_AMD64="333353b0cf5de257062f8794028f6dafe3c321782776b3ae8462954afa740bf7"
# asset: https://github.com/gruntwork-io/terragrunt/releases/download/v{version}/terragrunt_linux_arm64
TERRAGRUNT_SHA256_ARM64="4dcd248653a7570030e2c8ef9df81473ed0fb22854cc792a39710a43567d5539"

# `rios0rios0/terra` is first-party, which changes nothing about the download:
# the templates fetched `install.sh` from the `main` BRANCH and piped it into a
# shell, so a bad commit on that branch reached every consumer's runner
# immediately, with no release and no review gate in between.
# Its tags carry no `v`, so they are not Go module versions and no advisory
# database can name one of its releases.
# `cooldown=0` is a one-time exception, not a policy. 1.20.1 is the first
# release with rios0rios0/terra#386, which lets `terra install` look Terraform's
# version up on GitHub while HashiCorp's version service is down (KI-11 in
# `.docs/known-issues.md`). It was adopted during such an outage, on the day it
# was published instead of a week after, with its build provenance verified.
# Remove the option once 1.20.1 is past the default cooldown (2027-01-05), so
# the next release waits the full week again.
# upstream: github-release rios0rios0/terra cooldown=0
# osv: none
# checksums: https://github.com/rios0rios0/terra/releases/download/{version}/checksums.txt
TERRA_PINNED_VERSION="1.20.1"
TERRA_VERSION="${TERRA_VERSION:-${TERRA_PINNED_VERSION}}"
# asset: https://github.com/rios0rios0/terra/releases/download/{version}/terra-{version}-linux-amd64.tar.gz
TERRA_SHA256_AMD64="3cb7e36c445107bb952147e56a222d59551898b2a78e07505c8294d7b0e37b37"
# asset: https://github.com/rios0rios0/terra/releases/download/{version}/terra-{version}-linux-arm64.tar.gz
TERRA_SHA256_ARM64="f2d755ff1f6cc72fe7efde929832299dd13d86a28336d7e484ff6b8b19cf48c5"

# --- Helm charts and Argo CD tooling -----------------------------------------

# Argo CD renders a chart with the Helm it bundles, and every Argo CD line from
# 3.5 on bundles Helm 4, so a chart is checked here by the major that renders
# it. `track=4` holds the pin there: Helm publishes two majors side by side, and
# the next one is a decision for every consumer rather than an update. The
# binaries live on get.helm.sh, not on the GitHub releases, and each
# has a checksum file of its own, which no single `# checksums:` line can name;
# both digests below were compared with those files when this pin was taken.
# The helm family's templates install the same release through the platform's
# Helm installer task, whose default (`global/abstracts/helm-installer.yaml`)
# is an inline copy of this pin.
#
# `cooldown=4` is a one-time exception, not a policy. 4.3.3 is a security
# release (seven advisories against 4.3.2), which the advisory database did not
# list yet when this pin was taken, so the cooldown was not waived on its own.
# Remove the option once 4.3.3 is past the default cooldown (2026-12-13), so
# the next release waits the full week again.
# upstream: github-release helm/helm track=4 cooldown=4
# osv: Go helm.sh/helm/v4
HELM_PINNED_VERSION="4.3.3"
HELM_VERSION="${HELM_VERSION:-${HELM_PINNED_VERSION}}"
# asset: https://get.helm.sh/helm-v{version}-linux-amd64.tar.gz
HELM_SHA256_AMD64="6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656"
# asset: https://get.helm.sh/helm-v{version}-linux-arm64.tar.gz
HELM_SHA256_ARM64="4df87b2eb63600185b960efb3eb16524e4cc50a0165555943639fae4ca462637"

# upstream: github-release yannh/kubeconform
# osv: Go github.com/yannh/kubeconform
# checksums: https://github.com/yannh/kubeconform/releases/download/v{version}/CHECKSUMS
KUBECONFORM_PINNED_VERSION="0.8.0"
KUBECONFORM_VERSION="${KUBECONFORM_VERSION:-${KUBECONFORM_PINNED_VERSION}}"
# asset: https://github.com/yannh/kubeconform/releases/download/v{version}/kubeconform-linux-amd64.tar.gz
KUBECONFORM_SHA256_AMD64="9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883"
# asset: https://github.com/yannh/kubeconform/releases/download/v{version}/kubeconform-linux-arm64.tar.gz
KUBECONFORM_SHA256_ARM64="1f53fc8e81258197a35e8603054162a5af1de8c5af13746c71ab680d9534ed87"

# The JSON schemas kubeconform reads, as the commit of the repository that holds
# them, so a verdict on unchanged manifests cannot move overnight the way it
# does on kubeconform's own default, which reads a `master` branch. A commit in
# a raw.githubusercontent.com URL is immutable, and these are data read by a
# validator, never executed, so no digest sits beside them.
#
# `# upstream: none`, because neither repository releases what it holds: the
# catalog's newest tag is years behind its Argo CD schemas, and the other has no
# release at all. The scheduled check follows tags and has no kind for a branch's
# commits, so these two move by hand: take a commit past the cooldown, then run
# `make test ONLY=argocd-pipeline`, which needs the network for this. A pin left
# behind fails loudly: strict validation rejects a field the schema has not
# heard of yet.
# upstream: none datreeio/CRDs-catalog
CRDS_CATALOG_PINNED_VERSION="3eb90d47aba8d61919d4419dd38301536e32a94b"
CRDS_CATALOG_VERSION="${CRDS_CATALOG_VERSION:-${CRDS_CATALOG_PINNED_VERSION}}"
# upstream: none yannh/kubernetes-json-schema
KUBERNETES_JSON_SCHEMA_PINNED_VERSION="47163ead3738a996c3e30be9691bb37b8071d9d3"
KUBERNETES_JSON_SCHEMA_VERSION="${KUBERNETES_JSON_SCHEMA_VERSION:-${KUBERNETES_JSON_SCHEMA_PINNED_VERSION}}"

# --- Deployment tooling (50-deployment stage) --------------------------------

# upstream: github-release superfly/flyctl
# osv: Go github.com/superfly/flyctl
# checksums: https://github.com/superfly/flyctl/releases/download/v{version}/flyctl_{version}_checksums.txt
FLYCTL_PINNED_VERSION="0.5.41"
FLYCTL_VERSION="${FLYCTL_VERSION:-${FLYCTL_PINNED_VERSION}}"
# asset: https://github.com/superfly/flyctl/releases/download/v{version}/flyctl_{version}_Linux_x86_64.tar.gz
FLYCTL_SHA256_X86_64="dc28468e4c998e3c2f40dbd20cb76ab78a00e79300617706eb4f5bbd25abd303"
# asset: https://github.com/superfly/flyctl/releases/download/v{version}/flyctl_{version}_Linux_arm64.tar.gz
FLYCTL_SHA256_ARM64="77c9b1c8e19fecb04d59cad74dfa7d3a2be8a94a430f9d940cda6c1f603ca813"

# crane, from google/go-containerregistry. The Fly.io deploy copies the image
# the pipeline already delivered into registry.fly.io with it -- registry to
# registry, with no Docker daemon, which the deploy job deliberately does not
# have. The archive also carries `gcrane` and `krane`; only `crane` is
# extracted. Both digests were read from the release's `checksums.txt` and
# matched against the downloaded archives.
# upstream: github-release google/go-containerregistry
# osv: Go github.com/google/go-containerregistry
# checksums: https://github.com/google/go-containerregistry/releases/download/v{version}/checksums.txt
CRANE_PINNED_VERSION="0.22.1"
CRANE_VERSION="${CRANE_VERSION:-${CRANE_PINNED_VERSION}}"
# asset: https://github.com/google/go-containerregistry/releases/download/v{version}/go-containerregistry_Linux_x86_64.tar.gz
CRANE_SHA256_X86_64="0ab7a1d6932a213aed964ce97666c3077fe691c8606413674a8b3e0b9ec4cda0"
# asset: https://github.com/google/go-containerregistry/releases/download/v{version}/go-containerregistry_Linux_arm64.tar.gz
CRANE_SHA256_ARM64="898c0cff975f898a33e8c4580bdafb0e7c02c7faa33374e946762f97c4ab7110"

# mikefarah/yq, resolved by global/scripts/shared/resolve-yq.sh for the
# golangci-lint config merge. Four digests rather than the usual two because
# this is the one tool here resolved on macOS as well: `resolve_yq` runs from a
# developer's `make lint` as readily as from a runner, and the kislyuk `yq` that
# makes the resolution necessary is just as likely to be the one Homebrew or pip
# put on a Mac.
#
# The digest suffix carries the OS as well as the arch (`LINUX_AMD64`, not
# `AMD64`) because it names the release asset, and mikefarah publishes one
# asset per OS/arch pair: `yq_linux_amd64`, `yq_darwin_arm64`, and so on.
#
# Verified against the `checksums` file published with the release, whose
# SHA-256 lives in the column named by `checksums_hashes_order` -- the file
# carries 31 hashes per asset and no header, so reading the wrong column yields
# a plausible-looking digest that matches nothing. The automated bump reads the
# `checksums-bsd` file from the same release instead, which names each
# algorithm on its own line (`SHA256 (yq_linux_amd64) = ...`), so there is no
# column to get wrong.
# upstream: github-release mikefarah/yq
# osv: Go github.com/mikefarah/yq/v4
# checksums: https://github.com/mikefarah/yq/releases/download/v{version}/checksums-bsd
YQ_PINNED_VERSION="4.55.1"
YQ_VERSION="${YQ_VERSION:-${YQ_PINNED_VERSION}}"
# asset: https://github.com/mikefarah/yq/releases/download/v{version}/yq_linux_amd64
YQ_SHA256_LINUX_AMD64="6e92be74575f4a03255b0aff9f7fcba37071a26c955387d4f62ca21ed4e190e9"
# asset: https://github.com/mikefarah/yq/releases/download/v{version}/yq_linux_arm64
YQ_SHA256_LINUX_ARM64="69d0349df0e6b6bcedc7261d4672c09169505fbbbce277e4a20dcec8ee7580e9"
# asset: https://github.com/mikefarah/yq/releases/download/v{version}/yq_darwin_amd64
YQ_SHA256_DARWIN_AMD64="112156510d0b78a31ed1a6dc7277bf6c7e7b8914a5792e6df3864614e2947a4d"
# asset: https://github.com/mikefarah/yq/releases/download/v{version}/yq_darwin_arm64
YQ_SHA256_DARWIN_ARM64="62907c8dd0e5b1679716271c7f9b1e21f09678f0a2d3b02cbad27d86b3189c13"

# The npm-published deploy clients (`wrangler`, `vercel`, `netlify-cli`) talk to
# a hosted API the vendor versions on their side, so these are the majors this
# repository has verified rather than exact builds. npm resolves the newest
# release within the major, which is what keeps a vendor's API deprecation from
# breaking every consumer at once -- but it does mean an unpinned patch. A
# consumer needing a byte-exact client sets the *_CLI_SPEC variable to an exact
# version. Publishing to Cloudflare does not use this wrangler, but the locked one
# in `global/scripts/deploy/cloudflare/wrangler/`, unless the caller names one.
# upstream: npm wrangler
WRANGLER_CLI_SPEC="${WRANGLER_CLI_SPEC:-wrangler@4}"
# upstream: npm vercel
VERCEL_CLI_SPEC="${VERCEL_CLI_SPEC:-vercel@69}"
# upstream: npm netlify-cli
NETLIFY_CLI_SPEC="${NETLIFY_CLI_SPEC:-netlify-cli@27}"

# --- Container images whose tag a release decides ----------------------------
# The SonarQube scanner image, written seven times: the `container:` of the
# five GitHub workflows that run it, the Azure DevOps `sonarqube.yaml` resource
# and GitLab CI's `.sonarqube` abstract. SonarSource publishes each scanner
# release as ONE exact tag (`<image version>_<scanner CLI version>`) and does
# not rebuild it -- `12.1.0.3233_8.0.1` has resolved to one digest since
# 2026-05-20 -- so the digest check alone kept this image on 12.1 while 12.2
# (2026-09-17) and 12.3 (2026-10-23) shipped, and reported nothing. The GitHub
# releases of the image's own repository carry exactly those tags, with the
# dates the cooldown reads. No advisory database indexes the image's versions;
# the image itself is scanned against the one it replaces before it moves.
# Reviewing a bump: a new scanner CLI can reword the messages that
# `global/scripts/tools/sonarqube/retry.sh` reads to tell a server that was away
# from a broken analysis, which `make test ONLY=sonarqube-auto-derive` pins one shape at a time.
# Tags have disappeared before (`6.2.1`, which these pipelines once pulled, no
# longer exists); should the pinned one go, its lookup fails, and with it the
# whole scheduled run, until this pin is moved by hand.
# upstream: github-release SonarSource/sonar-scanner-cli-docker
# osv: none
# image: sonarsource/sonar-scanner-cli
SONAR_SCANNER_CLI_PINNED_VERSION="12.5.0.4351_8.5.0"

# Node.js, as the GitLab CI JavaScript images (`node:<release>-trixie` in
# `gitlab/javascript/abstracts/`) and the Azure DevOps `UseNode@1` inputs name
# it: one exact release. Docker stops rebuilding a release's tag once the next
# one ships, so the digest check alone would leave those images on it for good
# -- KI-05 found `.npm` on Node 16.14.0 that way -- and nothing reads a
# `UseNode@1` input at all without this pin. Held to the 24 line: Node 25 and
# later ship no corepack, which every Yarn job enables. Bitnami's feed is the
# one OSV indexes Node.js itself in, so a release in use with a known
# vulnerability is forced out without waiting for the cooldown. GitHub Actions
# asks `setup-node` for `24` and gets the newest 24.x on every run, so it needs
# no copy here. Images of another line are left to the digest check while
# their tag is rolling (`node:22-alpine`, the deployment templates'); an exact
# tag of a line no pin holds is reported, since nothing would ever move it.
# upstream: github-release nodejs/node track=24
# osv: Bitnami node
# image: node
NODE_PINNED_VERSION="24.24.0"

# --- Miscellaneous -----------------------------------------------------------

# GitLab's own secure-files installer, used by the GitLab Go binary delivery
# job. It was fetched from the `main` branch and piped into bash inside the job
# that holds the project's signing material.
# A shell script with no package identity in any advisory database.
# upstream: gitlab-tag gitlab-org/incubation-engineering/mobile-devops/download-secure-files
# osv: none
SECURE_FILES_INSTALLER_PINNED_VERSION="v0.1.16"
SECURE_FILES_INSTALLER_VERSION="${SECURE_FILES_INSTALLER_VERSION:-${SECURE_FILES_INSTALLER_PINNED_VERSION}}"
# asset: https://gitlab.com/gitlab-org/incubation-engineering/mobile-devops/download-secure-files/-/raw/{version}/installer
SECURE_FILES_INSTALLER_SHA256="735418e1b52e6bc9c211383fb86f91ccc898f87ca4b575832737a84ec8d83a5f"


# stoml publishes no checksum manifest and no linux/arm64 build; the digest
# below was computed from the published amd64 artifact.
# upstream: github-release freshautomations/stoml
# osv: Go github.com/freshautomations/stoml
STOML_PINNED_VERSION="0.7.1"
STOML_VERSION="${STOML_VERSION:-${STOML_PINNED_VERSION}}"
# asset: https://github.com/freshautomations/stoml/releases/download/v{version}/stoml_linux_amd64
STOML_SHA256_AMD64="8420ad10d39ca568234186be89a60f8a8ece29bc2a91b4c8ad2e00ef73b626de"

# Go modules installed with `go install`. `@latest` used to be the norm here,
# which means the module proxy chose the version and `go.sum` verification only
# ever proved the bytes matched whatever version it chose -- integrity without
# identity.
# upstream: goproxy golang.org/x/vuln
GOVULNCHECK_PINNED_VERSION="v1.11.0"
GOVULNCHECK_VERSION="${GOVULNCHECK_VERSION:-${GOVULNCHECK_PINNED_VERSION}}"
# upstream: goproxy gotest.tools/gotestsum
GOTESTSUM_PINNED_VERSION="v1.13.0"
GOTESTSUM_VERSION="${GOTESTSUM_VERSION:-${GOTESTSUM_PINNED_VERSION}}"
# gocovmerge has never cut a tagged release; the module proxy's canonical
# identifier for it is this pseudo-version, which is as immutable as a tag.
# upstream: goproxy github.com/wadey/gocovmerge
GOCOVMERGE_PINNED_VERSION="v0.0.0-20160331181800-b5bfa59ec0ad"
GOCOVMERGE_VERSION="${GOCOVMERGE_VERSION:-${GOCOVMERGE_PINNED_VERSION}}"
# upstream: goproxy github.com/boumenot/gocover-cobertura
GOCOVER_COBERTURA_PINNED_VERSION="v1.6.0"
GOCOVER_COBERTURA_VERSION="${GOCOVER_COBERTURA_VERSION:-${GOCOVER_COBERTURA_PINNED_VERSION}}"
# upstream: goproxy github.com/jstemmer/go-junit-report/v2
GO_JUNIT_REPORT_PINNED_VERSION="v2.1.0"
GO_JUNIT_REPORT_VERSION="${GO_JUNIT_REPORT_VERSION:-${GO_JUNIT_REPORT_PINNED_VERSION}}"
# upstream: goproxy github.com/CycloneDX/cyclonedx-gomod
CYCLONEDX_GOMOD_PINNED_VERSION="v1.12.0"
CYCLONEDX_GOMOD_VERSION="${CYCLONEDX_GOMOD_VERSION:-${CYCLONEDX_GOMOD_PINNED_VERSION}}"

# Python and Ruby tools installed from their language registries.
#
# The pip call sites all pass `--only-binary :all:`. Installing from a source
# distribution executes that package's `setup.py` AS PART OF THE INSTALL, so an
# sdist is arbitrary code execution on the runner before the tool has even been
# invoked -- the same class of exposure as an npm `postinstall`. Every pin below
# was checked to resolve binary-only INCLUDING its full transitive tree, so the
# flag costs nothing today; if a future bump cannot resolve, that is a signal
# worth reading rather than a flag worth dropping. Each is the
# version `latest` resolved to when this pin was taken, so pinning changed no
# behaviour on the day it landed -- it only stopped the behaviour changing
# underneath a consumer afterwards.
#
# upstream: pypi pdm
PDM_SPEC="${PDM_SPEC:-pdm==2.30.0}"
# PDM does not pin its own dependencies, and `unearth` 0.19.0 (2026-10-27) breaks
# PDM 2.29.2 at install (`super(type, obj): obj (instance of PDMPyPIClient) is
# not an instance or subtype of type (Client)`), so it is installed beside PDM in
# the same `pip install`. Drop this pin when PDM moves to 2.29.4 or later (which
# requires `unearth>=0.19`, past the cooldown on 2026-11-03).
# upstream: pypi unearth
UNEARTH_SPEC="${UNEARTH_SPEC:-unearth==0.19.0}"
# `hishel` 2.0.0 (2026-11-05) removed `SyncSqliteStorage`, which PDM 2.29.4 imports
# when it builds its HTTP session, so every `pdm install` fails with
# `[AttributeError]: module 'hishel' has no attribute 'SyncSqliteStorage'`. It is
# installed beside PDM in the same `pip install`. Drop this pin when PDM moves to
# 2.29.6 or later (which requires `hishel>=2.0`, past the cooldown on 2026-11-12).
# upstream: pypi hishel
HISHEL_SPEC="${HISHEL_SPEC:-hishel==2.1.0}"
# upstream: pypi vulture
VULTURE_SPEC="${VULTURE_SPEC:-vulture==2.16}"
# upstream: pypi semgrep
SEMGREP_SPEC="${SEMGREP_SPEC:-semgrep==1.190.0}"
# upstream: rubygems bundler-audit
BUNDLER_AUDIT_SPEC="${BUNDLER_AUDIT_SPEC:-bundler-audit:0.9.3}"
# upstream: rubygems debride
DEBRIDE_SPEC="${DEBRIDE_SPEC:-debride:1.15.2}"
# upstream: npm knip
KNIP_SPEC="${KNIP_SPEC:-knip@6.58.0}"

# What checks a site made of plain files (`global/scripts/languages/static/`).
#
# upstream: npm html-validate
HTML_VALIDATE_SPEC="${HTML_VALIDATE_SPEC:-html-validate@11.30.0}"
# upstream: npm stylelint
STYLELINT_SPEC="${STYLELINT_SPEC:-stylelint@18.2.0}"
# upstream: npm stylelint-config-recommended
STYLELINT_CONFIG_SPEC="${STYLELINT_CONFIG_SPEC:-stylelint-config-recommended@19.1.0}"
# upstream: npm axe-core
AXE_CORE_SPEC="${AXE_CORE_SPEC:-axe-core@4.14.1}"
# upstream: npm lighthouse
LIGHTHOUSE_SPEC="${LIGHTHOUSE_SPEC:-lighthouse@13.9.1}"
# The library drives only the browser build its own release was made for, so the image that brings
# the browser (`static/browser/Dockerfile`) follows this pin.
# upstream: npm playwright-core
# image: mcr.microsoft.com/playwright
PLAYWRIGHT_SPEC="${PLAYWRIGHT_SPEC:-playwright-core@1.66.0}"
