#!/usr/bin/env bash
set -e

# Pin the multi-arch contract on the shared `40-delivery/docker` composite
# action.
#
# Why a dedicated regression test exists:
#
# `code-guru` rolled out to an AKS cluster with `aks-workersarm-*` ARM
# workers and crashlooped with `exec /usr/local/bin/code-guru: exec format
# error` because the published image was a single-arch `linux/amd64`
# manifest. The fix wires `setup-qemu-action` + `setup-buildx-action`
# ahead of `docker/build-push-action` and exposes a `platforms` input that
# defaults to `linux/amd64,linux/arm64`. Each of those four pieces has a
# distinct silent-failure mode if it regresses:
#
#   - missing `setup-buildx-action` → default Docker builder silently
#     ignores `platforms:` and emits a single-arch manifest;
#   - missing `setup-qemu-action` → multi-arch builds that exec foreign-arch
#     binaries inside a `RUN` step (e.g., installer scripts) fail with a
#     misleading `exec format error` on the BUILD side;
#   - `platforms` input dropped or default narrowed to `linux/amd64` →
#     consumers silently regress to single-arch images;
#   - `platforms` not wired through `with:` on the build step → the input
#     is accepted but ignored, producing a silently single-arch manifest.
#
# These assertions catch each one before it ships.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ACTION_FILE="$SCRIPTS_DIR/github/global/stages/40-delivery/docker/action.yaml"

# `yq` is two unrelated programs sharing a name, and which one answers is decided by the machine:
# GitHub's `ubuntu-latest` preinstalls mikefarah/yq, while Debian and Ubuntu's own `yq` package
# and `pip install yq` are kislyuk's, which reads the expression as a FILENAME and rejects `eval`.
# These assertions used to call a bare `yq`, so this suite passed on GitHub's runners and failed
# on any Debian-ish workstation -- with `can't open '.linters.enable[]'`, which looks like a
# broken test rather than the wrong program. `make test` is what CONTRIBUTING tells people to run
# before submitting, so it has to mean the same thing everywhere. Resolved through the same helper
# the production script uses, so there is one implementation rather than two that can disagree.
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
. "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"

YQ=""
YQ_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$YQ_DIR"' EXIT
resolve_yq "$YQ_DIR" || { echo "could not resolve mikefarah/yq; cannot run this suite" >&2; exit 1; }

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

assert_true() {
  local description="$1"
  local condition="$2"
  if eval "$condition"; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_yq() {
  local description="$1"
  local expression="$2"
  local expected="$3"
  local actual
  actual=$("$YQ" "$expression" "$ACTION_FILE")
  if [[ "$actual" = "$expected" ]]; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description (got: '$actual', expected: '$expected')${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

# given: the shared docker delivery action exists at the canonical path
echo "=== Multi-arch contract on $ACTION_FILE ==="
assert_true \
  "the action file must exist (path is canonical and consumed by every *-docker.yaml workflow)" \
  "[ -f '$ACTION_FILE' ]"

# when: the file is parsed as YAML
# then: every piece of the multi-arch contract must be present
assert_yq \
  "the 'platforms' input must be declared so consumers can override at the call-site" \
  '.inputs.platforms.type' \
  'string'

assert_yq \
  "the 'platforms' default must publish a multi-arch manifest list (amd64 AND arm64), not a single-arch image" \
  '.inputs.platforms.default' \
  'linux/amd64,linux/arm64'

assert_yq \
  "'platforms' must be optional (consumers do not have to specify it for the multi-arch default to apply)" \
  '.inputs.platforms.required' \
  'false'

# Matched by action path + a 40-hex commit SHA rather than by `@v3`: every
# third-party action in this repository is pinned to an immutable commit, so an
# equality test against a moving tag would fail on the pin rather than on the
# thing it is meant to guard. The version each SHA corresponds to is carried in
# a trailing `# vX.Y.Z` comment, which yq strips -- so the assertions that need
# the version (the build-push major floor below) read the file as text instead.
assert_true \
  "'docker/setup-qemu-action' step must be present so RUN steps in arm64 builds can exec foreign-arch binaries via binfmt" \
  "\"$YQ\" -e '.runs.steps[] | select(.uses | test(\"^docker/setup-qemu-action@[0-9a-f]{40}\$\"))' '$ACTION_FILE' >/dev/null"

assert_true \
  "'docker/setup-buildx-action' step must be present — the default Docker builder silently ignores 'platforms:' and emits a single-arch manifest" \
  "\"$YQ\" -e '.runs.steps[] | select(.uses | test(\"^docker/setup-buildx-action@[0-9a-f]{40}\$\"))' '$ACTION_FILE' >/dev/null"

assert_yq \
  "'platforms' must be wired into the 'docker/build-push-action' step's 'with:' so the input actually reaches the build" \
  '(.runs.steps[] | select(.uses | test("^docker/build-push-action"))).with.platforms' \
  '${{ inputs.platforms }}'

# Given the dependency on the build-push-action, also hold the action major
# so a future bump that drops multi-arch support has to surface here. Read as
# TEXT, not through yq: the ref is an immutable commit SHA that carries no
# version, and the `# vX.Y.Z` comment that does carry it is a YAML comment yq
# discards. Asserting both halves on one line keeps the pin and the major floor
# coupled -- a bump that rewrites the SHA but forgets the comment fails here,
# rather than quietly deleting the only remaining record of which version runs.
assert_true \
  "'docker/build-push-action' must be SHA-pinned and at least v6 (multi-arch via buildx is stable from v6 onwards)" \
  "grep -qE \"uses: 'docker/build-push-action@[0-9a-f]{40}' # v([6-9]|[1-9][0-9]+)\\.\" '$ACTION_FILE'"

echo ""
echo "=== Results ==="
echo -e "Passed: ${GREEN}${TESTS_PASSED}${NC}"
echo -e "Failed: ${RED}${TESTS_FAILED}${NC}"

if [[ "$TESTS_FAILED" -gt 0 ]]; then
  exit 1
fi
