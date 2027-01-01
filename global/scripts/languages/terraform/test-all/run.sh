#!/usr/bin/env sh
set -eu

# GitLab CI/CD leverages this variable to source shared helpers from the
# pipelines checkout. Matches the preamble used by every other run.sh.
if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi

# Unified Terraform/Terra test runner: every test tier behind one entry point, which
# `make test` (terra.mk) runs. The tiers, in order:
#   terra-test  `terraform test` over `modules/*/tests/*.tftest.hcl`, plus the root modules
#               `TERRA_TEST_ROOTS` opts in
#   terratest   the Go suite under `tests/terratest/*.go`
#   structural  the repository's own `tests/structural.sh`
#   validate    `terraform validate` over the root modules -- only with ENABLE_VALIDATE=true,
#               because unlike the others it needs the network and, for private module
#               sources, credentials
# TERRA_TEST_TIERS, a space-separated list of those names, runs only those (`make test
# ONLY=structural`). CI's `test:all` job sets it to `terra-test terratest`: structural and
# validate run in jobs of their own there, beside it in the tests stage.
#
# Behavior:
#   1. Detect which tiers the consumer actually has.
#   2. If neither tier has tests, exit 0 with an empty JUnit so CI publishers
#      don't fail with "no test results". Repos with no tests are a valid
#      state — a stack-only repo with no modules is common.
#   3. Run each applicable tier in sequence (terra-test first, then
#      terratest). Each tier's own runner still emits its own artifacts.
#   4. Merge both JUnit files into `${REPORT_PATH}/junit-terra-all.xml` for
#      the single `PublishTestResults@2` / GitLab `artifacts:reports:junit` /
#      GitHub `actions/upload-artifact` consumer.
#   5. Propagate a non-zero exit from either tier so CI correctly fails.
#
# Outputs (under $REPORT_PATH, default build/reports/):
#   - terra-tests.xml          per-module `terraform test` aggregate (tier 1)
#   - terra-coverage.{md,json,xml}  terra-test coverage (tier 1)
#   - terra-coverage-generic.xml    terra-test block coverage, SonarQube
#                                   generic format (tier 1)
#   - junit-terratest.xml      terratest Go suite (tier 2)
#   - junit-terra-all.xml      merged JUnit across both tiers (this runner)
#
# Why a merged JUnit instead of two `PublishTestResults` tasks?
# Azure DevOps merges multiple publishes into one Tests tab, but GitLab CI
# and GitHub Actions don't — a second `reports: junit` / `upload-artifact`
# overwrites the first. The merged file is the portable contract.

REPORT_PATH="${REPORT_PATH:-build/reports}"

TIERS="${TERRA_TEST_TIERS:-terra-test terratest structural}"
if [ -z "${TERRA_TEST_TIERS:-}" ] && [ "${ENABLE_VALIDATE:-false}" = 'true' ]; then
  TIERS="${TIERS} validate"
fi
for tier in ${TIERS}; do
  case "${tier}" in
    terra-test | terratest | structural | validate) ;;
    *)
      echo "ERROR: unknown test tier '${tier}' (terra-test, terratest, structural, validate)" >&2
      exit 2
      ;;
  esac
done
# wants TIER: whether this run includes TIER.
wants() {
  wanted_tier="$1"
  case " ${TIERS} " in
    *" $wanted_tier "*) return 0 ;;
    *) return 1 ;;
  esac
}
# Honor the same `TESTS_DIR` override that `terratest/run.sh` exposes so
# consumers with a non-standard Terratest location (e.g., `test/terratest/`
# or `e2e/terratest/`) get consistent detection + execution from both the
# orchestrator and the tier runner. Defaults match the tier runner.
TESTS_DIR="${TESTS_DIR:-tests/terratest}"

# ---------- Shared Terraform provider cache ----------
# Both tiers run `terraform init` repeatedly — tier 1 once per module under
# `modules/*/`, tier 2 every time a Terratest Go test exercises a fixture.
# Without a shared plugin cache, every invocation downloads full copies of
# every provider into the local `.terraform/providers/...` tree. With
# provider binaries in the 100-300 MB range (`hashicorp/azurerm`,
# `hashicorp/kubernetes`, `hashicorp/helm`, `hashicorp/aws`, ...) and
# module counts in the dozens, peak disk use blows past the ~14 GB free
# space on a standard Azure-hosted / GitHub-hosted runner.
#
# Setting `TF_PLUGIN_CACHE_DIR` makes Terraform hard-link providers from
# a single cache directory, dropping peak disk use from tens of GB to
# ~1 GB regardless of how many modules run. `mkdir -p` is required:
# Terraform refuses to use a non-existent cache dir.
#
# `TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true` lets Terraform
# populate the cache even when `.terraform.lock.hcl` pins `zh:` (zip)
# hashes that don't match the already-extracted provider in the cache.
# Since the test harness runs against ephemeral state (plan-only via
# `mock_provider`, or apply against mocks), relaxing lock-file strictness
# here is safe and matches HashiCorp's documented guidance for shared
# CI caches. Consumers can override either variable before invoking this
# script.
#
# The cache is only half the story: it holds provider BINARIES, but every
# `terraform init` still runs the registry protocol per directory, and the
# last leg of that fetches each provider's `SHA256SUMS` + `.sig` — from
# github.com for every community provider. Tier 1 therefore serves providers
# from a local mirror instead (see
# `global/scripts/shared/terraform-provider-mirror.sh`), which honours
# `TF_PROVIDER_MIRROR` (`off` restores the pure-registry behaviour) and
# `TF_PROVIDER_MIRROR_DIR` (an extra store to search first). Both are read by
# the tier runner, so exporting them here reaches it.
if [ -z "${TF_PLUGIN_CACHE_DIR:-}" ]; then
  # Guard `HOME` so `set -u` doesn't abort on minimal CI/container images
  # that launch without it. Fall back to `TMPDIR` (or `/tmp`) so the cache
  # still lands on a writable path.
  if [ -n "${HOME:-}" ]; then
    TF_PLUGIN_CACHE_DIR="${HOME}/.terraform.d/plugin-cache"
  else
    TF_PLUGIN_CACHE_DIR="${TMPDIR:-/tmp}/terraform-plugin-cache"
  fi
fi
export TF_PLUGIN_CACHE_DIR
export TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE="${TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE:-true}"
mkdir -p "${TF_PLUGIN_CACHE_DIR}"

MERGED_JUNIT="${REPORT_PATH}/junit-terra-all.xml"
TERRA_JUNIT="${REPORT_PATH}/terra-tests.xml"
TERRATEST_JUNIT="${REPORT_PATH}/junit-terratest.xml"

TERRA_TEST_RUNNER="${SCRIPTS_DIR}/global/scripts/languages/terraform/terra-test/run.sh"
TERRATEST_RUNNER="${SCRIPTS_DIR}/global/scripts/languages/terraform/terratest/run.sh"
STRUCTURAL_RUNNER="${SCRIPTS_DIR}/global/scripts/languages/terraform/structural/run.sh"
VALIDATE_RUNNER="${SCRIPTS_DIR}/global/scripts/languages/terraform/validate/run.sh"

# ---------- Detect which tiers have tests ----------
has_terra_tests=0
has_terratest=0

if [ -d modules ]; then
  for mod in modules/*/; do
    # POSIX `sh` has no nullglob — an empty modules/ still iterates once
    # with the literal glob. Skip that phantom.
    [ -d "${mod}" ] || continue
    if [ -d "${mod}tests" ] && ls "${mod}tests"/*.tftest.hcl > /dev/null 2>&1; then
      has_terra_tests=1
      break
    fi
  done
fi

# Root modules that `TERRA_TEST_ROOTS` opts into tier 1, so a repository whose
# only `terraform test` files sit in root modules still runs the tier. Asked
# through `terra-test/roots.sh`, the same definition the tier runner executes,
# and only when the variable is set and the modules above found nothing.
if [ "${has_terra_tests}" -eq 0 ] && [ -n "${TERRA_TEST_ROOTS:-}" ]; then
  # shellcheck source=/dev/null
  . "${SCRIPTS_DIR}/global/scripts/languages/terraform/terra-test/roots.sh"
  if [ -n "$(terra_test_root_dirs)" ]; then
    has_terra_tests=1
  fi
fi

if [ -d "${TESTS_DIR}" ] && ls "${TESTS_DIR}"/*.go > /dev/null 2>&1; then
  has_terratest=1
fi

mkdir -p "${REPORT_PATH}"

# A tier left out of TIERS runs as if it had nothing to run.
wants terra-test || has_terra_tests=0
wants terratest || has_terratest=0

if [ "${has_terra_tests}" -eq 0 ] && [ "${has_terratest}" -eq 0 ] && ! wants structural && ! wants validate; then
  echo "No Terraform tests detected:"
  echo "  - no modules/*/tests/*.tftest.hcl files"
  if [ -n "${TERRA_TEST_ROOTS:-}" ]; then
    echo "  - no root module tests/*.tftest.hcl under TERRA_TEST_ROOTS ('${TERRA_TEST_ROOTS}')"
  fi
  echo "  - no ${TESTS_DIR}/*.go files"
  echo "Emitting an empty JUnit so the CI publisher doesn't fail and skipping."
  # Valid empty JUnit keeps `PublishTestResults@2` / GitLab / GitHub happy.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="terra-all"/>\n' > "${MERGED_JUNIT}"
  exit 0
fi

# ---------- Run tier 1: terra-test ----------
rc_terra_test=0
if ! wants terra-test; then
  :
elif [ "${has_terra_tests}" -eq 1 ]; then
  echo "=== Tier 1: terraform test (terra-test) ==="
  REPORT_PATH="${REPORT_PATH}" sh "${TERRA_TEST_RUNNER}" || rc_terra_test=$?
elif [ -n "${TERRA_TEST_ROOTS:-}" ]; then
  echo "Tier 1 skipped: no modules/*/tests/*.tftest.hcl and no root module tests under TERRA_TEST_ROOTS detected."
else
  echo "Tier 1 skipped: no modules/*/tests/*.tftest.hcl detected."
fi

# ---------- Run tier 2: terratest ----------
rc_terratest=0
if ! wants terratest; then
  :
elif [ "${has_terratest}" -eq 1 ]; then
  echo
  echo "=== Tier 2: terratest (Go suite under ${TESTS_DIR}/) ==="
  REPORT_PATH="${REPORT_PATH}" TESTS_DIR="${TESTS_DIR}" sh "${TERRATEST_RUNNER}" || rc_terratest=$?
else
  echo "Tier 2 skipped: no ${TESTS_DIR}/*.go detected."
fi

# ---------- Run tier 3: structural ----------
# No-op, with an empty-but-valid junit-structural.xml, when tests/structural.sh is absent.
rc_structural=0
STRUCTURAL_JUNIT=''
if wants structural; then
  echo
  echo "=== Tier 3: structural (tests/structural.sh) ==="
  REPORT_PATH="${REPORT_PATH}" sh "${STRUCTURAL_RUNNER}" || rc_structural=$?
  STRUCTURAL_JUNIT="${REPORT_PATH}/junit-structural.xml"
fi

# ---------- Run tier 4: validate ----------
# No-op, with an empty-but-valid junit-validate.xml, when VALIDATE_ROOTS (default `stacks`) is absent.
rc_validate=0
VALIDATE_JUNIT=''
if wants validate; then
  echo
  echo "=== Tier 4: terraform validate (root modules under ${VALIDATE_ROOTS:-stacks}) ==="
  REPORT_PATH="${REPORT_PATH}" sh "${VALIDATE_RUNNER}" || rc_validate=$?
  VALIDATE_JUNIT="${REPORT_PATH}/junit-validate.xml"
fi

# ---------- Merge JUnit files ----------
# A plain concatenation of two JUnit files breaks the XML (two `<?xml?>`
# prologs, two root `<testsuites>` elements). Strip the prolog and the
# outer `<testsuites ...>`/`</testsuites>` wrappers from each, then wrap
# every remaining `<testsuite>` block in one outer `<testsuites>` root.
{
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="terra-all">\n'
  for f in "${TERRA_JUNIT}" "${TERRATEST_JUNIT}" "${STRUCTURAL_JUNIT}" "${VALIDATE_JUNIT}"; do
    if [ -n "${f}" ] && [ -f "${f}" ]; then
      sed -e '/<?xml/d' \
          -e 's|<testsuites[^>]*>||g' \
          -e 's|</testsuites>||g' \
          "${f}"
    fi
  done
  printf '</testsuites>\n'
} > "${MERGED_JUNIT}"

echo
echo "=== terra test:all summary ==="
echo "  merged JUnit          : ${MERGED_JUNIT}"
[ -f "${REPORT_PATH}/terra-coverage.xml" ] && \
  echo "  coverage (Cobertura)  : ${REPORT_PATH}/terra-coverage.xml"
[ -f "${REPORT_PATH}/terra-coverage.md" ] && \
  echo "  coverage (Markdown)   : ${REPORT_PATH}/terra-coverage.md"
[ -f "${REPORT_PATH}/terra-coverage-generic.xml" ] && \
  echo "  coverage (Sonar)      : ${REPORT_PATH}/terra-coverage-generic.xml"
echo "  tier 1 (terra-test)   : exit=${rc_terra_test} (ran=${has_terra_tests})"
echo "  tier 2 (terratest)    : exit=${rc_terratest} (ran=${has_terratest})"
wants structural && echo "  tier 3 (structural)   : exit=${rc_structural}"
wants validate && echo "  tier 4 (validate)     : exit=${rc_validate}"

# Preserve the original failure code from whichever tier failed first so the
# CI surface shows a meaningful exit status instead of a generic 1.
for rc in "${rc_terra_test}" "${rc_terratest}" "${rc_structural}" "${rc_validate}"; do
  if [ "${rc}" -ne 0 ]; then
    exit "${rc}"
  fi
done
exit 0
