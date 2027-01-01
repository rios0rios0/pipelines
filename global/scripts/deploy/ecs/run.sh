#!/usr/bin/env sh

# Release one delivered image to services of Amazon ECS on Fargate.
#
#   run.sh files    check only the files: every folder in ECS_DIRECTORY, which may name several. For a
#                   pull request or a developer: it needs no setting but that one, and asks nobody.
#   run.sh check    refuse an empty setting and a file that may not be released. Asks nobody.
#   run.sh deploy   the same check, then the release:
#
#     1. read what each service runs now
#     2. copy the image into Amazon's store (ECR), by digest, unless it is there
#     3. register every task definition; those without a service are only registered
#     4. run the one-time task, if there is one, and read its exit code
#     5. change all services, and wait until Amazon says how each change ended
#     6. as soon as the new copy of the service with an address runs: have the function move the
#        address, and ask the public address
#     7. compare what runs with what step 3 registered
#
# Until step 5 nothing that runs is touched, so a failure before it replaces nothing.
#
# "STABLE" IS NOT "RELEASED". After a failed change Amazon goes back to the old version and calls the
# service stable, and `aws ecs wait services-stable` ends well. So this script never asks for
# "stable": it reads how its own change ended, and compares the definition that runs with its own.
#
# The infrastructure code makes the service. This script changes its definition, and its
# `deploymentConfiguration` when the project keeps a `service.json`; it changes the number of copies
# only when asked (ECS_DESIRED_COUNT, ECS_CHECK_STOPPED). A service with zero copies is "stable" at once
# and proves nothing, so without one of the two it is refused.
#
# Files, in ECS_DIRECTORY, one folder for each name:
#   <name>/task-definition.json   for `aws ecs register-task-definition`; `<IMAGE>` is the image
#   <service>/service.json        optional, {"deploymentConfiguration": {...}} for `update-service`
#   <once>/run-task.json          optional, {"networkConfiguration": {...}} for `run-task`; without it
#                                 the task takes the network of the first service
#
# Variables. The credentials are the ones `aws` finds by itself; none is ever an argument.
#   AWS_REGION, ECS_CLUSTER       where the services are
#   ECR_REPOSITORY                the name of the store the image is copied to
#   ECS_IMAGE                     the delivered image, best by digest
#   ECS_IMAGE_REGISTRY_USERNAME, ECS_IMAGE_REGISTRY_PASSWORD
#                                 for the registry it is in; no password, no login
#   ECS_PLATFORM                  copy only this platform (`linux/arm64`); empty copies all
#   ECS_DIRECTORY                 the folder of the files
#   ECS_SERVICES                  the services, separated by blanks or lines
#   ECS_RUN_ONCE                  the one-time task, or empty
#   ECS_DEFINITIONS               definitions that are registered and start nothing
#   ECS_PLAIN_NAMES               settings that look like a secret and are none
#   ECS_DESIRED_COUNT             the number of copies to set: one number for all services, or one
#                                 `<service>=<number>` a line; empty leaves every number alone
#   ECS_CHECK_STOPPED             `true` starts one copy of a service that has none, for the check only,
#                                 and goes back to zero
#   ECS_ADDRESS_FUNCTION          the function that moves the address, or empty
#   ECS_ADDRESS_SERVICE           the service it moves it for (default: the first)
#   ECS_CHECK_URL                 an https address that must answer 200 after the change, or empty
#   ECS_CHECK_VERSION             what the field `version` of that answer must be, or empty
#   ECS_RUN_ONCE_TIMEOUT, ECS_SERVICE_TIMEOUT, ECS_ADDRESS_TIMEOUT, ECS_ROLLBACK_TIMEOUT
#                                 seconds: 900, 1200, 240, 600
#   ECS_SESSION_SECONDS           how long the sign-in is good for (3600). The waits above must fit in it
#   ECS_POLL_SECONDS              seconds between two questions (10)
#   DEPLOY_DRY_RUN                `true` ends after the check
#
# Written to GITHUB_OUTPUT: `image` (the digest), and as JSON `definitions` ({name: "family:revision"}),
# `before` and `after` ({service: [{definition, image}]}). No account number is in them: GitHub drops an
# output that holds a masked value.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
TOOL_NAME="deploy-ecs" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
. "$SCRIPTS_DIR/global/scripts/deploy/common.sh"
. "$SCRIPTS_DIR/global/scripts/shared/install-crane.sh"

MODE="${1:-deploy}"
case "$MODE" in
  files | check | deploy) ;;
  *)
    echo "usage: $0 [files|check|deploy]" >&2
    exit 2
    ;;
esac

ECS_FILES="$SCRIPTS_DIR/global/scripts/deploy/ecs"
ECS_DIRECTORY="${ECS_DIRECTORY:-}"
ECS_SERVICES="${ECS_SERVICES:-}"
ECS_RUN_ONCE="${ECS_RUN_ONCE:-}"
ECS_DEFINITIONS="${ECS_DEFINITIONS:-}"
ECS_PLATFORM="${ECS_PLATFORM:-}"
ECS_DESIRED_COUNT="${ECS_DESIRED_COUNT:-}"
ECS_CHECK_STOPPED="${ECS_CHECK_STOPPED:-false}"
ECS_ADDRESS_FUNCTION="${ECS_ADDRESS_FUNCTION:-}"
ECS_CHECK_URL="${ECS_CHECK_URL:-}"
ECS_CHECK_VERSION="${ECS_CHECK_VERSION:-}"
ECS_RUN_ONCE_TIMEOUT="${ECS_RUN_ONCE_TIMEOUT:-900}"
ECS_SERVICE_TIMEOUT="${ECS_SERVICE_TIMEOUT:-1200}"
ECS_ADDRESS_TIMEOUT="${ECS_ADDRESS_TIMEOUT:-240}"
ECS_ROLLBACK_TIMEOUT="${ECS_ROLLBACK_TIMEOUT:-600}"
ECS_SESSION_SECONDS="${ECS_SESSION_SECONDS:-3600}"
# The copy of the image, and everything short: the questions before, the comparison and the report after.
COPY_TIMEOUT=300
SHORT_WORK=360
ECS_POLL_SECONDS="${ECS_POLL_SECONDS:-10}"
NOTHING_CHANGED='No service was changed.'

fail() {
  echo "ERROR: $1" >&2
  [ "${GITHUB_ACTIONS:-}" = 'true' ] && echo "::error title=Release to ECS::$1"
  exit 1
}

warn() {
  echo "WARNING: $1" >&2
  [ "${GITHUB_ACTIONS:-}" = 'true' ] && echo "::warning title=Release to ECS::$1"
  return 0
}

now() {
  date +%s
}

# ---------------------------------------------------------------------------
# The check: settings and files. Everything that can be refused without asking Amazon is refused here.
# ---------------------------------------------------------------------------

# require_setting <variable> <what it is>
require_setting() {
  eval "_rs_value=\${$1:-}"
  # shellcheck disable=SC2154  # assigned by the eval above
  [ -n "$_rs_value" ] || fail "$2 is empty ($1). $NOTHING_CHANGED"
}

# require_seconds <variable>
require_seconds() {
  eval "_rs_value=\${$1:-}"
  case "$_rs_value" in
    '' | *[!0-9]*) fail "$1 must be a whole number of seconds, got '$_rs_value'. $NOTHING_CHANGED" ;;
  esac
}

# require_name <what it is> <value>: it becomes a folder and an argument.
require_name() {
  case "$2" in
    '' | -* | *[!A-Za-z0-9_-]*) fail "$1 '$2' is no name (letters, digits, '-' and '_'). $NOTHING_CHANGED" ;;
  esac
}

# wanted_copies <service>: the number that ECS_DESIRED_COUNT asks for, or nothing.
wanted_copies() {
  for _wc_entry in $ECS_DESIRED_COUNT; do
    case "$_wc_entry" in
      "$1="*) printf '%s' "${_wc_entry#*=}" ;;
      *=*) ;;
      *) printf '%s' "$_wc_entry" ;;
    esac
  done
}

# report_findings <file>: reads sentences on stdin; fails when there is one.
report_findings() {
  _rf_found="$(cat)"
  [ -z "$_rf_found" ] && return 0
  printf '%s\n' "$_rf_found" | while IFS= read -r _rf_line; do
    echo "ERROR: $1: $_rf_line" >&2
  done
  return 1
}

# check_json <file> <program> [jq arguments]: what the program finds wrong in the file.
check_json() {
  _cj_file="$1"
  _cj_program="$2"
  shift 2
  # jq's own message can quote the file, so it is not shown.
  if ! jq -es 'length == 1' "$_cj_file" > /dev/null 2>&1; then
    echo "it is not valid JSON" | report_findings "$_cj_file"
    return 1
  fi
  _cj_found="$(jq -r "$@" -f "$_cj_program" "$_cj_file" 2> /dev/null)" \
    || _cj_found="it does not have the shape that Amazon's command reads"
  printf '%s' "$_cj_found" | report_findings "$_cj_file"
}

# check_definition <folder>, check_way <folder>, check_network <folder>: one file each.
check_definition() {
  if [ ! -f "$1/task-definition.json" ]; then
    echo "ERROR: $1/task-definition.json does not exist" >&2
    return 1
  fi
  # shellcheck disable=SC2086  # a list of names
  check_json "$1/task-definition.json" "$ECS_FILES/check-definition.jq" \
    --argjson plain "$(jq -nc '$ARGS.positional' --args ${ECS_PLAIN_NAMES:-})"
}

check_way() {
  [ ! -f "$1/service.json" ] \
    || check_json "$1/service.json" "$ECS_FILES/check-service.jq" --argjson limit "$ECS_SERVICE_TIMEOUT"
}

check_network() {
  [ ! -f "$1/run-task.json" ] \
    || jq -e 'type == "object" and keys == ["networkConfiguration"]' "$1/run-task.json" > /dev/null 2>&1 \
    || { echo "ERROR: $1/run-task.json: it may hold \`networkConfiguration\` and nothing else" >&2; return 1; }
}

# check_files: every folder of every environment, by the same rules as the release.
check_files() {
  command -v jq > /dev/null 2>&1 || fail "'jq' is not installed."
  require_setting ECS_DIRECTORY 'the folder of the definitions'
  _cf_bad=0
  for _cf_directory in $ECS_DIRECTORY; do
    _cf_any=0
    for _cf_folder in "$_cf_directory"/*/; do
      [ -d "$_cf_folder" ] || continue
      _cf_any=1
      _cf_folder="${_cf_folder%/}"
      check_definition "$_cf_folder" || _cf_bad=1
      check_way "$_cf_folder" || _cf_bad=1
      check_network "$_cf_folder" || _cf_bad=1
    done
    if [ "$_cf_any" -eq 0 ]; then
      echo "ERROR: there is no folder of a service or a task in '$_cf_directory'" >&2
      _cf_bad=1
    fi
  done
  [ "$_cf_bad" -eq 0 ] || fail 'these files would not be released; each reason is above.'
  echo "The files in $(printf '%s' "$ECS_DIRECTORY" | tr -s '[:space:]' ' ') are in order."
}

if [ "$MODE" = 'files' ]; then
  check_files
  exit 0
fi

check() {
  command -v jq > /dev/null 2>&1 || fail "'jq' is not installed. $NOTHING_CHANGED"
  require_setting AWS_REGION 'the region'
  require_setting ECS_CLUSTER 'the cluster'
  require_setting ECR_REPOSITORY "the name of Amazon's image store"
  require_setting ECS_IMAGE 'the image'
  require_setting ECS_DIRECTORY 'the folder of the definitions'
  [ -n "$(printf '%s' "$ECS_SERVICES$ECS_RUN_ONCE$ECS_DEFINITIONS" | tr -d '[:space:]')" ] \
    || fail "the list of services is empty (ECS_SERVICES). $NOTHING_CHANGED"
  for _ch_name in ECS_RUN_ONCE_TIMEOUT ECS_SERVICE_TIMEOUT ECS_ADDRESS_TIMEOUT ECS_ROLLBACK_TIMEOUT ECS_POLL_SECONDS ECS_SESSION_SECONDS; do
    require_seconds "$_ch_name"
  done
  # Past the sign-in this could neither go back nor say what runs.
  _ch_longest=$((COPY_TIMEOUT + ECS_SERVICE_TIMEOUT + ECS_ADDRESS_TIMEOUT + ECS_ROLLBACK_TIMEOUT + SHORT_WORK))
  [ -z "$ECS_RUN_ONCE" ] || _ch_longest=$((_ch_longest + ECS_RUN_ONCE_TIMEOUT))
  [ "$_ch_longest" -le "$ECS_SESSION_SECONDS" ] \
    || fail "the release may take $_ch_longest seconds and its sign-in ends after $ECS_SESSION_SECONDS. Shorten the limits, or raise \`aws_role_duration\` and the role's longest session. $NOTHING_CHANGED"
  case "$ECS_IMAGE" in
    *[!A-Za-z0-9._/:@-]*) fail "ECS_IMAGE is no image reference: '$ECS_IMAGE'. $NOTHING_CHANGED" ;;
  esac
  case "$ECS_CHECK_URL" in
    '' | https://*) ;;
    *) fail "ECS_CHECK_URL must start with https://. $NOTHING_CHANGED" ;;
  esac
  require_name 'the cluster' "$ECS_CLUSTER"

  FIRST_SERVICE=''
  _ch_seen=' '
  _ch_bad=0
  for _ch_name in $ECS_SERVICES $ECS_RUN_ONCE $ECS_DEFINITIONS; do
    require_name 'the service or task' "$_ch_name"
    case "$_ch_seen" in
      *" $_ch_name "*) fail "'$_ch_name' is named twice. $NOTHING_CHANGED" ;;
    esac
    _ch_seen="$_ch_seen$_ch_name "
    check_definition "$ECS_DIRECTORY/$_ch_name" || _ch_bad=1
  done
  for _ch_name in $ECS_SERVICES; do
    FIRST_SERVICE="${FIRST_SERVICE:-$_ch_name}"
    check_way "$ECS_DIRECTORY/$_ch_name" || _ch_bad=1
  done

  ECS_ADDRESS_SERVICE="${ECS_ADDRESS_SERVICE:-$FIRST_SERVICE}"
  if [ -n "$ECS_ADDRESS_FUNCTION$ECS_CHECK_URL" ]; then
    case " $(printf '%s' "$ECS_SERVICES" | tr '\n\t' '  ') " in
      *" $ECS_ADDRESS_SERVICE "*) ;;
      *) fail "ECS_ADDRESS_SERVICE '$ECS_ADDRESS_SERVICE' is not one of the services. $NOTHING_CHANGED" ;;
    esac
  fi
  if [ -n "$ECS_RUN_ONCE" ]; then
    # Two would run side by side or one after the other, and nobody said which.
    require_name 'the one-time task' "$ECS_RUN_ONCE"
    check_network "$ECS_DIRECTORY/$ECS_RUN_ONCE" || _ch_bad=1
    if [ ! -f "$ECS_DIRECTORY/$ECS_RUN_ONCE/run-task.json" ] && [ -z "$FIRST_SERVICE" ]; then
      fail "the one-time task '$ECS_RUN_ONCE' has no run-task.json and there is no service whose network it could take. $NOTHING_CHANGED"
    fi
  fi
  for _ch_name in $ECS_DESIRED_COUNT; do
    case "$_ch_name" in
      *=*)
        case " $(printf '%s' "$ECS_SERVICES" | tr '\n\t' '  ') " in
          *" ${_ch_name%%=*} "*) ;;
          *) fail "ECS_DESIRED_COUNT names '${_ch_name%%=*}', which is not one of the services. $NOTHING_CHANGED" ;;
        esac
        ;;
    esac
  done
  for _ch_name in $ECS_SERVICES; do
    case "$(wanted_copies "$_ch_name")" in
      '') ;;
      0* | *[!0-9]* | ????*) fail "ECS_DESIRED_COUNT asks for no good number of copies of '$_ch_name': one number from 1 on, or one '<service>=<number>' a line. $NOTHING_CHANGED" ;;
    esac
  done
  [ "$_ch_bad" -eq 0 ] || fail "the files in '$ECS_DIRECTORY' may not be released; each reason is above. $NOTHING_CHANGED"
  echo "The settings and the files in '$ECS_DIRECTORY' are in order."
}

check
if [ "$MODE" = 'check' ]; then
  exit 0
fi
if deploy_is_dry_run; then
  echo "DRY RUN: nothing was asked and nothing was changed."
  exit 0
fi

# ---------------------------------------------------------------------------
# Asking Amazon
# ---------------------------------------------------------------------------

command -v aws > /dev/null 2>&1 \
  || fail "the AWS command line ('aws', version 2) is not installed on this runner. $NOTHING_CHANGED"
# An older command line knows no blue/green and refuses the file with a page of parameter names.
aws ecs update-service --generate-cli-skeleton input 2> /dev/null | grep -q 'bakeTimeInMinutes' \
  || fail "the AWS command line on this runner is too old: it does not know blue/green changes. $NOTHING_CHANGED"

WORK="$(mktemp -d)" || exit 1
RESTORE_TO_ZERO=''

# amazon <arguments>: one question or one order, with a limit in time. JSON on stdout.
amazon() {
  timeout 150 aws --region "$AWS_REGION" --output json --no-cli-pager \
    --cli-connect-timeout 10 --cli-read-timeout 120 "$@"
}

# restore_zero: the services that only ran for the check have zero copies again, however this ends.
restore_zero() {
  for _rz_service in $RESTORE_TO_ZERO; do
    if amazon ecs update-service --cluster "$ECS_CLUSTER" --service "$_rz_service" --desired-count 0 > /dev/null; then
      echo "$_rz_service has zero copies again."
    else
      warn "$_rz_service ran for the check only and could not be set back to zero copies. Do it by hand."
    fi
  done
  RESTORE_TO_ZERO=''
}

finish() {
  _fi_status=$?
  trap - EXIT
  restore_zero
  rm -rf "$WORK"
  exit "$_fi_status"
}
trap finish EXIT
trap 'echo "Cancelled. What Amazon was asked to do goes on there: look at the service before the next release." >&2; exit 143' HUP INT TERM

# without_account <ARN of a definition>: `family:revision`.
without_account() {
  printf '%s' "${1##*/}"
}

# running <service>: what the service runs now, as JSON: [{definition, image, arn, running, requested}].
# Amazon goes on naming a version that has left, with zero copies asked for and zero running.
running() {
  amazon ecs describe-services --cluster "$ECS_CLUSTER" --services "$1" > "$WORK/$1.service" || return 1
  jq -r '.services[0].currentServiceRevisions // [] | .[].arn' "$WORK/$1.service" > "$WORK/$1.revisions"
  if [ ! -s "$WORK/$1.revisions" ]; then
    echo '[]'
    return 0
  fi
  # shellcheck disable=SC2046  # a list of ARNs, which hold no blank
  amazon ecs describe-service-revisions --service-revision-arns $(cat "$WORK/$1.revisions") > "$WORK/$1.described" || return 1
  jq -c --slurpfile service "$WORK/$1.service" '
    ($service[0].services[0].currentServiceRevisions | map({key: .arn, value: .}) | from_entries) as $current
    | [.serviceRevisions[]
       | {arn: .taskDefinition,
          definition: (.taskDefinition | split("/") | last),
          image: ([.containerImages[]? | (.image | split("@")[1]) // .imageDigest // empty] | unique | join(" ")),
          running: ($current[.serviceRevisionArn].runningTaskCount // 0),
          requested: ($current[.serviceRevisionArn].requestedTaskCount // 0)}
       | select(.running > 0 or .requested > 0)]' "$WORK/$1.described"
}

for service in $ECS_SERVICES; do
  running "$service" > "$WORK/$service.before" \
    || fail "could not read the service '$service' in the cluster '$ECS_CLUSTER'. $NOTHING_CHANGED"
  [ "$(jq -r '.services[0].status // empty' "$WORK/$service.service")" = 'ACTIVE' ] \
    || fail "there is no active service '$service' in the cluster '$ECS_CLUSTER'; the infrastructure code makes it. $NOTHING_CHANGED"
  case "$(jq -r '.services[0].deploymentController.type // "ECS"' "$WORK/$service.service")" in
    ECS) ;;
    *) fail "the changes of '$service' are not made by ECS itself (deploymentController). $NOTHING_CHANGED" ;;
  esac
  jq -r '.services[0].desiredCount' "$WORK/$service.service" > "$WORK/$service.copies"
  cp "$WORK/$service.service" "$WORK/$service.found"
  echo "$service runs $(jq -r 'map(.definition) | join(", ") | if . == "" then "nothing" else . end' "$WORK/$service.before"), $(cat "$WORK/$service.copies") copies."
  # Amazon calls a service without copies stable at once, whatever the new version is worth.
  if [ "$(cat "$WORK/$service.copies")" -eq 0 ] && [ -z "$(wanted_copies "$service")" ] && ! deploy_is_truthy "$ECS_CHECK_STOPPED"; then
    fail "'$service' has zero copies, so a release would start nothing and prove nothing. Give the number of copies (ECS_DESIRED_COUNT), or have one started for the check only (ECS_CHECK_STOPPED). $NOTHING_CHANGED"
  fi
done

# ---------------------------------------------------------------------------
# The image
# ---------------------------------------------------------------------------

is_digest() {
  printf '%s' "$1" | grep -Eqx 'sha256:[0-9a-f]{64}'
}

# copy_image: leaves the image's digest in DIGEST and its reference in Amazon's store in IMAGE.
#
# Copied registry to registry and never built again, so what runs is what the pipeline tested. The copy
# keeps every platform, so its digest is the delivered one; ECS_PLATFORM takes one of them. The tag is
# named after the digest: it can never be moved to other bytes, and it keeps the image in the store.
# The credentials go to crane on stdin and live in a folder that is removed at the end.
copy_image() {
  _ci_store="$(amazon ecr describe-repositories --repository-names "$ECR_REPOSITORY" | jq -r '.repositories[0].repositoryUri // empty')"
  [ -n "$_ci_store" ] || fail "could not read the image store '$ECR_REPOSITORY'. $NOTHING_CHANGED"
  install_crane || fail "crane could not be installed. $NOTHING_CHANGED"
  mkdir -p "$WORK/docker"
  DOCKER_CONFIG="$WORK/docker"
  export DOCKER_CONFIG
  timeout 60 aws --region "$AWS_REGION" ecr get-login-password \
    | crane auth login "${_ci_store%%/*}" --username AWS --password-stdin > /dev/null \
    || fail "could not sign in to Amazon's image store. $NOTHING_CHANGED"

  # Going back must not depend on the registry the image came from.
  DIGEST="${ECS_IMAGE##*@}"
  if [ -z "$ECS_PLATFORM" ] && is_digest "$DIGEST" \
    && [ "$(timeout 60 crane digest "$_ci_store@$DIGEST" 2> /dev/null)" = "$DIGEST" ]; then
    echo "The image $DIGEST is in Amazon's store already."
  else
    if [ -n "${ECS_IMAGE_REGISTRY_PASSWORD:-}" ]; then
      case "${ECS_IMAGE%%/*}" in
        *.* | *:* | localhost) _ci_registry="${ECS_IMAGE%%/*}" ;;
        *) _ci_registry='index.docker.io' ;;
      esac
      printf '%s' "$ECS_IMAGE_REGISTRY_PASSWORD" \
        | crane auth login "$_ci_registry" --username "${ECS_IMAGE_REGISTRY_USERNAME:-}" --password-stdin > /dev/null \
        || fail "could not store the credentials for '$_ci_registry'. $NOTHING_CHANGED"
    fi
    DIGEST="$(timeout 60 crane digest ${ECS_PLATFORM:+--platform "$ECS_PLATFORM"} "$ECS_IMAGE")"
    is_digest "$DIGEST" \
      || fail "could not read the image '$ECS_IMAGE'${ECS_PLATFORM:+ for $ECS_PLATFORM}. Was it pushed, and may this job read it ('packages: read')? $NOTHING_CHANGED"
    case "$ECS_IMAGE" in
      *@*) _ci_source="${ECS_IMAGE%@*}@$DIGEST" ;;
      *) _ci_source="$(printf '%s' "$ECS_IMAGE" | sed 's|:[^:/]*$||')@$DIGEST" ;;
    esac
    echo "Copying $DIGEST to Amazon's store..."
    timeout "$COPY_TIMEOUT" crane copy "$_ci_source" "$_ci_store:sha256-${DIGEST#sha256:}" \
      || fail "could not copy the image to Amazon's store. $NOTHING_CHANGED"
    [ "$(timeout 60 crane digest "$_ci_store@$DIGEST" 2> /dev/null)" = "$DIGEST" ] \
      || fail "the image in Amazon's store is not the one that was copied. $NOTHING_CHANGED"
  fi
  rm -rf "$DOCKER_CONFIG"
  unset DOCKER_CONFIG ECS_IMAGE_REGISTRY_PASSWORD
  IMAGE="$_ci_store@$DIGEST"
}
copy_image

# ---------------------------------------------------------------------------
# The definitions. Amazon gives each one a new revision, which is how this release knows its own.
# ---------------------------------------------------------------------------

for name in $ECS_SERVICES $ECS_RUN_ONCE $ECS_DEFINITIONS; do
  jq --arg image "$IMAGE" '(.containerDefinitions[] | select(.image == "<IMAGE>") | .image) = $image' \
    "$ECS_DIRECTORY/$name/task-definition.json" > "$WORK/$name.definition"
  amazon ecs register-task-definition --cli-input-json "file://$WORK/$name.definition" \
    | jq -r '.taskDefinition.taskDefinitionArn // empty' > "$WORK/$name.arn"
  [ -s "$WORK/$name.arn" ] || fail "Amazon did not take the definition of '$name'. $NOTHING_CHANGED"
  echo "Registered $(without_account "$(cat "$WORK/$name.arn")") for $name."
done

# ---------------------------------------------------------------------------
# The task that runs once
# ---------------------------------------------------------------------------

# show_log <task id>: the log of the one-time task. Its lines are not commands for GitHub.
show_log() {
  _sl_container="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .name' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  _sl_group="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .logConfiguration | select(.logDriver == "awslogs") | .options["awslogs-group"] // empty' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  _sl_prefix="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .logConfiguration.options["awslogs-stream-prefix"] // empty' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  if [ -z "$_sl_group" ] || [ -z "$_sl_prefix" ]; then
    echo "The log of '$ECS_RUN_ONCE' cannot be shown: its container names no awslogs-group and awslogs-stream-prefix."
    return 0
  fi
  if ! amazon logs get-log-events --log-group-name "$_sl_group" --start-from-head --limit 2000 \
    --log-stream-name "$_sl_prefix/$_sl_container/$1" > "$WORK/log" 2> /dev/null; then
    echo "The log of '$ECS_RUN_ONCE' could not be read ($_sl_group, $_sl_prefix/$_sl_container/$1)."
    return 0
  fi
  _sl_stop="log-$1"
  echo "---- log of $ECS_RUN_ONCE ($(jq '.events | length' "$WORK/log") lines, 2000 at most)"
  echo "::stop-commands::$_sl_stop"
  jq -r '.events[].message' "$WORK/log"
  echo "::$_sl_stop::"
  echo "----"
}

# run_once: ends the script unless the task ran and every container with the image ended with 0.
#
# `tasks-stopped` alone is no success: a task that never started is stopped too, and has no exit code.
run_once() {
  _ro_family="$(jq -r '.family' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  _ro_end=$(($(now) + ECS_RUN_ONCE_TIMEOUT))

  # A cancelled run leaves its task running at Amazon, and two at once may do their work against each other.
  while :; do
    _ro_others="$(amazon ecs list-tasks --cluster "$ECS_CLUSTER" --family "$_ro_family" --desired-status RUNNING | jq -r '.taskArns | length')"
    [ -n "$_ro_others" ] || fail "could not ask whether '$ECS_RUN_ONCE' is still running from an earlier release. $NOTHING_CHANGED"
    [ "$_ro_others" -eq 0 ] && break
    [ "$(now)" -lt "$_ro_end" ] || fail "'$ECS_RUN_ONCE' of an earlier release is still running. $NOTHING_CHANGED"
    echo "Waiting for '$ECS_RUN_ONCE' of an earlier release to end..."
    sleep "$ECS_POLL_SECONDS"
  done

  if [ -f "$ECS_DIRECTORY/$ECS_RUN_ONCE/run-task.json" ]; then
    jq -c '.networkConfiguration' "$ECS_DIRECTORY/$ECS_RUN_ONCE/run-task.json" > "$WORK/network"
  else
    jq -ce '.services[0].networkConfiguration' "$WORK/$FIRST_SERVICE.found" > "$WORK/network" \
      || fail "the service '$FIRST_SERVICE' names no network for '$ECS_RUN_ONCE'. $NOTHING_CHANGED"
  fi
  # The token makes a repeated order the same order: the command line repeats one that got no answer.
  amazon ecs run-task --cluster "$ECS_CLUSTER" --launch-type FARGATE --count 1 --started-by release \
    --client-token "$(printf '%s' "${GITHUB_RUN_ID:-$$}-${GITHUB_RUN_ATTEMPT:-$(now)}-$(cat "$WORK/$ECS_RUN_ONCE.arn")" | sha256sum | cut -c1-64)" \
    --network-configuration "file://$WORK/network" \
    --task-definition "$(cat "$WORK/$ECS_RUN_ONCE.arn")" > "$WORK/task" \
    || fail "Amazon did not start '$ECS_RUN_ONCE'. $NOTHING_CHANGED"
  _ro_task="$(jq -r '.tasks[0].taskArn // empty' "$WORK/task")"
  [ -n "$_ro_task" ] \
    || fail "Amazon did not start '$ECS_RUN_ONCE': $(jq -r '[.failures[]?.reason] | join("; ")' "$WORK/task"). $NOTHING_CHANGED"
  echo "$ECS_RUN_ONCE runs once, as the task ${_ro_task##*/}..."

  while :; do
    if amazon ecs describe-tasks --cluster "$ECS_CLUSTER" --tasks "$_ro_task" > "$WORK/task" \
      && [ "$(jq -r '.tasks[0].lastStatus // empty' "$WORK/task")" = 'STOPPED' ]; then
      break
    fi
    # It is left alone: stopping it in the middle of its work may be worse than waiting for it.
    if [ "$(now)" -ge "$_ro_end" ]; then
      show_log "${_ro_task##*/}"
      fail "'$ECS_RUN_ONCE' did not end in $ECS_RUN_ONCE_TIMEOUT seconds and is STILL RUNNING. $NOTHING_CHANGED"
    fi
    sleep "$ECS_POLL_SECONDS"
  done
  show_log "${_ro_task##*/}"

  _ro_codes="$(jq -r --slurpfile definition "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json" '
    [$definition[0].containerDefinitions[] | select(.image == "<IMAGE>") | .name] as $ours
    | [.tasks[0].containers[] | select(.name as $name | $ours | index($name) != null) | .exitCode | if . == null then "none" else tostring end]
    | if length == ($ours | length) then unique | join(" ") else "none" end' "$WORK/task")"
  _ro_reason="$(jq -r '[.tasks[0].stopCode, .tasks[0].stoppedReason, (.tasks[0].containers[]?.reason)] | map(select(. != null)) | unique | join("; ")' "$WORK/task")"
  case "$_ro_codes" in
    0) echo "$ECS_RUN_ONCE ended with exit code 0." ;;
    *none* | '') fail "'$ECS_RUN_ONCE' never ran: it has no exit code ($_ro_reason). $NOTHING_CHANGED" ;;
    *) fail "'$ECS_RUN_ONCE' failed with exit code $_ro_codes ($_ro_reason). $NOTHING_CHANGED" ;;
  esac
}
[ -z "$ECS_RUN_ONCE" ] || run_once

# ---------------------------------------------------------------------------
# The change. Each service has a state in $WORK/<service>.state:
#   changing   Amazon is at work
#   released   Amazon calls this very change successful
#   failed     it does not, or it went back; the reason is in $WORK/<service>.reason
# ---------------------------------------------------------------------------

state() {
  cat "$WORK/$1.state"
}

# settle <service> <state> [reason]
settle() {
  printf '%s' "$2" > "$WORK/$1.state"
  printf '%s' "${3:-}" > "$WORK/$1.reason"
  echo "$1: $2${3:+ ($3)}"
}

# change <service>: orders the change. Nothing is forced.
change() {
  _cg_service="$1"
  set -- --cluster "$ECS_CLUSTER" --service "$_cg_service" --task-definition "$(cat "$WORK/$_cg_service.arn")"
  if [ -f "$ECS_DIRECTORY/$_cg_service/service.json" ]; then
    jq -c '.deploymentConfiguration' "$ECS_DIRECTORY/$_cg_service/service.json" > "$WORK/$_cg_service.way"
    set -- "$@" --deployment-configuration "file://$WORK/$_cg_service.way"
  fi
  _cg_copies="$(wanted_copies "$_cg_service")"
  if [ -n "$_cg_copies" ]; then
    set -- "$@" --desired-count "$_cg_copies"
  elif [ "$(cat "$WORK/$_cg_service.copies")" -eq 0 ]; then
    set -- "$@" --desired-count 1
    RESTORE_TO_ZERO="$RESTORE_TO_ZERO $_cg_service"
  fi
  if ! amazon ecs update-service "$@" > "$WORK/$_cg_service.update"; then
    settle "$_cg_service" failed 'Amazon refused the change'
  else
    settle "$_cg_service" changing
  fi
}

# find_change <service>: the ARN of OUR change, in $WORK/<service>.change. Amazon lists the changes by the
# revision of the service they lead to, and only ours leads to the definition registered above.
find_change() {
  [ -s "$WORK/$1.change" ] && return 0
  amazon ecs list-service-deployments --cluster "$ECS_CLUSTER" --service "$1" --max-results 10 > "$WORK/$1.changes" || return 1
  _fc_revisions="$(jq -r '[.serviceDeployments[]?.targetServiceRevisionArn // empty] | unique | .[]' "$WORK/$1.changes")"
  [ -n "$_fc_revisions" ] || return 1
  # shellcheck disable=SC2086  # a list of ARNs, which hold no blank
  amazon ecs describe-service-revisions --service-revision-arns $_fc_revisions > "$WORK/$1.targets" || return 1
  jq -r --arg arn "$(cat "$WORK/$1.arn")" --slurpfile targets "$WORK/$1.targets" '
    [$targets[0].serviceRevisions[] | select(.taskDefinition == $arn) | .serviceRevisionArn] as $ours
    | first(.serviceDeployments[] | select(.targetServiceRevisionArn as $target | $ours | index($target) != null)) | .serviceDeploymentArn // empty' \
    "$WORK/$1.changes" > "$WORK/$1.change"
  [ -s "$WORK/$1.change" ]
}

# look <service>: reads how our change goes, and settles it when Amazon says that it ended.
look() {
  find_change "$1" || return 0
  amazon ecs describe-service-deployments --service-deployment-arns "$(cat "$WORK/$1.change")" > "$WORK/$1.progress" || return 0
  _lo_status="$(jq -r '.serviceDeployments[0].status // empty' "$WORK/$1.progress")"
  case "$_lo_status" in
    SUCCESSFUL) settle "$1" released ;;
    STOPPED | ROLLBACK_SUCCESSFUL | ROLLBACK_FAILED)
      settle "$1" failed "$_lo_status: $(jq -r '.serviceDeployments[0] | .statusReason // .rollback.reason // "Amazon gives no reason"' "$WORK/$1.progress")"
      ;;
    *) ;;
  esac
}

# order_back <service> <why>: asks Amazon to end our change by going back.
order_back() {
  _gb_reason="$2"
  echo "$1: going back: $_gb_reason"
  if ! find_change "$1" \
    || ! amazon ecs stop-service-deployment --stop-type ROLLBACK --service-deployment-arn "$(cat "$WORK/$1.change")" > /dev/null; then
    settle "$1" failed "$_gb_reason; Amazon did not take the order to go back"
  fi
}

# await_back <service> <why>: waits until Amazon went back, never past the time that all going back may take.
await_back() {
  [ "$(state "$1")" = 'changing' ] || return 0
  _gb_reason="$2"
  _gb_end=$(($(now) + ECS_ROLLBACK_TIMEOUT))
  [ "$_gb_end" -le "$BACK_END" ] || _gb_end="$BACK_END"
  while [ "$(state "$1")" = 'changing' ] && [ "$(now)" -lt "$_gb_end" ]; do
    sleep "$ECS_POLL_SECONDS"
    look "$1"
  done
  if [ "$(state "$1")" = 'changing' ]; then
    _gb_reason="$_gb_reason; Amazon is still going back"
  fi
  settle "$1" failed "$_gb_reason"
}

# address_leads_here: whether the function says that the address leads to our new copy, and to nothing else.
address_leads_here() {
  jq -nc --arg cluster "$ECS_CLUSTER" --arg service "$ECS_ADDRESS_SERVICE" --arg arn "$(cat "$WORK/$ECS_ADDRESS_SERVICE.arn")" \
    '{source: "release", cluster: $cluster, service: $service, taskDefinition: $arn}' > "$WORK/event"
  amazon lambda invoke --function-name "$ECS_ADDRESS_FUNCTION" --cli-binary-format raw-in-base64-out \
    --payload "file://$WORK/event" "$WORK/answer" > "$WORK/invoked" || return 1
  [ "$(jq -r '.FunctionError // empty' "$WORK/invoked")" = '' ] || return 1
  jq -e --arg arn "$(cat "$WORK/$ECS_ADDRESS_SERVICE.arn")" '.taskDefinitions == [$arn]' "$WORK/answer" > /dev/null 2>&1 || return 1
  ADDRESSES="$(jq -r '.addresses // [] | .[] | strings | select(test("^[0-9a-fA-F.:]+$"))' "$WORK/answer" 2> /dev/null)"
}

# good_answer [curl arguments]: 200 from the public address and, when asked for, this version. The
# certificate is checked as always.
good_answer() {
  _ga_status="$(curl --silent --proto '=https' --max-time 10 --output "$WORK/public" --write-out '%{http_code}' "$@" "$ECS_CHECK_URL")"
  [ "$_ga_status" = '200' ] || return 1
  [ -z "$ECS_CHECK_VERSION" ] \
    || [ "$(jq -r '.version? // empty' "$WORK/public" 2> /dev/null)" = "$ECS_CHECK_VERSION" ]
}

# public_answer_is_good: a good answer at each address the function named, then by the name alone.
#
# The name by itself proves little: whoever resolves it here may remember the old address for a while, and
# the old copy, which still runs, answers well.
public_answer_is_good() {
  _pa_host="${ECS_CHECK_URL#https://}"
  _pa_host="${_pa_host%%[/?#]*}"
  case "$_pa_host" in
    *:*) _pa_port="${_pa_host##*:}" ;;
    *) _pa_port=443 ;;
  esac
  for _pa_address in $ADDRESSES; do
    good_answer --resolve "${_pa_host%%:*}:$_pa_port:$_pa_address" || return 1
  done
  good_answer
}

# check_address: one round; ADDRESS is `waiting`, then `moved`, then `good` or `bad`.
#
# It starts as soon as a new copy runs, not when Amazon calls the change successful: until then the old
# copy still runs, and a new one that does not answer can be taken back without a gap.
check_address() {
  if [ "$ADDRESS" = 'waiting' ] && [ -z "$ADDRESS_END" ]; then
    if [ "$(state "$ECS_ADDRESS_SERVICE")" = 'changing' ]; then
      jq -e '.serviceDeployments[0] | (.targetServiceRevision.runningTaskCount // 0) > 0 or .lifecycleStage == "BAKE_TIME"' \
        "$WORK/$ECS_ADDRESS_SERVICE.progress" > /dev/null 2>&1 || return 0
    fi
    ADDRESS_END=$(($(now) + ECS_ADDRESS_TIMEOUT))
  fi
  if [ "$ADDRESS" = 'waiting' ] && { [ -z "$ECS_ADDRESS_FUNCTION" ] || address_leads_here; }; then
    ADDRESS='moved'
    [ -z "$ECS_ADDRESS_FUNCTION" ] || echo "The address leads to the new copy of $ECS_ADDRESS_SERVICE."
  fi
  if [ "$ADDRESS" = 'moved' ] && { [ -z "$ECS_CHECK_URL" ] || public_answer_is_good; }; then
    ADDRESS='good'
    [ -z "$ECS_CHECK_URL" ] || echo "$ECS_CHECK_URL answers${ECS_CHECK_VERSION:+ with version $ECS_CHECK_VERSION}."
    return 0
  fi
  [ "$(now)" -lt "$ADDRESS_END" ] && return 0
  if [ "$ADDRESS" = 'moved' ]; then
    ADDRESS_REASON="$ECS_CHECK_URL did not give the right answer in $ECS_ADDRESS_TIMEOUT seconds"
  else
    ADDRESS_REASON="the address did not lead to the new copy after $ECS_ADDRESS_TIMEOUT seconds"
  fi
  ADDRESS='bad'
}

for service in $ECS_SERVICES; do
  change "$service"
done

ADDRESS='good'
ADDRESSES=''
ADDRESS_END=''
ADDRESS_REASON=''
if [ -n "$ECS_ADDRESS_FUNCTION$ECS_CHECK_URL" ] && [ "$(state "$ECS_ADDRESS_SERVICE")" = 'changing' ]; then
  ADDRESS='waiting'
fi
CHANGE_END=$(($(now) + ECS_SERVICE_TIMEOUT))
BACK_END=$((CHANGE_END + ECS_ADDRESS_TIMEOUT + ECS_ROLLBACK_TIMEOUT))
while :; do
  CHANGING=''
  for service in $ECS_SERVICES; do
    [ "$(state "$service")" != 'changing' ] || look "$service"
    [ "$(state "$service")" != 'changing' ] || CHANGING="$CHANGING $service"
  done
  case "$ADDRESS" in
    waiting | moved)
      if [ "$(state "$ECS_ADDRESS_SERVICE")" = 'failed' ]; then
        ADDRESS='given up'
      else
        check_address
      fi
      ;;
  esac
  if [ "$ADDRESS" = 'bad' ]; then
    if [ "$(state "$ECS_ADDRESS_SERVICE")" = 'changing' ]; then
      order_back "$ECS_ADDRESS_SERVICE" "$ADDRESS_REASON"
      await_back "$ECS_ADDRESS_SERVICE" "$ADDRESS_REASON"
    else
      settle "$ECS_ADDRESS_SERVICE" failed "$ADDRESS_REASON; the change had ended, so Amazon does not go back by itself"
    fi
    ADDRESS='given up'
    continue
  fi
  [ -n "$CHANGING" ] || [ "$ADDRESS" = 'waiting' ] || [ "$ADDRESS" = 'moved' ] || break
  if [ "$(now)" -ge "$CHANGE_END" ] && [ -n "$CHANGING" ]; then
    # All are told first: they go back side by side, not one after the other.
    for service in $CHANGING; do
      order_back "$service" "the change did not end in $ECS_SERVICE_TIMEOUT seconds"
    done
    for service in $CHANGING; do
      await_back "$service" "the change did not end in $ECS_SERVICE_TIMEOUT seconds"
    done
    continue
  fi
  sleep "$ECS_POLL_SECONDS"
done

# The address must lead back to the old copy too. The function also runs by itself, so this only hurries it.
if [ "$ADDRESS" = 'given up' ] && [ -n "$ECS_ADDRESS_FUNCTION" ]; then
  address_leads_here || true
fi

# ---------------------------------------------------------------------------
# What runs now is what counts, whatever was said on the way.
# ---------------------------------------------------------------------------

# runs_only_ours <service>: exactly our definition, with every copy that was asked for.
runs_only_ours() {
  running "$1" > "$WORK/$1.after" || return 1
  jq -e --arg arn "$(cat "$WORK/$1.arn")" \
    'length == 1 and .[0].arn == $arn and .[0].running > 0 and .[0].running >= .[0].requested' "$WORK/$1.after" > /dev/null
}

FAILED=''
for service in $ECS_SERVICES; do
  if [ "$(state "$service")" = 'failed' ]; then
    running "$service" > "$WORK/$service.after" || echo '[]' > "$WORK/$service.after"
  else
    # The old copies may take a moment to leave the answer.
    tries=6
    until runs_only_ours "$service"; do
      tries=$((tries - 1))
      if [ "$tries" -eq 0 ]; then
        settle "$service" failed 'Amazon called the change successful, and what runs is not what this release registered'
        break
      fi
      sleep "$ECS_POLL_SECONDS"
    done
  fi
  [ "$(state "$service")" != 'failed' ] || FAILED="$FAILED $service"
  [ -s "$WORK/$service.after" ] || echo '[]' > "$WORK/$service.after"
done

# by_service <suffix>: {service: [{definition, image}]}
by_service() {
  for _bs_service in $ECS_SERVICES; do
    jq -c --arg service "$_bs_service" '{($service): map({definition, image})}' "$WORK/$_bs_service.$1"
  done | jq -sc 'add // {}'
}
BEFORE="$(by_service before)"
AFTER="$(by_service after)"
DEFINITIONS="$(for name in $ECS_SERVICES $ECS_RUN_ONCE $ECS_DEFINITIONS; do
  jq -nc --arg name "$name" --arg definition "$(without_account "$(cat "$WORK/$name.arn")")" '{($name): $definition}'
done | jq -sc 'add')"

jq -n --arg environment "${DEPLOY_ENVIRONMENT:-production}" --arg image "$DIGEST" --arg failed "$FAILED" \
  --argjson definitions "$DEFINITIONS" --argjson before "$BEFORE" --argjson after "$AFTER" \
  '{provider: "ecs", environment: $environment, image: $image, definitions: $definitions, before: $before, after: $after,
    failed: ($failed | split(" ") | map(select(. != "")))}' > "$REPORT_PATH/deployment.json"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'image=%s\ndefinitions=%s\nbefore=%s\nafter=%s\n' "$DIGEST" "$DEFINITIONS" "$BEFORE" "$AFTER" >> "$GITHUB_OUTPUT"
fi

{
  echo "| Service | Before | Now | Result |"
  echo "|---|---|---|---|"
  for service in $ECS_SERVICES; do
    printf '| %s | %s | %s | %s |\n' "$service" \
      "$(jq -r 'map(.definition) | join(", ")' "$WORK/$service.before")" \
      "$(jq -r 'map(.definition) | join(", ")' "$WORK/$service.after")" \
      "$(state "$service")$(sed 's/^\(.\)/: \1/; s/|/\//g' "$WORK/$service.reason")"
  done
} > "$WORK/summary"
cat "$WORK/summary"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || cat "$WORK/summary" >> "$GITHUB_STEP_SUMMARY"

if [ -n "$FAILED" ]; then
  fail "not released:$FAILED. The table above says which version each service runs. To go back with all of them, run this step with the image and the files of the older version."
fi
echo "Released $DIGEST."
