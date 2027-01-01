#!/usr/bin/env bash
#
# Validation for what keeps a Claude run that had no room to run from failing its pull request,
# in `reusable-claude-review.yaml` and `reusable-claude-mention.yaml`:
#
#   `Check the Claude token`   before the action: an empty CLAUDE_CODE_OAUTH_TOKEN skips Claude
#                              with a warning, where the action would post a tracking comment
#                              and then fail on the missing credential. A caller that sets
#                              `require_token` gets a failed job instead;
#   `continue-on-error`        on the action's step, the one step allowed to fail;
#   `Check why Claude failed`  after it, only when it failed: the job passes when the run ended
#                              on a usage or rate limit (`rate_limit`, every HTTP 429) or on a
#                              lack of credit (`billing_error`), and fails on every other reason.
#
# Before them, nine `claude-review / claude-review` runs of this repository failed in five days on
# `429 usage_limit_reached` -- "You've hit your weekly limit" -- each a red check that blocked a
# merge and mailed the owner, on pull requests nothing was wrong with.
#
# Asserts:
#   1. both workflows wire the three pieces the same way and run byte-identical scripts: nothing
#      after the token check runs without the token, the action's step is the only one that may
#      fail, the verdict follows it and reads its execution file, and the token is optional;
#   2. the token step: an empty or absent token skips Claude with a warning, a set one starts
#      it, `require_token` turns the warning into a failure, and the token never reaches the log;
#   3. the verdict, case by case, run against the execution file a real run wrote when the
#      weekly limit was reached (`fixtures/claude-usage-limit.json`) and variations of it: the
#      two known kinds pass with a warning, every other reason fails, and nothing a run wrote
#      reaches the log as a workflow command of its own;
#   4. a runner without jq is refused by name.
#
# Both steps are EXTRACTED FROM EACH WORKFLOW and run as the runner runs a `shell: bash` step
# (`bash -eo pipefail`), so what is tested is what the workflows execute.
#
# Runs OFFLINE: it needs bash, jq and mikefarah/yq (to read the steps out of the workflows).

set -u

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOWS_DIR="$SCRIPTS_DIR/.github/workflows"
FIXTURE="$SCRIPTS_DIR/.github/tests/fixtures/claude-usage-limit.json"
WORKFLOWS=(reusable-claude-review reusable-claude-mention)

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'
TESTS_PASSED=0
TESTS_FAILED=0

pass() { echo -e "${GREEN}  PASS: $1${NC}"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo -e "${RED}  FAIL: $1${NC}"; [[ -n "${2:-}" ]] && echo "        $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); }
assert_eq() { # assert_eq <description> <expected> <actual>
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$description"
  else
    fail "$description" "expected $(printf '%q' "$expected"), got $(printf '%q' "$actual")"
  fi
}

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT

YQ="$(
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
  resolve_yq "$WORK/yq" >&2 && printf '%s' "$YQ"
)"
[[ -n "$YQ" ]] || { echo "could not resolve mikefarah/yq; cannot run this suite" >&2; exit 1; }
command -v jq > /dev/null 2>&1 || { echo "jq is not on PATH; cannot run this suite" >&2; exit 1; }

STEPS='.jobs[].steps'
TOKEN_STEP="${STEPS}[] | select(.id == \"token\")"
CLAUDE_STEP="${STEPS}[] | select((.uses // \"\") | test(\"^anthropics/claude-code-action@\"))"
VERDICT_STEP="${STEPS}[] | select(.name == \"Check why Claude failed\")"
TOKEN_GATE="steps.token.outputs.present == 'true'"

# yq_of <workflow> <expression> -- one value read out of a workflow, empty when it is absent.
# Not `// ""`: yq's alternative operator also replaces a `false`, which `required:` is.
yq_of() {
  local value
  value="$("$YQ" eval "$2" "$WORKFLOWS_DIR/$1.yaml" 2> /dev/null)"
  [[ "$value" == 'null' ]] || printf '%s' "$value"
}

echo "=========================================="
echo "Claude runs that had no room to run"
echo "=========================================="

echo ""
echo "--- 1. The same three pieces, in both workflows ---"

for workflow in "${WORKFLOWS[@]}"; do
  "$YQ" eval "$TOKEN_STEP | .run" "$WORKFLOWS_DIR/$workflow.yaml" > "$WORK/$workflow-token.sh" 2> /dev/null
  "$YQ" eval "$VERDICT_STEP | .run" "$WORKFLOWS_DIR/$workflow.yaml" > "$WORK/$workflow-verdict.sh" 2> /dev/null
  claude_id="$(yq_of "$workflow" "$CLAUDE_STEP | .id")"

  assert_eq "$workflow.yaml takes CLAUDE_CODE_OAUTH_TOKEN as optional, so a caller without one starts the job" \
    'false' "$(yq_of "$workflow" '.on.workflow_call.secrets.CLAUDE_CODE_OAUTH_TOKEN.required')"

  assert_eq "...checks the token in its first step, which always runs" 'token|' \
    "$(yq_of "$workflow" "${STEPS}[0].id")|$(yq_of "$workflow" "${STEPS}[0].if")"
  assert_eq "...by bash, reading the secret through env:, never spliced into the script" \
    'bash ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}' \
    "$(yq_of "$workflow" "$TOKEN_STEP | .shell") $(yq_of "$workflow" "$TOKEN_STEP | .env.CLAUDE_CODE_OAUTH_TOKEN")"

  assert_eq "...which fails the job on an empty one only for a caller that asks for it" \
    'boolean false ${{ inputs.require_token }}' \
    "$(yq_of "$workflow" '.on.workflow_call.inputs.require_token.type') $(yq_of "$workflow" '.on.workflow_call.inputs.require_token.default') $(yq_of "$workflow" "$TOKEN_STEP | .env.REQUIRE_TOKEN")"

  # Nothing between the token check and the verdict may run without the token: its `if:` is the
  # token gate, or asks whether an output of a step that is itself gated is 'true' -- a skipped
  # step has no outputs, so the comparison is false. That is how the mention responder's fork
  # check sits between the token and the action.
  ungated=''
  gated_ids=' token '
  count="$("$YQ" eval "$STEPS | length" "$WORKFLOWS_DIR/$workflow.yaml" 2> /dev/null)"
  for ((index = 1; index < ${count:-0} - 1; index++)); do
    step_if="$(yq_of "$workflow" "${STEPS}[$index].if")"
    step_id="$(yq_of "$workflow" "${STEPS}[$index].id")"
    step_name="$(yq_of "$workflow" "${STEPS}[$index].name")"
    if [[ "$step_if" == "$TOKEN_GATE" ]] \
      || { [[ "$step_if" =~ ^steps\.([A-Za-z0-9_-]+)\.outputs\.[A-Za-z0-9_-]+\ ==\ \'true\'$ ]] \
        && [[ "$gated_ids" == *" ${BASH_REMATCH[1]} "* ]]; }; then
      [[ -n "$step_id" ]] && gated_ids="$gated_ids$step_id "
    else
      ungated="$ungated '$step_name' (if: '${step_if:-<none>}')"
    fi
  done
  assert_eq "...runs nothing between it and the verdict without the token" '' "$ungated"

  assert_eq "...lets the action's step fail without failing the job" 'true' \
    "$(yq_of "$workflow" "$CLAUDE_STEP | .[\"continue-on-error\"]")"
  assert_eq "...and no other step" '1' \
    "$("$YQ" eval "[${STEPS}[] | select(has(\"continue-on-error\"))] | length" "$WORKFLOWS_DIR/$workflow.yaml" 2> /dev/null)"

  assert_eq "...ends with the verdict, right after the action's step" \
    "$claude_id|Check why Claude failed" \
    "$(yq_of "$workflow" "${STEPS}[-2].id")|$(yq_of "$workflow" "${STEPS}[-1].name")"
  assert_eq "...which runs only when the action's step failed" "steps.$claude_id.outcome == 'failure'" \
    "$(yq_of "$workflow" "$VERDICT_STEP | .if")"
  assert_eq "...by bash, reading the execution file the action names" \
    "bash \${{ steps.$claude_id.outputs.execution_file }}" \
    "$(yq_of "$workflow" "$VERDICT_STEP | .shell") $(yq_of "$workflow" "$VERDICT_STEP | .env.EXECUTION_FILE")"
done

for script in token verdict; do
  if [[ -s "$WORK/reusable-claude-review-$script.sh" ]] \
    && cmp -s "$WORK/reusable-claude-review-$script.sh" "$WORK/reusable-claude-mention-$script.sh"; then
    pass "the two workflows run the same $script script"
  else
    fail "the two workflows run the same $script script" \
      "$(diff "$WORK/reusable-claude-review-$script.sh" "$WORK/reusable-claude-mention-$script.sh" | head -n 5)"
  fi
done
TOKEN_SCRIPT="$WORK/reusable-claude-review-token.sh"
VERDICT_SCRIPT="$WORK/reusable-claude-review-verdict.sh"

echo ""
echo "--- 2. The token ---"

# token <value|<unset>> [require_token] -- runs the extracted token step; leaves its output in OUT,
# its status in RC and what it wrote to GITHUB_OUTPUT in STEP_OUTPUT.
token() {
  local token_value="$1" require_token="${2:-}"
  local -a variables=(PATH="$PATH" GITHUB_OUTPUT="$WORK/github-output" REQUIRE_TOKEN="${require_token:-false}")
  [[ "$token_value" == '<unset>' ]] || variables+=(CLAUDE_CODE_OAUTH_TOKEN="$token_value")
  rm -f "$WORK/github-output"
  RC=0
  OUT="$(env -i "${variables[@]}" "$BASH" -eo pipefail "$TOKEN_SCRIPT" 2>&1)" || RC=$?
  STEP_OUTPUT="$(cat "$WORK/github-output" 2> /dev/null || printf '<none>')"
}

SKIPPED='::warning title=Claude did not run::CLAUDE_CODE_OAUTH_TOKEN is empty, so Claude was not started and this job passes. The caller passes no token, or the secret is not set where this repository can read it; set it to turn Claude on.'

token ''
assert_eq "an empty token skips Claude" 'present=false' "$STEP_OUTPUT"
assert_eq "...says why, in a warning" "$SKIPPED" "$OUT"
assert_eq "...and passes" 0 "$RC"

token '<unset>'
assert_eq "a token never passed skips Claude the same way" "0 present=false $SKIPPED" "$RC $STEP_OUTPUT $OUT"

token 'fixture-token-placeholder'
assert_eq "a token starts Claude" 'present=true' "$STEP_OUTPUT"
assert_eq "...and prints nothing, the token least of all" "0 " "$RC $OUT"

REQUIRED='::error title=Claude did not run::CLAUDE_CODE_OAUTH_TOKEN is empty, so Claude was not started, and the caller sets require_token, so this job fails. The caller passes no token, or the secret is not set where this repository can read it.'

for value in '' '<unset>'; do
  token "$value" true
  assert_eq "a caller that requires the token fails without one ('$value')" "1 present=false $REQUIRED" "$RC $STEP_OUTPUT $OUT"
done

token 'fixture-token-placeholder' true
assert_eq "...and starts Claude with one, printing nothing" "0 present=true " "$RC $STEP_OUTPUT $OUT"

echo ""
echo "--- 3. The verdict on a failed run ---"

# verdict <execution file> [PATH] -- runs the extracted verdict step; leaves its output in OUT
# and its status in RC.
verdict() {
  RC=0
  OUT="$(env -i PATH="${2:-$PATH}" EXECUTION_FILE="$1" "$BASH" -eo pipefail "$VERDICT_SCRIPT" 2>&1)" || RC=$?
}

# variant <name> <jq filter> [jq arguments...] -- the real run's messages, changed by the filter.
variant() {
  local name="$1" filter="$2"
  shift 2
  jq "$@" "$filter" "$FIXTURE" > "$WORK/$name.json" || { echo "could not build the $name fixture" >&2; exit 1; }
}

# The lines the step prints: a warning for a reason it knows, an error for every other one.
passed() { # passed <reason> [what the CLI said]
  printf '::warning title=Claude did not finish::%s%s. That is a state of the account, not of the change, so this job passes; re-run it once the account can run Claude again.' \
    "$1" "${2:+ ($2)}"
}
failed() { # failed <why>
  printf '::error title=Claude failed::%s. Only a usage limit or a lack of credit lets a failed run pass, so this job fails; the log of the step before this one says why.' "$1"
}
LIMIT='The Claude account reached a usage or rate limit'
NO_CREDIT='The Claude account has no credit left'
WEEKLY="You've hit your weekly limit · resets Dec 16, 2am (UTC)"

verdict "$FIXTURE"
assert_eq "the run that hit the weekly limit passes, saying so in the CLI's own words" "0 $(passed "$LIMIT" "$WEEKLY")" "$RC $OUT"

variant billing 'map(
  if .type == "assistant" then .error = "billing_error" | .message.content[0].text = "Credit balance is too low"
  elif .type == "result" then .result = "Credit balance is too low" | .api_error_status = 400
  else . end)'
verdict "$WORK/billing.json"
assert_eq "a run with no credit left passes" "0 $(passed "$NO_CREDIT" 'Credit balance is too low')" "$RC $OUT"

variant silent 'map(if .type == "result" then .result = null else . end)'
verdict "$WORK/silent.json"
assert_eq "...and so does a limit the CLI put no words to" "0 $(passed "$LIMIT")" "$RC $OUT"

# Every other kind the Agent SDK declares (`SDKAssistantMessageError`) fails, an overload
# included: the pinned CLI reports repeated 529s as `server_error`, the same kind as any 5xx.
for kind in authentication_failed oauth_org_not_allowed account_on_hold verification_required overloaded \
  server_error invalid_request model_not_found unknown max_output_tokens cloud_credential_error; do
  variant other-kind 'map(if .type == "assistant" then .error = $kind else . end)' --arg kind "$kind"
  verdict "$WORK/other-kind.json"
  assert_eq "a run that ended on $kind fails" "1 $(failed "Claude stopped on $kind")" "$RC $OUT"
done

variant completed 'map(if .type == "result" then .is_error = false else . end)'
verdict "$WORK/completed.json"
assert_eq "a run whose result is no error fails: the action failed for a reason of its own" \
  "1 $(failed 'Claude stopped on not_an_api_error')" "$RC $OUT"

variant max-turns 'map(select(.type != "assistant")
  | if .type == "result" then .subtype = "error_max_turns" | del(.api_error_status, .api_error, .api_error_origin) else . end)'
verdict "$WORK/max-turns.json"
assert_eq "a run that failed without an API error fails" "1 $(failed 'Claude stopped on not_an_api_error')" "$RC $OUT"

variant no-result 'map(select(.type != "result"))'
verdict "$WORK/no-result.json"
assert_eq "a run that never reached a result fails" "1 $(failed 'Claude stopped on no_result')" "$RC $OUT"

variant recovered '.[:3] + [.[2]
  | del(.error, .is_api_error_message, .api_error_status, .api_error, .api_error_params, .api_error_origin)
  | .message.content = [{"type": "text", "text": "The review is posted."}]] + .[3:]'
verdict "$WORK/recovered.json"
assert_eq "only the run's LAST top-level message decides: a limit it went on past is not why it failed" \
  "1 $(failed 'Claude stopped on not_an_api_error')" "$RC $OUT"

variant subagent 'map(if .type == "assistant" then .error = "authentication_failed" else . end)
  | .[:3] + [.[2] | .parent_tool_use_id = "toolu_fixture" | .error = "rate_limit"] + .[3:]'
verdict "$WORK/subagent.json"
assert_eq "...and a limit a subagent met after it does not count" \
  "1 $(failed 'Claude stopped on authentication_failed')" "$RC $OUT"

variant retried 'map(if .type == "assistant" then .error = "server_error" else . end)
  | .[:2] + [{"type": "system", "subtype": "api_retry", "attempt": 1, "max_retries": 10,
      "retry_delay_ms": 500, "error_status": 429, "error": "rate_limit", "session_id": .[0].session_id}] + .[2:]'
verdict "$WORK/retried.json"
assert_eq "...nor does a 429 the CLI retried before it failed on something else" \
  "1 $(failed 'Claude stopped on server_error')" "$RC $OUT"

verdict ''
assert_eq "an action that stopped before Claude ran fails: there is no execution file to read" \
  "1 $(failed 'The action stopped before Claude ran, and wrote no execution file')" "$RC $OUT"

verdict "$WORK/does-not-exist.json"
assert_eq "...nor at the path the action named" \
  "1 $(failed 'The action stopped before Claude ran, and wrote no execution file')" "$RC $OUT"

printf 'not json\n' > "$WORK/not-json.json"
verdict "$WORK/not-json.json"
assert_eq "an execution file that is not JSON fails" "1 $(failed 'Claude stopped on unreadable')" "$RC $OUT"

printf '{"type": "result", "is_error": true}\n' > "$WORK/object.json"
verdict "$WORK/object.json"
assert_eq "...and so does one that is not a list of messages" "1 $(failed 'Claude stopped on unreadable')" "$RC $OUT"

printf '[]\n[]\n' > "$WORK/two-lists.json"
verdict "$WORK/two-lists.json"
assert_eq "...or two of them" "1 $(failed 'Claude stopped on unrecognised')" "$RC $OUT"

variant injected-kind 'map(if .type == "assistant" then .error = "rate_limit\n::add-mask::x" else . end)'
verdict "$WORK/injected-kind.json"
assert_eq "a kind that is not one word is unrecognised, and never printed" \
  "1 $(failed 'Claude stopped on unrecognised')" "$RC $OUT"

variant injected-text 'map(if .type == "result" then .result = "50% used\r\n::error::spoofed\nline" else . end)'
verdict "$WORK/injected-text.json"
assert_eq "the CLI's words are escaped onto the warning's one line, so none can start a command" \
  "0 $(passed "$LIMIT" '50%25 used%0D%0A::error::spoofed%0Aline')" "$RC $OUT"

variant long-text 'map(if .type == "result" then .result = ("x" * 250) else . end)'
verdict "$WORK/long-text.json"
assert_eq "...and cut at 200 characters" "0 $(passed "$LIMIT" "$(printf 'x%.0s' {1..200})")" "$RC $OUT"

echo ""
echo "--- 4. What it needs ---"

mkdir -p "$WORK/no-jq" || exit 1
verdict "$FIXTURE" "$WORK/no-jq"
assert_eq "a runner without jq is refused by name, so even a known reason fails there" \
  "1 $(failed 'Reading why Claude failed needs jq on the runner')" "$RC $OUT"

echo ""
echo "=========================================="
echo -e "Passed: ${GREEN}$TESTS_PASSED${NC}"
echo -e "Failed: ${RED}$TESTS_FAILED${NC}"
echo "=========================================="

if [[ $TESTS_FAILED -gt 0 ]]; then
  echo -e "${RED}Claude known-failure validation FAILED${NC}"
  exit 1
fi
echo -e "${GREEN}Claude known-failure validation passed${NC}"
exit 0
