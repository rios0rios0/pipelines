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

# crane arrives in a release archive, as the real one. Another one waits on the runner and must never be called.
CRANE_ARCHIVE="$WORK_DIR/crane.tar.gz"
tar -czf "$CRANE_ARCHIVE" -C "$SCRIPTS_DIR/.github/tests/fixtures/ecs/release" crane || exit 1
mkdir -p "$WORK_DIR/runner"
printf '#!/bin/sh\necho "of the runner: crane $*" >> "$FAKE/argv"\n' > "$WORK_DIR/runner/crane"
chmod +x "$WORK_DIR/runner/crane"
SETTINGS=(HOME="$WORK_DIR/home" CRANE_ARCHIVE="$CRANE_ARCHIVE"
  CRANE_SHA256_OVERRIDE="$(sha256sum "$CRANE_ARCHIVE" | cut -d ' ' -f 1)" RUNNER_TEMP="$WORK_DIR/temp"
  AWS_REGION=eu-west-1 ECS_CLUSTER=shop ECR_REPOSITORY=shop ECS_IMAGE="$IMAGE" ECS_DIRECTORY=ecs
  ECS_SERVICES=$'web\nworker' ECS_POLL_SECONDS=0
  ECS_IMAGE_REGISTRY_USERNAME=fixture ECS_IMAGE_REGISTRY_PASSWORD="$SENTINEL")
STAND_INS="$SCRIPTS_DIR/.github/tests/fixtures/ecs:$WORK_DIR/runner:$PATH"

# definition <name> [jq filter]: a good definition of one container, changed by the filter.
definition() {
  local definition_name="$1" filter="${2:-}"
  mkdir -p "$PROJECT/ecs/$definition_name"
  jq -n --arg family "shop-$definition_name" '{
    family: $family, networkMode: "awsvpc", requiresCompatibilities: ["FARGATE"], cpu: "256", memory: "512",
    containerDefinitions: [{
      name: "app", image: "<IMAGE>", stopTimeout: 90,
      environment: [{name: "LOG_LEVEL", value: "info"}],
      secrets: [{name: "DATABASE_URL", valueFrom: "/shop/DATABASE_URL"}],
      logConfiguration: {logDriver: "awslogs", options: {"awslogs-group": "/shop", "awslogs-stream-prefix": "once"}}
    }]}' | jq "${filter:-.}" > "$PROJECT/ecs/$definition_name/task-definition.json"
}

# fresh: a project with the services web and worker, two and one copies, and a one-time task.
fresh() {
  PROJECT="$WORK_DIR/project"
  FAKE="$WORK_DIR/fake"
  rm -rf "$PROJECT" "$FAKE" "$WORK_DIR/temp"
  mkdir -p "$PROJECT" "$FAKE" "$WORK_DIR/home" "$WORK_DIR/temp"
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
    env -i PATH="$STAND_INS" FAKE="$FAKE" GITHUB_OUTPUT="$FAKE/output" GITHUB_STEP_SUMMARY="$FAKE/summary" \
      "${SETTINGS[@]}" "$@" timeout 60 "$RUN_SH" "$mode" 2>&1
  )" || STATUS=$?
  ARGV="$(cat "$FAKE/argv" 2> /dev/null || true)"
}
failed() { [[ "$STATUS" -ne 0 && "$STATUS" -ne 124 ]]; }
passed() { [[ "$STATUS" -eq 0 ]]; }
says() { local sentence="$1"; grep -qF -- "$sentence" <<< "$OUT"; }
asked() { local pattern="$1"; grep -qE -- "$pattern" <<< "$ARGV"; }
output() { local key="$1"; sed -n "s/^$key=//p" "$FAKE/output"; }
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
  local description="$1" settings="$2" sentence="$3"
  fresh
  echo "$settings" > "$PROJECT/ecs/web/service.json"
  run check
  assert "refused: $description" failed
  assert "  and it says why" says "$sentence"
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
assert 'nothing of its log is in the run' not says 'schema is at version 12'
assert '  nor asked for' not asked 'logs '
assert '  but the exact command that reads it' says "aws logs tail '/shop' --region eu-west-1 --since 1d --log-stream-names 'once/app/0123abc'"
assert 'its definition is registered first, and nothing else before it ends' \
  test "$(grep -oE 'register-task-definition|run-task|update-service .*--service web' <<< "$ARGV" | cut -d' ' -f1 | head -3 | paste -sd ' ')" = 'register-task-definition run-task register-task-definition'
fresh; run deploy ECS_RUN_ONCE=migrate ECS_SHOW_LOG=true
assert 'asked for, its log is in the run' says 'schema is at version 12'
guarded() { [[ "$OUT" == *"::stop-commands::log-0123abc"$'\n'*'::set-output'*$'\n'"::log-0123abc::"* ]]; }
assert 'a line of the log is no command for GitHub' guarded
for plan in 1 never-started no-start endless; do
  fresh; echo "$plan" > "$FAKE/once.plan"; run deploy ECS_RUN_ONCE=migrate ECS_RUN_ONCE_TIMEOUT=1
  assert "a one-time task that ends with '$plan' ends the release red" failed
  assert '  and replaces nothing' changed_nothing
  assert '  and nothing of its log is shown' not says 'Maria'
  assert '  and no other definition has a new revision' test "$(find "$FAKE" -name 'registered-*' ! -name 'registered-shop-migrate.json' | wc -l)" -eq 0
done
fresh; echo 3 > "$FAKE/once.plan"; run deploy ECS_RUN_ONCE=migrate
assert 'a failure gives the exit code and the reason of Amazon' says 'failed with exit code 3 (Essential container in task exited; EssentialContainerExited)'
assert '  and where its log is' says 'aws logs tail'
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
assert 'it is registered after the services were followed to their end' \
  test "$(grep -n 'register-task-definition' <<< "$ARGV" | tail -1 | cut -d: -f1)" -gt "$(grep -n 'describe-service-deployments' <<< "$ARGV" | tail -1 | cut -d: -f1)"
fresh; definition report; echo rolled-back > "$FAKE/web.plan"; run deploy ECS_DEFINITIONS=report
assert 'after a release that failed it gets no new revision' not test -f "$FAKE/registered-shop-report.json"
assert '  and the run says so' says 'Not registered, because a service was not released: report'
assert '  and so does the output' test "$(output definitions | jq -r 'has("report")')" = false
fresh; definition report; echo shop-report > "$FAKE/register.plan"; run deploy ECS_DEFINITIONS=report
assert 'one that Amazon refuses ends the release red' failed
assert '  and says that the services run the new version' says 'the services run the new version, but Amazon did not take the definition of: report'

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

fresh; run deploy
assert 'crane is always the checked download, never the one of the runner' not asked 'of the runner'
for broken in crane.refused crane.replaced; do
  fresh; touch "$FAKE/$broken"; run deploy
  assert "a crane that is not the expected one ($broken) ends red" failed
  assert '  and changes nothing' changed_nothing
  assert '  and no crane runs' not asked '(^|: )crane '
done

echo '  On a release tag the image is the one of that version'
TAG=(GITHUB_REF_TYPE=tag GITHUB_REF_NAME=1.0.0 GITHUB_EVENT_NAME=push)
for image in "$IMAGE" ghcr.io/fixture/shop:1.0.0; do
  for tag in 1.0.0 v1.0.0; do
    fresh; run deploy "${TAG[@]}" GITHUB_REF_NAME="$tag" ECS_IMAGE="$image"
    assert "$tag with its own image ${image:0:30} is released" passed
  done
done
for image in "$IMAGE" ghcr.io/fixture/shop:1.0.0 "ghcr.io/fixture/shop:1.1.0@${IMAGE##*@}"; do
  fresh; run deploy "${TAG[@]}" GITHUB_REF_NAME=1.1.0 ECS_IMAGE="$image"
  assert "1.1.0 with the image of 1.0.0 is refused (${image:0:30})" failed
  assert '  and changes nothing' changed_nothing
  assert '  and nothing is registered' not asked 'register-task-definition'
  assert '  with the version in the sentence' says 'not the one published as version 1.1.0'
done
fresh; run deploy "${TAG[@]}" GITHUB_REF_NAME=1.1.0 ECS_ALLOW_OTHER_VERSION=true
assert 'allowed on purpose, it is released' passed
fresh; run deploy GITHUB_REF_TYPE=branch GITHUB_REF_NAME=main
assert 'a branch has no version to compare' passed
fresh; echo "${IMAGE##*@}" > "$FAKE/store"; touch "$FAKE/source.gone"; run deploy "${TAG[@]}" GITHUB_EVENT_NAME=workflow_dispatch
assert 'by hand, with the registry gone and the image in the store: going back works' passed
assert '  with a warning' says 'nobody could confirm that it is version 1.0.0'
fresh; echo "${IMAGE##*@}" > "$FAKE/store"; touch "$FAKE/source.gone"; run deploy "${TAG[@]}"
assert '  but not for a push' failed
fresh; echo "${IMAGE##*@}" > "$FAKE/store"; run deploy "${TAG[@]}" GITHUB_REF_NAME=1.1.0 GITHUB_EVENT_NAME=workflow_dispatch
assert '  nor when the registry answers that it is another version' failed

echo 'Test 9: secrets'
refused() { # refused <description> <jq filter> <sentence>
  local description="$1" filter="$2" sentence="$3"
  fresh
  definition web "$filter"
  run check
  assert "refused: $description" failed
  assert '  and it says why' says "$sentence"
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

echo '  Nothing that a program said is in the run'
for plan in good error; do
  fresh; echo "$plan" > "$FAKE/function.plan"; echo 1 > "$FAKE/once.plan"
  [[ "$plan" == 'error' ]] || echo 0 > "$FAKE/once.plan"
  run deploy ECS_RUN_ONCE=migrate "${ADDRESS[@]}" ECS_CHECK_VERSION=9 ECS_ADDRESS_TIMEOUT=1
  assert "the answers of the address and the function, and the log ($plan): not in the log, the outputs or the report" \
    not grep -rq 'Maria' "$PROJECT/build" "$FAKE/output" "$FAKE/summary" <(echo "$OUT")
done
fresh; echo error > "$FAKE/function.plan"; run deploy "${ADDRESS[@]}" ECS_ADDRESS_TIMEOUT=1
assert 'nor what the function says when it fails' not grep -rq 'Maria' "$PROJECT/build" "$FAKE/output" "$FAKE/summary" <(echo "$OUT")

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
fresh; echo old > "$FAKE/cli.plan"; run check
assert '  already by the check, before the sign-in' says 'too old'
mkdir -p "$WORK_DIR/without-aws"
for tool in sh env sed dirname realpath rm mkdir cat tr jq grep timeout date cp mktemp; do
  ln -sf "$(command -v "$tool")" "$WORK_DIR/without-aws/$tool"
done
fresh; run check PATH="$WORK_DIR/without-aws"
assert 'a runner without the command line is refused by the check, before the sign-in' says "('aws', version 2) is not installed on this runner. No service was changed."
fresh; run check PATH="$WORK_DIR/without-aws" DEPLOY_DRY_RUN=true
assert '  but not a dry run, which needs none' passed
fresh; run deploy DEPLOY_DRY_RUN=true
assert 'a dry run asks nobody' test -z "$ARGV"
fresh; echo refused > "$FAKE/register.plan"; run deploy
assert 'a definition that Amazon refuses changes nothing' changed_nothing
assert '  and ends red' failed

echo 'Test 12: every order has a limit in time and its target as an argument'
assert 'aws is called with a limit, always' test -z "$(grep -vE '^[[:space:]]*#' "$RUN_SH" | grep -E '(^|[ (|])aws (--region|ecr|logs|lambda)' | grep -vE 'timeout|^ +echo ')"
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
inputs_of() { local interface_file="$1" indent="$2"; awk '/^(  workflow_call:|inputs:)/{on=1} /^(    outputs:|outputs:|jobs:)/{on=0} on' "$interface_file" | sed -nE "s/^ {$indent}([a-z_]+):\$/\1/p" | sort; }
handed="$(sed -n "/50-deployment\/ecs@/,/^    needs:/s/^          \([a-z_]*\): .*/\1/p" "$WORKFLOW" | sort)"
assert 'the workflow hands over only inputs that the action has' test -z "$(comm -23 <(echo "$handed") <(inputs_of "$ACTION" 2))"
read_by_script="$(sed -nE 's/^#   (ECS_[A-Z_]+|ECR_REPOSITORY).*/\1/p' "$RUN_SH" | sort -u)"
assert 'the settings of the script are found' test "$(wc -l <<< "$read_by_script")" -gt 15
for step in 'check$' 'deploy/ecs/run.sh deploy'; do
  given="$(awk -v step="$step" '/^    - name:/{on=0} $0 ~ step {on=1} on' "$ACTION" | sed -nE 's/^        ([A-Z_]+): .*/\1/p')"
  missing="$(comm -23 <(grep -vE 'POLL|ROLLBACK|REGISTRY_' <<< "$read_by_script") <(sort <<< "$given"))"
  assert "the step '$step' hands over every setting of the script" test -z "$missing"
done
line_of() { local pattern="$1"; grep -nE "$pattern" "$ACTION" | head -1 | cut -d: -f1; }
assert 'the files are checked before the sign-in' test "$(line_of "name: 'Check'")" -lt "$(line_of 'configure-aws-credentials')"
assert 'there is no input for a key of Amazon' not grep -qiE '^ +(aws_)?(access|secret).*key' "$ACTION" "$WORKFLOW"
assert 'the job asks for the short-lived identity' grep -q "id-token: 'write'" "$WORKFLOW"
assert 'a release is never cancelled by the next one' grep -q 'cancel-in-progress: false' "$WORKFLOW"
assert 'an older tag that waited for its turn is refused' test "$(grep -n "still-newest.outputs.deploy != 'true'" "$WORKFLOW" | cut -d: -f1)" -lt "$(grep -n '50-deployment/ecs@' "$WORKFLOW" | cut -d: -f1)"
assert 'no other reusable workflow asks for the identity: it would stop its callers' test "$(grep -lE "^ +id-token: 'write'" "$SCRIPTS_DIR"/.github/workflows/{go,yarn,npm,dart,static}*.yaml | wc -l)" -eq 0
assert 'the Fly.io workflow hands the image to a second host' grep -q 'jobs.go-docker.outputs.image' "$SCRIPTS_DIR/.github/workflows/go-flyio.yaml"

assert 'only merged commits are released when nobody says otherwise' grep -qE '^ +default: true$' <(grep -A4 '^      require_default_branch:$' "$WORKFLOW")
for name in show_log allow_other_version; do
  for file in "$ACTION" "$WORKFLOW"; do
    assert "$name is off when nobody says otherwise (${file##*/})" grep -qE "^ +default: '?false'?\$" <(grep -A9 "^ *$name:\$" "$file")
  done
done
cancel_step="$(sed -n "/name: 'Say what a cancelled/,/^    needs:/p" "$WORKFLOW")"
assert 'a cancelled run says what it left behind' grep -q 'run.sh" cancelled' <<< "$cancel_step"
assert '  and only a cancelled one' grep -qx "        if: 'cancelled()'" <<< "$cancel_step"

echo '  The files alone, in a pull request'
files() { # files [VARIABLE=value...]: only the folder is given, as the action does
  STATUS=0
  OUT="$(cd "$PROJECT" || exit 1
    env -i PATH="$STAND_INS" HOME="$WORK_DIR/home" FAKE="$FAKE" ECS_DIRECTORY=ecs "$@" "$RUN_SH" files 2>&1)" || STATUS=$?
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

echo 'Test 14: a release that is cut off'
# cut_off <signal> <file> [VARIABLE=value...]: starts the release, and ends it when the file is there.
cut_off() {
  local signal="$1" file="$2" tries=600
  shift 2
  (
    cd "$PROJECT" || exit 1
    exec env -i PATH="$STAND_INS" FAKE="$FAKE" GITHUB_OUTPUT="$FAKE/output" "${SETTINGS[@]}" ECS_POLL_SECONDS=1 "$@" \
      setsid "$RUN_SH" deploy
  ) > "$FAKE/first" 2>&1 &
  local process=$!
  until [[ -f "$file" || "$tries" -eq 0 ]]; do
    sleep 0.1
    tries=$((tries - 1))
  done
  kill "-$signal" "$process" 2> /dev/null
  STATUS=0
  wait "$process" 2> /dev/null || STATUS=$?
  : > "$FAKE/argv"
}
for signal in TERM KILL; do
  fresh; echo 0 > "$FAKE/worker.desired"; echo endless > "$FAKE/web.plan"; echo endless > "$FAKE/worker.plan"
  cut_off "$signal" "$FAKE/worker.looks" ECS_CHECK_STOPPED=true ECS_RUN_ONCE=migrate
  assert "$signal: the release ends red" failed
  run cancelled
  assert '  what runs is said' says '| web | shop-web:1 |'
  assert '  a service that ran for the check only has zero copies again' test "$(cat "$FAKE/worker.desired")" = 0
  assert '  Amazon is not told to go back' not asked 'stop-service-deployment|update-service .*--service web'
  assert '  the command to go back is there, whole, without an account number' \
    says "aws ecs stop-service-deployment --region eu-west-1 --stop-type ROLLBACK --service-deployment-arn \"\$(aws ecs list-service-deployments --region eu-west-1 --cluster shop --service web --status PENDING IN_PROGRESS --query 'serviceDeployments[0].serviceDeploymentArn' --output text)\""
  assert '  and no account number anywhere' not says 111122223333
  assert '  and the same is in the summary' grep -q 'stop-service-deployment' "$FAKE/summary"
  assert '  and what was kept for it is gone' not test -e "$WORK_DIR/temp/ecs-release"
done
fresh; echo endless > "$FAKE/worker.plan"; echo at-once > "$FAKE/web.plan"
cut_off KILL "$FAKE/worker.looks"; touch "$FAKE/web.ended"; run cancelled
assert 'a change that ended already is taken back with the older definition and number' \
  says 'aws ecs update-service --region eu-west-1 --cluster shop --service web --task-definition shop-web:1 --desired-count 2'
fresh; echo endless > "$FAKE/once.plan"; cut_off TERM "$WORK_DIR/temp/ecs-release/once" ECS_RUN_ONCE=migrate; run cancelled
assert 'cut off during the one-time task: it is named' says 'The one-time task migrate (0123abc) was started'
assert '  no service was changed' says '| web | shop-web:1 | shop-web:1 | no |'
assert '  and there is nothing to take back' not says 'To go back'
fresh; run cancelled
assert 'cut off before it began: nothing was changed' says 'before it changed anything'
assert '  and nobody is asked' test -z "$ARGV"
fresh; run deploy
assert 'a release that ended leaves nothing behind' not test -e "$WORK_DIR/temp/ecs-release"

echo 'Test 15: a check of the caller failed after the release, and it goes back'
BACK='{"web":[{"definition":"shop-web:1","image":"sha256:1"}],"worker":[{"definition":"shop-worker:1","image":"sha256:1"}]}'
go_back() { # go_back [VARIABLE=value...]: after a release of the seventh revisions
  echo shop-web:7 > "$FAKE/web.now"; echo shop-worker:7 > "$FAKE/worker.now"
  rm -rf "$PROJECT/ecs"
  run deploy ECS_BEFORE="$BACK" ECS_IMAGE= ECR_REPOSITORY= ECS_DIRECTORY= ECS_SERVICES= "$@"
}
fresh; go_back
assert 'every service goes back to the definition from before' passed
assert '  web' asked 'update-service .*--service web --task-definition arn:aws:ecs:eu-west-1:111122223333:task-definition/shop-web:1$'
assert '  worker' asked 'update-service .*--service worker --task-definition arn:aws:ecs:eu-west-1:111122223333:task-definition/shop-worker:1$'
assert '  and the output says what runs' test "$(output after | jq -r '.web[0].definition')" = 'shop-web:1'
assert 'no image, no new revision and no task' not asked '^crane|register-task-definition|run-task'
assert 'its own change is followed, not the older one with the same aim' asked 'describe-service-deployments --service-deployment-arns [^ ]*/web/new'
assert '  nor is that one taken for an answer' not asked 'describe-service-deployments --service-deployment-arns [^ ]*/web/(old|earlier)'
fresh; echo rolled-back > "$FAKE/web.plan"; go_back
assert 'when Amazon does not take it, it ends red' failed
assert '  and says which one did not go back' says 'these did not go back: web.'
for reason in time address; do
  fresh; echo endless > "$FAKE/web.plan"; echo bad > "$FAKE/public.plan"
  if [[ "$reason" == 'time' ]]; then go_back ECS_SERVICE_TIMEOUT=1; else go_back "${ADDRESS[@]}" ECS_ADDRESS_TIMEOUT=1; fi
  assert "a way back that does not work in time ($reason) ends red" failed
  assert '  and never orders the bad version again' not asked 'stop-service-deployment'
done
fresh; go_back "${ADDRESS[@]}"
assert 'the address is moved and asked on the way back too' asked 'curl .*--resolve'
fresh; go_back; echo shop-web:1 > "$FAKE/web.now"; rm "$FAKE"/*.new "$FAKE"/*.ended "$FAKE"/*.looks "$FAKE/argv"
run deploy ECS_BEFORE="$BACK" ECS_IMAGE=
assert 'a service that runs the older version already is left alone' not asked 'update-service .*--service web'
assert '  and the other one goes back' asked 'update-service .*--service worker'
fresh; BACK='{"web":[],"worker":[{"definition":"shop-worker:1","image":"x"}]}' go_back
assert 'a service that ran nothing before ends it red' says 'there is none to go back to'
assert '  after the others went back' says '| worker | shop-worker:7 | shop-worker:1 | released |'
fresh; run deploy ECS_BEFORE="$BACK"
assert 'an image and a way back together are refused' failed
assert '  before anybody is asked' test -z "$ARGV"
fresh; run deploy ECS_IMAGE= ECS_BEFORE=
assert 'an output that got lost is no release' says '(ECS_IMAGE)'
for wrong in '{}' '[]' 'x' '{"web":[{"definition":"shop-web"}]}' '{"web":[{"definition":"a/b:1"}]}' '{"we b":[]}' '{"web":[{}]}' '{"web":[]} {"web":[]}'; do
  fresh; run check ECS_IMAGE= ECS_BEFORE="$wrong"
  assert "'$wrong' is no way back" says 'not the output `before` of a release'
done

echo 'Test 16: only merged code or a release tag is ever checked out'
REFUSE="$SCRIPTS_DIR/github/global/stages/50-deployment/ecs/refuse-ref.sh"
OUT=''
may_release() { # may_release <event> <ref> [default branch]
  local event_name="$1" ref_name="$2"
  env -i PATH="$PATH" GITHUB_EVENT_NAME="$event_name" GITHUB_REF="$ref_name" DEFAULT_BRANCH="${3-main}" "$REFUSE"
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
