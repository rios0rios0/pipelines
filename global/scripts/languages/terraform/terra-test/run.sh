#!/usr/bin/env sh
set -eu

# GitLab CI/CD leverages this variable to source shared helpers from the
# pipelines checkout. Matches the preamble used by every other run.sh.
if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi

# Runs `terraform test` across every module under modules/<name>/tests/,
# writing one JUnit file per module (requires Terraform >= 1.11, which the
# terra CLI already pins via `terra install`), aggregates them into one
# testsuites bundle, and emits a coverage summary. Root modules join the run
# only when `TERRA_TEST_ROOTS` opts them in (see below).
#
# Outputs (under $REPORT_PATH, default build/reports/):
#   - terra-tests/<module>.xml   per-module JUnit (from `terraform test -junit-xml`)
#   - terra-tests/<root>.xml     per-root JUnit, the root's path with `/` as `_`
#   - terra-tests.xml            aggregated <testsuites> bundle (for PublishTestResults)
#   - terra-coverage.md          human-readable coverage report
#   - terra-coverage.json        machine-readable coverage summary
#   - terra-coverage.xml         Cobertura breadth report (PublishCodeCoverageResults)
#   - terra-coverage-generic.xml SonarQube generic coverage, real files and lines
#
# Exits non-zero when any module's `terraform test` exits non-zero.
#
# Why the two coverage reports measure different things:
# `terra-coverage.xml` measures *breadth* — the share of modules that own a
# `tests/` directory with at least one case — mapped onto the Cobertura schema
# so the Azure DevOps Code Coverage tab has something to render, plus the
# aggregate case counts from JUnit. `terra-coverage-generic.xml` measures which
# `resource` / `data` / `module` / `output` / `check` blocks a test assertion
# actually references, reported against the real `.tf` file and the real line
# the block is declared on. Breadth answers "how much of the module tree is
# exercised at all?"; the generic report answers "which declarations does a
# test actually look at?" — at block granularity, not line granularity.

REPORT_PATH="${REPORT_PATH:-build/reports}"
TESTS_DIR="${REPORT_PATH}/terra-tests"

# Space-separated directories searched, at any depth, for ROOT modules that own
# a `tests/*.tftest.hcl` -- e.g. `stacks`, the default of the validate tier's
# `VALIDATE_ROOTS`. Without it a root module's `terraform test` suite is run by
# no tier at all: this one covers `modules/*/` and `validate` never runs a test.
# Empty by default, so a consumer that does not opt in runs exactly the module
# loop it ran before. Read from the environment; each platform's template sets
# it from its own option (GitHub Actions `terra_test_roots`, Azure DevOps
# `TERRA_TEST_ROOTS`, GitLab CI a variable of that name), and `make test
# TERRA_TEST_ROOTS=stacks` sets it locally. A root whose tests would APPLY with
# real providers is refused rather than run -- see the per-root loop below.
TERRA_TEST_ROOTS="${TERRA_TEST_ROOTS:-}"

# Share one provider cache across every `terraform init` in the loop below.
# Without this, each module downloads its own ~300 MB copy of `azurerm`,
# `kubernetes`, `helm`, etc. into `modules/<name>/.terraform/providers/...`
# and fills the runner disk. `test-all/run.sh` exports the same defaults,
# so this block is a no-op when this script is invoked via the orchestrator
# — it exists so a direct call of this tier, bypassing `test-all`, still
# gets the cache. See `test-all/run.sh` for the rationale
# behind `TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE`.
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
AGGREGATE_JUNIT="${REPORT_PATH}/terra-tests.xml"
COVERAGE_MD="${REPORT_PATH}/terra-coverage.md"
COVERAGE_JSON="${REPORT_PATH}/terra-coverage.json"
COVERAGE_COBERTURA="${REPORT_PATH}/terra-coverage.xml"
COVERAGE_GENERIC="${REPORT_PATH}/terra-coverage-generic.xml"

mkdir -p "${TESTS_DIR}"

# ---------- Root modules (TERRA_TEST_ROOTS) ----------
# Resolved before the guard, because a repository whose only tests sit in root
# modules may have no modules/ directory at all; `roots.sh` holds the selection
# rules. Nothing here runs while the variable is unset. A configured root that
# is not a directory is reported rather than skipped in silence: it is almost
# always a typo, and its tests would otherwise never run while every build stays
# green.
root_dirs=''
if [ -n "${TERRA_TEST_ROOTS}" ]; then
  # shellcheck source=/dev/null
  . "${SCRIPTS_DIR}/global/scripts/languages/terraform/terra-test/roots.sh"
  for search_root in ${TERRA_TEST_ROOTS}; do
    [ -d "${search_root}" ] \
      || echo "WARNING: TERRA_TEST_ROOTS names '${search_root}', which is not a directory; nothing under it is tested." >&2
  done
  root_dirs="$(terra_test_root_dirs)"
fi

# ---------- Guard: modules/ is optional ----------
if [ ! -d modules ] && [ -z "${root_dirs}" ]; then
  if [ -n "${TERRA_TEST_ROOTS}" ]; then
    echo "No modules/ directory and no root module tests under TERRA_TEST_ROOTS ('${TERRA_TEST_ROOTS}'); skipping terra-test."
  else
    echo "No modules/ directory; skipping terra-test."
  fi
  exit 0
fi

# ---------- Transient-registry resilience ----------
# `terraform init -upgrade` is the only step in the per-module loop that
# reaches the network: it re-resolves and re-verifies every provider against
# `registry.terraform.io`. `-upgrade` re-queries the registry for version
# metadata on *every* module (the shared plugin cache holds the binaries, but
# `-upgrade` still calls the registry), so a tree of N modules makes N
# independent registry round-trips — and the final leg of each one fetches the
# provider's `SHA256SUMS` + `.sig`, which for every community provider comes from
# github.com rather than the registry. The public registry intermittently
# returns `502`/`503` for minutes at a time and github.com throttles a repeated
# fan-out from one egress IP the same way; a single such blip on any module
# would otherwise fail `init` before any `terraform test` run block executes —
# surfacing as a non-zero exit with zero recorded test cases (the confusing
# "all cases passed, but exit 1" contradiction). Terraform's own retry is just
# 2 attempts, too short to ride out a flapping registry.
#
# Both halves of the answer now live in the shared helper: a local provider
# mirror that removes the repeated requests altogether, and the bounded linear
# backoff that rides out whatever still has to go over the wire. `|| true`
# because a machine with no local provider store is an ordinary state, not a
# failure — the loop then behaves exactly as it did before.
#
# ONE BEHAVIOUR CHANGE WORTH KNOWING: with a warm mirror, `-upgrade` resolves to
# the newest version present IN THE MIRROR rather than the newest published. That
# is the intended trade for this tier — the modules are exercised with
# `mock_provider` against ephemeral state, so a provider that is one patch behind
# changes nothing, and determinism across a run is worth more than freshness. A
# scheduled build that genuinely wants upstream resolution sets
# `TF_PROVIDER_MIRROR=off`.
#
# `terraform test` is deliberately NOT retried: a test failure must surface
# immediately and deterministically, never be masked by a re-run.
# shellcheck source=/dev/null
. "${SCRIPTS_DIR}/global/scripts/shared/terraform-provider-mirror.sh"
provider_mirror_configure || true
terraform_init_retry_defaults
trap 'provider_mirror_cleanup' EXIT

# ---------- Per-module run ----------
total=0
tested=0
skipped_list=""
tested_list=""
exit_code=0

for mod in modules/*/; do
  # POSIX sh has no nullglob — an empty modules/ still enters the loop
  # once with the literal `modules/*/`, which would be counted as a
  # phantom module. Skip iterations where the glob didn't expand.
  [ -d "${mod}" ] || continue
  mod="${mod%/}"
  name="${mod##*/}"
  total=$((total + 1))

  if [ ! -d "${mod}/tests" ]; then
    skipped_list="${skipped_list} ${name}"
    continue
  fi

  # Skip empty tests/ directories — they would trip `terraform test` with
  # "no test files found" and mask real failures.
  if ! ls "${mod}"/tests/*.tftest.hcl > /dev/null 2>&1; then
    skipped_list="${skipped_list} ${name}"
    continue
  fi

  tested=$((tested + 1))
  tested_list="${tested_list} ${name}"
  junit_file="${TESTS_DIR}/${name}.xml"

  echo "Testing ${mod}..."
  # `-junit-xml` was added in Terraform 1.11. `terraform init -upgrade` makes
  # the module self-contained so parallel module builds don't share state;
  # `terraform_init_cached` serves the providers from the local mirror when it
  # can and rides out transient public-registry 5xx when it cannot, so a single
  # blip doesn't fail the whole suite (see the shared helper). Stdout is dropped
  # exactly as before — stderr is not, so registry errors stay in the CI log.
  # Absolute path is required because `terraform test` runs from ${mod}.
  junit_abs="$(cd "$(dirname "${junit_file}")" && pwd)/$(basename "${junit_file}")"
  if ! (cd "${mod}" && terraform_init_cached . -upgrade > /dev/null && terraform test -junit-xml="${junit_abs}"); then
    exit_code=1
    # Keep going so we still emit JUnit + coverage for the rest of the tree —
    # `exit_code` is honored at the end so CI correctly fails.
  fi
done

# ---------- Per-root run (TERRA_TEST_ROOTS) ----------
# Initialised with the validate tier's `-backend=false -input=false`, which
# differs from the module loop above in two deliberate ways:
#
# - `-backend=false`: a root module usually declares a backend, and configuring
#   it needs credentials and state access, for a `terraform test` that keeps its
#   state in memory anyway.
# - NO `-upgrade`. A root module may commit a `.terraform.lock.hcl`, and its
#   tests should exercise the provider versions that file locks, not the newest
#   the constraints allow. `-upgrade` would also rewrite that tracked file in the
#   working tree, and it would send every such root past the provider mirror:
#   `terraform_init_cached` reads an existing lock file with
#   `-lockfile=readonly`, which Terraform refuses to combine with `-upgrade`.
#   Without a lock file the flag makes no difference.
#
# A root is REFUSED, never run, when one of its test files would APPLY it with
# its real providers. `terraform test` applies every `run` block that does not
# set `command = plan`, and a root module carries its real provider
# configuration, so such a block creates real infrastructure with whatever
# credentials the job holds -- and under `-backend=false` the only record of it
# is the test process's in-memory state, so a cancelled job, an evicted runner
# or a failure before the implicit destroy orphans it. A root's tests must
# therefore set `command = plan` on every run block, or declare a
# `mock_provider` in that file; apply-time suites belong under `tests/e2e/`,
# which this tier never runs. `terra_test_root_apply_runs` (`roots.sh`) checks
# this before `init` and names each offending file and run block; the root then
# counts as one failed case, written as a JUnit so every report agrees with the
# exit code, and the next root still runs. The module loop above is
# deliberately not checked, so its behaviour is unchanged.
#
# Roots stay out of the module breadth metric (`modules tested` and the
# Cobertura and generic coverage reports), which keeps meaning "modules tested
# / modules"; their cases still count in the JUnit and the totals, and a
# failure fails the run. Each JUnit is named after the root's PATH, not its
# basename, so `stacks/one/app` and `stacks/two/app` -- or a root and a module
# of the same name -- do not overwrite each other. A leading `.` becomes `_`
# because the aggregation below globs `*.xml`, which never matches a name
# starting with one.

# Writes a refused root's JUnit: one failed case carrying the findings, so the
# test report, the merged JUnit and the summary below count the refusal rather
# than a red job publishing only green results. It also replaces any stale JUnit
# a previous, passing run left at that path.
#   $1 JUnit file  $2 root  $3 the findings `terra_test_root_apply_runs` printed
write_refusal_junit() {
  refusal_file="$1"
  refusal_module="$2"
  refusal_text="$3"
  refusal_name="$(printf '%s' "$refusal_module" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g')"
  {
    printf '<?xml version="1.0" encoding="UTF-8"?><testsuites>\n'
    printf '  <testsuite name="%s" tests="1" skipped="0" failures="1" errors="0">\n' "${refusal_name}"
    printf '    <testcase name="refused: terraform test would apply real providers" classname="%s" time="0">\n' "${refusal_name}"
    printf '      <failure message="a run block would apply this root module with its real providers; set command = plan or declare a mock_provider"><![CDATA[\n'
    printf '%s\n' "$refusal_text" | sed 's/]]>/]]]]><![CDATA[>/g'
    printf ']]></failure>\n'
    printf '    </testcase>\n'
    printf '  </testsuite>\n'
    printf '</testsuites>\n'
  } > "$refusal_file"
}

roots_tested=0
roots_refused=0
tested_roots=''
refused_roots=''
for root in ${root_dirs}; do
  junit_name="$(printf '%s' "${root}" | tr '/' '_')"
  case "${junit_name}" in
    .*) junit_name="_${junit_name#.}" ;;
    *) ;;
  esac
  junit_file="${TESTS_DIR}/${junit_name}.xml"
  apply_runs="$(terra_test_root_apply_runs "${root}")"
  if [ -n "${apply_runs}" ]; then
    roots_refused=$((roots_refused + 1))
    refused_roots="${refused_roots} ${root}"
    exit_code=1
    {
      echo "ERROR: refusing to test ${root}: terraform test would apply it with its real providers."
      printf '%s\n' "${apply_runs}" | sed 's/^/  /'
      printf '%s\n' '  A run block applies unless it sets `command = plan`. Add `command = plan` to each run block above,' \
        '  or declare a `mock_provider` for the providers in that file; apply-time suites belong under tests/e2e/.'
    } >&2
    write_refusal_junit "${junit_file}" "${root}" "${apply_runs}"
    continue
  fi
  roots_tested=$((roots_tested + 1))
  tested_roots="${tested_roots} ${root}"
  junit_abs="$(cd "$(dirname "${junit_file}")" && pwd)/$(basename "${junit_file}")"
  echo "Testing ${root}..."
  if ! (cd "${root}" && terraform_init_cached . -backend=false -input=false > /dev/null && terraform test -junit-xml="${junit_abs}"); then
    exit_code=1
  fi
done

# ---------- Aggregate JUnit ----------
# Flatten every per-module <testsuites>/<testsuite> into one bundle. A plain
# concatenation breaks the XML (one <?xml?> header per file, multiple root
# elements); this sed drops the XML declarations and the outer <testsuites>
# wrappers, producing a single well-formed document.
{
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="terra-test">\n'
  if ls "${TESTS_DIR}"/*.xml > /dev/null 2>&1; then
    # Strip the XML prolog and the outer <testsuites ...> / </testsuites>
    # lines. Keeps every <testsuite> block intact.
    sed -e '/<?xml/d' \
        -e 's|<testsuites[^>]*>||g' \
        -e 's|</testsuites>||g' \
        "${TESTS_DIR}"/*.xml
  fi
  printf '</testsuites>\n'
} > "${AGGREGATE_JUNIT}"

# ---------- Parse aggregate counts ----------
# Sum every `tests=` and `failures=` attribute across all <testsuite> lines.
# Using `grep -oE` + awk keeps this dependency-free (no xmllint/jq needed).
tests_total=$(grep -oE '<testsuite [^>]*tests="[0-9]+"' "${AGGREGATE_JUNIT}" 2>/dev/null \
              | grep -oE 'tests="[0-9]+"' | grep -oE '[0-9]+' \
              | awk '{s+=$1} END{print s+0}')
failures_total=$(grep -oE '<testsuite [^>]*failures="[0-9]+"' "${AGGREGATE_JUNIT}" 2>/dev/null \
                 | grep -oE 'failures="[0-9]+"' | grep -oE '[0-9]+' \
                 | awk '{s+=$1} END{print s+0}')
errors_total=$(grep -oE '<testsuite [^>]*errors="[0-9]+"' "${AGGREGATE_JUNIT}" 2>/dev/null \
               | grep -oE 'errors="[0-9]+"' | grep -oE '[0-9]+' \
               | awk '{s+=$1} END{print s+0}')
passed_total=$((tests_total - failures_total - errors_total))

if [ "${total}" -gt 0 ]; then
  module_pct=$(( (tested * 100) / total ))
else
  module_pct=0
fi

# ---------- Markdown report ----------
{
  printf '# Terra Test Coverage\n\n'
  printf 'Generated by `global/scripts/languages/terraform/terra-test/run.sh`.\n\n'
  printf '## Summary\n\n'
  printf '| Metric | Value |\n'
  printf '|--------|-------|\n'
  printf '| Modules tested | **%d / %d (%d%%)** |\n' "${tested}" "${total}" "${module_pct}"
  if [ -n "${TERRA_TEST_ROOTS}" ]; then
    printf '| Root modules tested (`TERRA_TEST_ROOTS`) | %d |\n' "${roots_tested}"
  fi
  printf '| Test cases | %d |\n' "${tests_total}"
  printf '| Passed | %d |\n' "${passed_total}"
  printf '| Failed | %d |\n' "${failures_total}"
  printf '| Errored | %d |\n\n' "${errors_total}"

  printf '## Modules with tests\n\n'
  if [ -z "${tested_list}" ]; then
    printf '_None._\n\n'
  else
    for n in ${tested_list}; do printf -- '- `%s`\n' "${n}"; done
    printf '\n'
  fi

  printf '## Modules without tests\n\n'
  if [ -z "${skipped_list}" ]; then
    printf '_All modules have tests._\n\n'
  else
    printf '_Add a `tests/<name>.tftest.hcl` to include these._\n\n'
    for n in ${skipped_list}; do printf -- '- `%s`\n' "${n}"; done
    printf '\n'
  fi

  if [ -n "${TERRA_TEST_ROOTS}" ]; then
    printf '## Root modules tested (`TERRA_TEST_ROOTS`)\n\n'
    if [ -z "${root_dirs}" ]; then
      printf '_None found under `%s`._\n\n' "${TERRA_TEST_ROOTS}"
    elif [ -z "${tested_roots}" ]; then
      printf '_None: every root found was refused (below)._\n\n'
    else
      printf '_Their cases count in the totals above; they are not part of the module figures._\n\n'
      for n in ${tested_roots}; do printf -- '- `%s`\n' "${n}"; done
      printf '\n'
    fi
    if [ -n "${refused_roots}" ]; then
      printf '## Root modules refused (`TERRA_TEST_ROOTS`)\n\n'
      printf '_A test file would apply them with their real providers: a `run` block without `command = plan`, in a file with no `mock_provider`. Each counts as one failed case above; the job log names the files and run blocks._\n\n'
      for n in ${refused_roots}; do printf -- '- `%s`\n' "${n}"; done
      printf '\n'
    fi
  fi

  printf '## Notes\n\n'
  printf -- '- This summary measures *breadth*: the share of modules exercised by at least one `terraform test` case, combined with the aggregate pass/fail counts from JUnit. Terraform ships no native line-coverage metric, so the finest signal available is a static resolution of which declarations an assertion references — which is what the sibling report below does.\n'
  printf -- '- JUnit bundle: `%s` (point `PublishTestResults@2` at it).\n' "${AGGREGATE_JUNIT#${REPORT_PATH}/}"
  printf -- '- A finer report sits beside this one: `%s`, in the SonarQube generic coverage format, listing the real `.tf` file and line of every `resource`/`data`/`module`/`output`/`check` block and whether a test assertion references it.\n' "${COVERAGE_GENERIC#${REPORT_PATH}/}"
  printf -- '- Its granularity is the block, not the line: a 220-line `resource` counts as covered the moment a single one of its attributes is asserted on. That is inherent to measuring HCL declarations rather than executed statements, and is stated here rather than hidden.\n'
} > "${COVERAGE_MD}"

# ---------- Cobertura XML ----------
# Azure DevOps's `PublishCodeCoverageResults@2` renders the Code Coverage
# tab from a Cobertura XML. Terraform has no line-coverage metric, so we
# map our breadth signal onto the schema verbatim:
#
#   - Each module = one <class>.
#   - Each module treats "has a tests/ directory with a .tftest.hcl" as
#     a single line of covered code; no tests = one uncovered line.
#   - lines-valid = total modules; lines-covered = tested modules.
#
# That makes the DevOps Code Coverage tab show `tested/total` as a
# percentage — exactly the metric operators care about, published
# through the standard Azure channel instead of a bespoke artifact.
if [ "${total}" -gt 0 ]; then
  line_rate=$(awk -v c="${tested}" -v t="${total}" 'BEGIN{printf "%.4f", c/t}')
else
  line_rate="0.0"
fi
timestamp=$(date +%s)
{
  printf '<?xml version="1.0" encoding="UTF-8"?>\n'
  # `https`, though the URL 404s under either scheme -- the Cobertura DTD has
  # not been served for years and no consumer dereferences a DOCTYPE SYSTEM id
  # anyway. It stays because every other Cobertura producer emits it, and the
  # scheme changes because a clear-text URL in generated output is a finding
  # with no upside.
  printf '<!DOCTYPE coverage SYSTEM "https://cobertura.sourceforge.net/xml/coverage-04.dtd">\n'
  printf '<coverage line-rate="%s" branch-rate="0" lines-covered="%d" lines-valid="%d" branches-covered="0" branches-valid="0" complexity="0" version="terra-test" timestamp="%d">\n' \
    "${line_rate}" "${tested}" "${total}" "${timestamp}"
  printf '  <sources><source>modules</source></sources>\n'
  printf '  <packages>\n'
  printf '    <package name="modules" line-rate="%s" branch-rate="0" complexity="0">\n' "${line_rate}"
  printf '      <classes>\n'
  # Cover both tested and untested modules so the per-class view in ADO
  # reflects the full module tree, not just the passing subset.
  for n in ${tested_list}; do
    printf '        <class name="%s" filename="modules/%s/tests/" line-rate="1.0" branch-rate="0" complexity="0">\n' "${n}" "${n}"
    printf '          <methods/>\n'
    printf '          <lines><line number="1" hits="1"/></lines>\n'
    printf '        </class>\n'
  done
  for n in ${skipped_list}; do
    printf '        <class name="%s" filename="modules/%s/" line-rate="0.0" branch-rate="0" complexity="0">\n' "${n}" "${n}"
    printf '          <methods/>\n'
    printf '          <lines><line number="1" hits="0"/></lines>\n'
    printf '        </class>\n'
  done
  printf '      </classes>\n'
  printf '    </package>\n'
  printf '  </packages>\n'
  printf '</coverage>\n'
} > "${COVERAGE_COBERTURA}"

# ---------- SonarQube generic coverage XML ----------
# The Cobertura file above is a breadth signal dressed in a coverage schema.
# This one is the real thing: a static pass over the module tree that resolves
# which `resource`/`data`/`module`/`output`/`check` blocks a test assertion
# references, reported against the actual file and line. It is pure parsing —
# no terraform binary, no network, no credentials — so it runs even when the
# loop above bailed out early.
#
# Deliberately SOFT: a coverage report is a report, not a gate. The only thing
# allowed to fail this script is `exit_code` from `terraform test`. A host
# without Go, a generator not yet shipped in this checkout, or a parser that
# chokes on one exotic file must all degrade to a warning, never to a red
# build that hides a green test suite. The generator is Go, built from this
# checkout through go-helper.sh, so it needs Go 1.25 or newer on PATH -- which
# every template running this tier provisions for the Terratest tier anyway.
# The package path is written out in the call, not held in a variable:
# `.github/tests/test-go-module-toolchain.sh` finds the helpers a template
# reaches by reading `go_helper_run <path>` calls.
if ! command -v go > /dev/null 2>&1; then
  echo "WARNING: go not on PATH; skipping ${COVERAGE_GENERIC}" >&2
elif [ ! -f "${SCRIPTS_DIR}/global/scripts/languages/terraform/terra-test/coverage/main.go" ]; then
  echo "WARNING: the coverage generator is not in ${SCRIPTS_DIR}; skipping ${COVERAGE_GENERIC}" >&2
else
  # shellcheck source=/dev/null
  . "${SCRIPTS_DIR}/global/scripts/shared/go-helper.sh"
  go_helper_run global/scripts/languages/terraform/terra-test/coverage --repo-dir . --output "${COVERAGE_GENERIC}" \
    || echo "WARNING: the coverage generator failed; ${COVERAGE_GENERIC} may be missing or stale. If REPORT_PATH points outside the checkout, the generator refuses to write there by design -- use a path inside the repository." >&2
fi

# ---------- JSON report ----------
# Minimal JSON without jq — keeps this runnable on a cold CI agent.
json_list() {
  json_names="$1"
  # $1: space-separated list of names
  printed=0
  printf '['
  for n in $json_names; do
    [ "${printed}" -eq 1 ] && printf ','
    printf '"%s"' "${n}"
    printed=1
  done
  printf ']'
}

{
  printf '{\n'
  printf '  "modules": { "tested": %d, "total": %d, "percent": %d },\n' \
    "${tested}" "${total}" "${module_pct}"
  printf '  "test_cases": { "total": %d, "passed": %d, "failed": %d, "errored": %d },\n' \
    "${tests_total}" "${passed_total}" "${failures_total}" "${errors_total}"
  printf '  "tested_modules": '; json_list "${tested_list}"; printf ',\n'
  printf '  "untested_modules": '; json_list "${skipped_list}"; printf '\n'
  printf '}\n'
} > "${COVERAGE_JSON}"

echo
echo "terra-test coverage:"
echo "  modules tested   : ${tested}/${total} (${module_pct}%)"
if [ -n "${TERRA_TEST_ROOTS}" ]; then
  echo "  roots tested     : ${roots_tested} (TERRA_TEST_ROOTS='${TERRA_TEST_ROOTS}')"
  if [ "${roots_refused}" -gt 0 ]; then
    echo "  roots refused    : ${roots_refused} (a test would apply real providers; see above)"
  fi
fi
echo "  test cases       : ${tests_total} (passed=${passed_total} failed=${failures_total} errored=${errors_total})"
echo "  junit bundle     : ${AGGREGATE_JUNIT}"
echo "  coverage md      : ${COVERAGE_MD}"
echo "  coverage json    : ${COVERAGE_JSON}"
echo "  coverage cobertura: ${COVERAGE_COBERTURA}"
# Only announced when it exists: the generic report is a soft step, and naming
# a path the soft step just warned about skipping would be the one misleading
# line in this summary. `exit` follows, so the false branch cannot trip `set -e`.
[ -f "${COVERAGE_GENERIC}" ] && \
  echo "  coverage generic : ${COVERAGE_GENERIC}"

exit "${exit_code}"
