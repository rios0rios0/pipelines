#!/usr/bin/env bash
# Test script for the release to Amazon ECS (global/scripts/deploy/ecs/run.sh), its action and its
# workflow.
#
# The script runs for real against stand-ins for `aws`, `crane` and `curl` (fixtures/ecs), which answer
# in the shapes that Amazon gave to real releases and write down every call. So a test reads what was
# asked, in which order, and what was never asked. No network, no account.
#
# The first case is the one that costs most when it is wrong: after a failed change Amazon goes back to the
# old version and calls the service stable, and a step that waits for "stable" ends green.
set -uo pipefail

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export SCRIPTS_DIR
RUN_SH="$SCRIPTS_DIR/global/scripts/deploy/ecs/run.sh"
ACTION="$SCRIPTS_DIR/github/global/stages/50-deployment/ecs/action.yaml"
WORKFLOW="$SCRIPTS_DIR/.github/workflows/aws-ecs.yaml"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'
TESTS_PASSED=0
TESTS_FAILED=0

assert() { # assert <description> <command...>
  local description="$1"
  shift
  if "$@" > /dev/null 2>&1; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    echo "        $*"
    [[ -z "${OUT:-}" ]] || sed 's/^/        | /' <<< "$OUT" | tail -15
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}
not() { ! "$@"; }

WORK_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK_DIR"' EXIT
SENTINEL='s3nt1nel-must-never-be-shown'
IMAGE="ghcr.io/fixture/shop@sha256:$(printf 'a%.0s' {1..64})"
STORE='111122223333.dkr.ecr.eu-west-1.amazonaws.com/shop'

# definition <name> [jq filter]: a good definition of one container, changed by the filter.
definition() {
  mkdir -p "$PROJECT/ecs/$1"
  jq -n --arg family "shop-$1" '{
    family: $family, networkMode: "awsvpc", requiresCompatibilities: ["FARGATE"], cpu: "256", memory: "512",
    containerDefinitions: [{
      name: "app", image: "<IMAGE>", stopTimeout: 90,
      environment: [{name: "LOG_LEVEL", value: "info"}],
      secrets: [{name: "DATABASE_URL", valueFrom: "/shop/DATABASE_URL"}],
      logConfiguration: {logDriver: "awslogs", options: {"awslogs-group": "/shop", "awslogs-stream-prefix": "once"}}
    }]}' | jq "${2:-.}" > "$PROJECT/ecs/$1/task-definition.json"
}

# fresh: a project with the services web and worker, two and one copies, and a one-time task.
fresh() {
  PROJECT="$WORK_DIR/project"
  FAKE="$WORK_DIR/fake"
  rm -rf "$PROJECT" "$FAKE"
  mkdir -p "$PROJECT" "$FAKE" "$WORK_DIR/home"
  export FAKE
  definition web
  definition worker
  definition migrate
  echo 2 > "$FAKE/web.desired"
  echo 1 > "$FAKE/worker.desired"
}

# run <mode> [VARIABLE=value...]: leaves OUT, STATUS and ARGV (what was asked, one call a line).
run() {
  local mode="$1"
  shift
  STATUS=0
  OUT="$(
    cd "$PROJECT" || exit 1
    env -i PATH="$SCRIPTS_DIR/.github/tests/fixtures/ecs:$PATH" HOME="$WORK_DIR/home" \
      FAKE="$FAKE" GITHUB_OUTPUT="$FAKE/output" GITHUB_STEP_SUMMARY="$FAKE/summary" \
      AWS_REGION=eu-west-1 ECS_CLUSTER=shop ECR_REPOSITORY=shop ECS_IMAGE="$IMAGE" ECS_DIRECTORY=ecs \
      ECS_SERVICES=$'web\nworker' ECS_POLL_SECONDS=0 \
      ECS_IMAGE_REGISTRY_USERNAME=fixture ECS_IMAGE_REGISTRY_PASSWORD="$SENTINEL" \
      "$@" timeout 60 "$RUN_SH" "$mode" 2>&1
  )" || STATUS=$?
  ARGV="$(cat "$FAKE/argv" 2> /dev/null || true)"
}
failed() { [[ "$STATUS" -ne 0 && "$STATUS" -ne 124 ]]; }
passed() { [[ "$STATUS" -eq 0 ]]; }
says() { grep -qF -- "$1" <<< "$OUT"; }
asked() { grep -qE -- "$1" <<< "$ARGV"; }
output() { sed -n "s/^$1=//p" "$FAKE/output"; }
changed_nothing() { [[ -z "$(grep 'ecs update-service' <<< "$ARGV" | grep -v -- '--generate-cli-skeleton')" ]]; }

echo 'Test 1: "stable" is not "released"'
fresh; echo rolled-back > "$FAKE/web.plan"; run deploy
assert 'a change that Amazon took back ends red' failed
assert 'and gives the reason' says 'the circuit breaker was triggered'
fresh; echo stable-but-old > "$FAKE/web.plan"; run deploy
assert 'a change called successful, with the old version running, ends red' failed
assert 'and says so' says 'what runs is not what this release registered'
assert 'the output says what really runs' test "$(output after | jq -r '.web[0].definition')" = 'shop-web:1'
fresh; echo partly > "$FAKE/web.plan"; run deploy
assert 'a copy of the old version beside the new one ends red' failed
fresh; run deploy
assert 'a good release ends green' passed
assert 'nobody asks Amazon to wait for "stable"' not grep -vE '^[[:space:]]*#' <(grep -E 'services-stable' "$RUN_SH")
assert 'nothing is forced' not asked 'force-new-deployment'
assert 'no number of copies is changed' not asked 'desired-count'

echo 'Test 2: several services'
assert 'each service gets its own definition' asked 'update-service .*--service web --task-definition [^ ]*/shop-web:7'
assert 'the second one too' asked 'update-service .*--service worker --task-definition [^ ]*/shop-worker:7'
assert 'the outputs say what ran before' test "$(output before)" = '{"web":[{"definition":"shop-web:1","image":"sha256:1"}],"worker":[{"definition":"shop-worker:1","image":"sha256:1"}]}'
assert 'and what runs now' test "$(output after | jq -r '.worker[0].definition')" = 'shop-worker:7'
assert 'no output has an account number: GitHub would drop it' not grep -q 111122223333 "$FAKE/output"
fresh; echo refused > "$FAKE/web.plan"; run deploy
assert 'one service that fails ends the release red' failed
assert 'the other one is still followed to its end' says '| worker | shop-worker:1 | shop-worker:7 | released |'
assert 'and the table says what the failed one runs' says '| web | shop-web:1 | shop-web:1 | failed'
fresh; echo endless > "$FAKE/web.plan"; echo at-once > "$FAKE/worker.plan"; run deploy ECS_SERVICE_TIMEOUT=1
assert 'a change without an end ends red' failed
assert 'and Amazon is asked to go back' asked 'stop-service-deployment --stop-type ROLLBACK --service-deployment-arn [^ ]*/web/new'
assert 'the service that was ready is left alone' not asked 'stop-service-deployment .*/worker/'

echo 'Test 3: the way a service changes'
fresh
echo '{"deploymentConfiguration": {"strategy": "BLUE_GREEN", "bakeTimeInMinutes": 5}}' > "$PROJECT/ecs/web/service.json"
echo '{"deploymentConfiguration": {"strategy": "ROLLING", "minimumHealthyPercent": 0, "maximumPercent": 100}}' > "$PROJECT/ecs/worker/service.json"
run deploy
assert 'blue/green reaches Amazon as it is written' grep -qx '{"strategy":"BLUE_GREEN","bakeTimeInMinutes":5}' "$FAKE/web.way"
assert 'each service has its own way' grep -q '"maximumPercent":100' "$FAKE/worker.way"
refused_way() { # refused_way <description> <JSON> <sentence>
  fresh
  echo "$2" > "$PROJECT/ecs/web/service.json"
  run check
  assert "refused: $1" failed
  assert "  and it says why" says "$3"
}
refused_way 'blue/green without a bake time' '{"deploymentConfiguration": {"strategy": "BLUE_GREEN"}}' 'bakeTimeInMinutes'
refused_way 'rolling without its percentages' '{"deploymentConfiguration": {"strategy": "ROLLING"}}' 'minimumHealthyPercent'
refused_way 'a number of copies in the file' '{"deploymentConfiguration": {"strategy": "BLUE_GREEN", "bakeTimeInMinutes": 1}, "desiredCount": 3}' 'nothing else'
refused_way 'a bake time longer than the limit' '{"deploymentConfiguration": {"strategy": "BLUE_GREEN", "bakeTimeInMinutes": 60}}' 'bake time is not shorter'

echo 'Test 4: the task that runs once'
fresh; run deploy ECS_RUN_ONCE=migrate
assert 'exit code 0 lets the release go on' passed
assert 'the task runs its exact new revision' asked 'run-task .*--task-definition [^ ]*/shop-migrate:7'
assert 'it runs before the first change' test "$(grep -nE 'run-task' <<< "$ARGV" | cut -d: -f1)" -lt "$(grep -nE 'update-service .*--service web' <<< "$ARGV" | cut -d: -f1)"
assert 'it takes the network of the first service' grep -q subnet-fixture "$FAKE/network"
assert 'its log is in the run' says 'schema is at version 12'
guarded() { [[ "$OUT" == *"::stop-commands::log-0123abc"$'\n'*'::set-output'*$'\n'"::log-0123abc::"* ]]; }
assert 'a line of the log is no command for GitHub' guarded
for plan in 1 never-started no-start endless; do
  fresh; echo "$plan" > "$FAKE/once.plan"; run deploy ECS_RUN_ONCE=migrate ECS_RUN_ONCE_TIMEOUT=1
  assert "a one-time task that ends with '$plan' ends the release red" failed
  assert '  and replaces nothing' changed_nothing
done
fresh; echo never-started > "$FAKE/once.plan"; run deploy ECS_RUN_ONCE=migrate
assert 'a task that never started is named as that, with the reason' says 'never ran: it has no exit code (CannotPullContainerError; TaskFailedToStart)'
fresh; echo endless > "$FAKE/once.plan"; run deploy ECS_RUN_ONCE=migrate ECS_RUN_ONCE_TIMEOUT=1
assert 'a task past its limit is not stopped in the middle of its work' not asked 'stop-task'
fresh; echo 2 > "$FAKE/others"; run deploy ECS_RUN_ONCE=migrate
assert 'a task of an earlier, cancelled run is waited for' test "$(grep -c 'list-tasks' <<< "$ARGV")" -eq 3
assert '  and two never run at once' passed
fresh; echo 9999999 > "$FAKE/others"; run deploy ECS_RUN_ONCE=migrate ECS_RUN_ONCE_TIMEOUT=1
assert 'an earlier task without an end ends the release red' failed
assert '  and starts no second one' not asked 'run-task'
fresh; echo '{"networkConfiguration": {"awsvpcConfiguration": {"subnets": ["subnet-own"]}}}' > "$PROJECT/ecs/migrate/run-task.json"
run deploy ECS_RUN_ONCE=migrate
assert 'a network of its own wins' grep -q subnet-own "$FAKE/network"

echo 'Test 5: a definition without a service'
fresh; definition report; run deploy ECS_DEFINITIONS=report
assert 'it is registered' test -f "$FAKE/registered-shop-report.json"
assert 'the output gives its exact revision' test "$(output definitions | jq -r .report)" = 'shop-report:7'
assert 'nothing is started for it' not asked '(run-task|update-service).*shop-report'

echo 'Test 6: a service with zero copies'
fresh; echo 0 > "$FAKE/worker.desired"; run deploy
assert 'it is refused, since it would prove nothing' failed
assert '  before anything is changed' changed_nothing
assert '  with the way out' says 'Give the number of copies'
fresh; echo 0 > "$FAKE/web.desired"; run deploy ECS_SERVICES=web ECS_DESIRED_COUNT=1
assert 'the number that the caller gives is set' asked 'update-service .*--service web .*--desired-count 1'
assert '  and stays' test "$(cat "$FAKE/web.desired")" = 1
fresh; run deploy ECS_DESIRED_COUNT='worker=3'
assert 'a number for one service changes that one' test "$(cat "$FAKE/worker.desired")" = 3
assert '  and no other' test "$(cat "$FAKE/web.desired")" = 2
fresh; echo 0 > "$FAKE/worker.desired"; run deploy ECS_CHECK_STOPPED=true
assert 'started for the check only, the release is green' passed
assert '  and the service has zero copies again' test "$(cat "$FAKE/worker.desired")" = 0
fresh; echo 0 > "$FAKE/worker.desired"; echo rolled-back > "$FAKE/worker.plan"; run deploy ECS_CHECK_STOPPED=true
assert 'after a failure it has zero copies again too' test "$(cat "$FAKE/worker.desired")" = 0
for count in 0 two -1 other=1; do
  fresh; run check ECS_DESIRED_COUNT="$count"
  assert "the number of copies '$count' is refused" failed
done

echo 'Test 7: the public address'
ADDRESS=(ECS_ADDRESS_FUNCTION=move ECS_CHECK_URL=https://api.example.com/health/ready)
fresh; run deploy "${ADDRESS[@]}"
assert 'the address leads to the new copy and answers: green' passed
assert 'the function is told which definition is new' test "$(jq -r .taskDefinition "$FAKE/event")" = 'arn:aws:ecs:eu-west-1:111122223333:task-definition/shop-web:7'
assert 'the answer is asked for at the address itself' asked 'curl .*--resolve api.example.com:443:192.0.2.10 https'
assert 'and by the name alone' asked 'curl .*%\{http_code\} https://api.example.com/health/ready'
assert 'the certificate is always checked' not grep -qE 'curl .*(--insecure| -k)' "$RUN_SH"
fresh; echo without-addresses > "$FAKE/function.plan"; run deploy "${ADDRESS[@]}"
assert 'a function that names no address: asked by the name' passed
for plan in bad name-only; do
  fresh; echo "$plan" > "$FAKE/public.plan"; echo endless > "$FAKE/web.plan"; run deploy "${ADDRESS[@]}" ECS_ADDRESS_TIMEOUT=1
  assert "the public answer is '$plan': red" failed
  assert '  and Amazon goes back while the old copy still runs' asked 'stop-service-deployment .*/web/new'
done
for plan in old error; do
  fresh; echo "$plan" > "$FAKE/function.plan"; run deploy "${ADDRESS[@]}" ECS_ADDRESS_TIMEOUT=1
  assert "the function answers '$plan': red" failed
done
fresh; run deploy "${ADDRESS[@]}" ECS_CHECK_VERSION=1.2.3
assert 'the right version: green' passed
fresh; run deploy "${ADDRESS[@]}" ECS_CHECK_VERSION=1.2.2 ECS_ADDRESS_TIMEOUT=1
assert 'another version: red' failed
fresh; run check ECS_CHECK_URL=http://api.example.com
assert 'an address without TLS is refused' failed

echo 'Test 8: the image'
fresh; run deploy
assert 'it is copied by digest, to a tag named after the digest' asked "crane copy ${IMAGE} $STORE:sha256-a{64}\$"
assert 'the definition names it by digest' test "$(jq -r '.containerDefinitions[0].image' "$FAKE/registered-shop-web.json")" = "$STORE@${IMAGE##*@}"
fresh; echo "${IMAGE##*@}" > "$FAKE/store"; touch "$FAKE/source.gone"; run deploy
assert 'going back works when the image is only in the store' passed
assert '  and copies nothing' not asked 'crane copy'
fresh; run deploy ECS_IMAGE=ghcr.io/fixture/shop:1.0.0
assert 'a tag is resolved first, and copied by digest' asked "crane copy ${IMAGE} "
fresh; run deploy ECS_PLATFORM=linux/arm64
assert 'one platform is copied when asked' asked 'crane copy ghcr.io/fixture/shop@sha256:b{64} '
for broken in source.gone copy.fails; do
  fresh; touch "$FAKE/$broken"; run deploy
  assert "an image that cannot be taken over ($broken) ends red" failed
  assert '  and changes nothing' changed_nothing
done

echo 'Test 9: secrets'
refused() { # refused <description> <jq filter> <sentence>
  fresh
  definition web "$2"
  run check
  assert "refused: $1" failed
  assert '  and it says why' says "$3"
  assert '  without the value' not says "$SENTINEL"
}
for name in JWT_SECRET DB_PASSWORD GITHUB_TOKEN STRIPE_API_KEY SIGNING_KEY SENTRY_DSN DATABASE_URL; do
  refused "a plain value under $name" ".containerDefinitions[0].environment += [{name: \"$name\", value: \"$SENTINEL\"}]" "$name looks like a secret"
done
refused 'a password in an address' ".containerDefinitions[0].environment += [{name: \"CACHE\", value: \"redis://user:$SENTINEL@cache\"}]" 'the value of CACHE has a password'
refused 'a password in the command' ".containerDefinitions[0].command = [\"serve\", \"postgres://user:$SENTINEL@db\"]" 'command has a password'
refused 'a secret without a reference' ".containerDefinitions[0].secrets += [{name: \"X\", valueFrom: \"$SENTINEL is the value\"}]" 'the secret X has no reference'
fresh; definition web '.containerDefinitions[0].environment += [{name: "TOKEN_TTL", value: "60"}]'; run check ECS_PLAIN_NAMES=TOKEN_TTL
assert 'a harmless name on the list passes' passed
fresh; run deploy ECS_RUN_ONCE=migrate
assert 'no credential is an argument' not asked "$SENTINEL|fixture-store-login"
assert 'the credentials reach crane on stdin' grep -q "$SENTINEL" "$FAKE/stdin"
assert 'no credential is in the log or the report' not grep -rq "$SENTINEL" "$PROJECT/build" <(echo "$OUT")
assert 'no setting of a definition is in the log' not says 'LOG_LEVEL'

echo 'Test 10: files that may not be released'
refused 'more than 120 seconds to stop' '.containerDefinitions[0].stopTimeout = 121' '120 seconds'
refused 'no container with the new image' ".containerDefinitions[0].image = \"$IMAGE\"" 'no container has the image'
refused 'the place-holder inside a longer text' '.containerDefinitions[0].command = ["<IMAGE>"]' 'whole `image`'
refused 'a helper image by tag' '.containerDefinitions += [{name: "helper", image: "helper:latest"}]' 'by its digest'
refused 'a setting nobody filled in' '.containerDefinitions[0].environment += [{name: "PUBLIC_URL", value: "<OPEN>"}]' 'PUBLIC_URL still has the mark <OPEN>'
refused 'a mark left in another place' '.taskRoleArn = "<OPEN>"' 'taskRoleArn still has the mark <OPEN>'
refused 'a definition without a family' 'del(.family)' 'no `family`'
fresh; definition web '.containerDefinitions[0].stopTimeout = 120'; run check
assert '120 seconds to stop pass' passed
fresh; echo "{\"broken\": \"$SENTINEL" > "$PROJECT/ecs/web/task-definition.json"; run check
assert 'a file that is no JSON is refused' failed
assert '  without showing it' not says "$SENTINEL"
fresh; run check ECS_SERVICES=missing
assert 'a service without files is refused' failed

echo 'Test 11: an empty setting has a clear sentence, and nothing is asked'
for name in AWS_REGION ECS_CLUSTER ECR_REPOSITORY ECS_IMAGE ECS_DIRECTORY ECS_SERVICES; do
  fresh; run deploy "$name="
  assert "$name" failed
  assert '  is named' says "($name)"
  assert '  and nobody was asked' test -z "$ARGV"
done
fresh; rm "$FAKE/web.desired"; run deploy
assert 'a service that does not exist is refused by name' says "no active service 'web'"
fresh; echo old > "$FAKE/cli.plan"; run deploy
assert 'a command line that knows no blue/green is refused' says 'too old'
fresh; run deploy DEPLOY_DRY_RUN=true
assert 'a dry run asks nobody' test -z "$ARGV"
fresh; echo refused > "$FAKE/register.plan"; run deploy
assert 'a definition that Amazon refuses changes nothing' changed_nothing
assert '  and ends red' failed

echo 'Test 12: every order has a limit in time and its target as an argument'
assert 'aws is called with a limit, always' test -z "$(grep -vE '^[[:space:]]*#' "$RUN_SH" | grep -E '(^|[ (|])aws (--region|ecr|logs|lambda)' | grep -v timeout)"
fresh; run deploy ECS_RUN_ONCE=migrate "${ADDRESS[@]}"
assert 'every order about a service or a task names the cluster' test -z "$(grep -E 'aws .* ecs (describe-services|update-service|list-|run-task|describe-tasks)' <<< "$ARGV" | grep -v -- '--cluster shop')"
assert 'every call names the region' test -z "$(grep '^aws ' <<< "$ARGV" | grep -v -- '--generate-cli-skeleton' | grep -v -- '--region eu-west-1')"
fresh; echo endless > "$FAKE/web.plan"; echo endless > "$FAKE/worker.plan"; run deploy ECS_SERVICE_TIMEOUT=1
assert 'several services are all told to go back before one is waited for' \
  test "$(grep -n 'stop-service-deployment' <<< "$ARGV" | cut -d: -f1 | paste -sd- | bc)" = -1

echo '  The sign-in to Amazon outlives the longest release'
fresh; run check ECS_RUN_ONCE=migrate
assert 'the limits as they come fit in one hour, one-time task included' passed
fresh; run check ECS_RUN_ONCE=migrate ECS_SERVICE_TIMEOUT=1800
assert 'limits that together outlive the sign-in are refused' says 'its sign-in ends after 3600'
fresh; run check ECS_RUN_ONCE=migrate ECS_SERVICE_TIMEOUT=1800 ECS_SESSION_SECONDS=7200
assert '  and pass with a longer one' passed
for limit in ECS_RUN_ONCE_TIMEOUT:900 ECS_SERVICE_TIMEOUT:1200 ECS_ADDRESS_TIMEOUT:240 ECS_ROLLBACK_TIMEOUT:600; do
  fresh; run check ECS_RUN_ONCE=migrate "${limit%%:*}=$((${limit#*:} + 1))"
  assert "  ${limit%%:*} counts in the sum" failed
done
sum="$(sed -nE 's/^(COPY_TIMEOUT|SHORT_WORK)=([0-9]+)$/\2/p' "$RUN_SH" | paste -sd+ | bc)"
assert '  and the defaults use the hour to the second, so a longer one cannot slip in' test "$((sum + 900 + 1200 + 240 + 600))" -eq 3600
for file in "$ACTION" "$WORKFLOW"; do
  for default in aws_role_duration:3600 run_once_timeout:900 service_timeout:1200 address_timeout:240; do
    assert "  ${default%%:*} has the same default in ${file##*/}" grep -qE "^ +default: '?${default#*:}'?\$" <(grep -A6 "^ *${default%%:*}:\$" "$file")
  done
done

echo 'Test 13: the action and the workflow'
inputs_of() { awk '/^(  workflow_call:|inputs:)/{on=1} /^(    outputs:|outputs:|jobs:)/{on=0} on' "$1" | sed -nE "s/^ {$2}([a-z_]+):\$/\1/p" | sort; }
handed="$(sed -n "/50-deployment\/ecs@/,/^    needs:/s/^          \([a-z_]*\): .*/\1/p" "$WORKFLOW" | sort)"
assert 'the workflow hands over only inputs that the action has' test -z "$(comm -23 <(echo "$handed") <(inputs_of "$ACTION" 2))"
read_by_script="$(sed -nE 's/^#   (ECS_[A-Z_]+|ECR_REPOSITORY).*/\1/p' "$RUN_SH" | sort -u)"
assert 'the settings of the script are found' test "$(wc -l <<< "$read_by_script")" -gt 15
for step in 'check$' 'deploy/ecs/run.sh deploy'; do
  given="$(awk -v step="$step" '/^    - name:/{on=0} $0 ~ step {on=1} on' "$ACTION" | sed -nE 's/^        ([A-Z_]+): .*/\1/p')"
  missing="$(comm -23 <(grep -vE 'POLL|ROLLBACK|REGISTRY_' <<< "$read_by_script") <(sort <<< "$given"))"
  assert "the step '$step' hands over every setting of the script" test -z "$missing"
done
line_of() { grep -nE "$1" "$ACTION" | head -1 | cut -d: -f1; }
assert 'the files are checked before the sign-in' test "$(line_of "name: 'Check'")" -lt "$(line_of 'configure-aws-credentials')"
assert 'there is no input for a key of Amazon' not grep -qiE '^ +(aws_)?(access|secret).*key' "$ACTION" "$WORKFLOW"
assert 'the job asks for the short-lived identity' grep -q "id-token: 'write'" "$WORKFLOW"
assert 'a release is never cancelled by the next one' grep -q 'cancel-in-progress: false' "$WORKFLOW"
assert 'an older tag that waited for its turn is refused' test "$(grep -n "still-newest.outputs.deploy != 'true'" "$WORKFLOW" | cut -d: -f1)" -lt "$(grep -n '50-deployment/ecs@' "$WORKFLOW" | cut -d: -f1)"
assert 'no other reusable workflow asks for the identity: it would stop its callers' test "$(grep -lE "^ +id-token: 'write'" "$SCRIPTS_DIR"/.github/workflows/{go,yarn,npm,dart,static}*.yaml | wc -l)" -eq 0
assert 'the Fly.io workflow hands the image to a second host' grep -q 'jobs.go-docker.outputs.image' "$SCRIPTS_DIR/.github/workflows/go-flyio.yaml"

echo '  The files alone, in a pull request'
files() { # files [VARIABLE=value...]: only the folder is given, as the action does
  STATUS=0
  OUT="$(cd "$PROJECT" || exit 1
    env -i PATH="$SCRIPTS_DIR/.github/tests/fixtures/ecs:$PATH" HOME="$WORK_DIR/home" FAKE="$FAKE" ECS_DIRECTORY=ecs "$@" "$RUN_SH" files 2>&1)" || STATUS=$?
  ARGV="$(cat "$FAKE/argv" 2> /dev/null || true)"
}
fresh; files
assert 'good files pass without any other setting' passed
assert '  and nobody is asked' test -z "$ARGV"
fresh; definition worker '.containerDefinitions[0].environment += [{name: "CREDENTIAL_MODE", value: "strict"}, {name: "TOKEN_TTL", value: "60"}]'; files
assert 'every name that looks like a secret is named at once' test "$(grep -cE 'CREDENTIAL_MODE looks|TOKEN_TTL looks' <<< "$OUT")" -eq 2
assert '  and the check is red' failed
files ECS_PLAIN_NAMES=$'CREDENTIAL_MODE\nTOKEN_TTL'
assert '  until they are on the list' passed
fresh; echo '{"deploymentConfiguration": {"strategy": "BLUE_GREEN"}}' > "$PROJECT/ecs/web/service.json"; files
assert 'the way of changing is checked too' failed
fresh; echo '{"cluster": "x"}' > "$PROJECT/ecs/migrate/run-task.json"; files
assert 'and the network of the one-time task' failed
fresh; rm "$PROJECT/ecs/web/task-definition.json"; files
assert 'a folder without a definition is red' failed
fresh; files ECS_DIRECTORY=$'ecs\nmissing'
assert 'a folder of an environment that is missing is red' failed
FILES_ACTION="$SCRIPTS_DIR/github/global/stages/10-code-check/ecs-files/action.yaml"
assert 'the action for pull requests runs this, and signs in nowhere' test "$(grep -c 'deploy/ecs/run.sh files' "$FILES_ACTION")$(grep -ciE 'uses:.*aws|role|secrets\.' "$FILES_ACTION")" = 10

echo 'Test 14: only merged code or a release tag is ever checked out'
REFUSE="$SCRIPTS_DIR/github/global/stages/50-deployment/ecs/refuse-ref.sh"
OUT=''
may_release() { # may_release <event> <ref> [default branch]
  env -i PATH="$PATH" GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" DEFAULT_BRANCH="${3-main}" "$REFUSE"
}
for event in push workflow_dispatch; do
  assert "$event on the default branch is released" may_release "$event" refs/heads/main
  assert "$event on a release tag is released" may_release "$event" refs/tags/v1.4.2-rc.1
  for ref in refs/heads/feat/x refs/heads/main2 refs/pull/7/merge refs/pull/7/head refs/tags/main refs/tags/v1 refs/heads/1.2.3 $'refs/heads/x\nrefs/tags/1.2.3' ''; do
    assert "$event on '${ref//$'\n'/ }' is refused" not may_release "$event" "$ref"
  done
done
for event in pull_request pull_request_target workflow_run issue_comment pull_request_review repository_dispatch ''; do
  for ref in refs/heads/main refs/tags/1.4.2 refs/pull/7/merge; do
    assert "'$event' on $ref is refused" not may_release "$event" "$ref"
  done
done
assert 'an unknown default branch lets no branch through' not may_release push refs/heads/ ''
steps="$(sed -n '/^runs:/,$p' "$ACTION" | sed -n "s/^    - name: '\(.*\)'.*/\1/p")"
assert 'the refusal is the first step of the action, before the checkout' test "$(head -2 <<< "$steps")" = $'Refuse another ref\nCheckout code'
assert '  and it runs on every condition' not grep -qE '^      (if|continue-on-error):' <(sed -n "/name: 'Refuse another ref'/,/name: 'Checkout code'/p" "$ACTION")
assert 'no input chooses another ref' not grep -qE "inputs\.ref|^  ref:|^ +(ref|repository): " "$ACTION"

echo ''
echo "Tests passed: $TESTS_PASSED"
if [[ "$TESTS_FAILED" -gt 0 ]]; then
  echo -e "${RED}Tests failed: $TESTS_FAILED${NC}"
  exit 1
fi
echo 'All release-to-ECS tests passed!'
