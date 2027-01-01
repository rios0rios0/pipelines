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
#     3. register the definition of the one-time task, if there is one, run it, and read its exit code
#     4. register the definitions of the services
#     5. change all services, and wait until Amazon says how each change ended
#     6. as soon as the new copy of the service with an address runs: have the function move the
#        address, and ask the public address
#     7. compare what runs with what step 4 registered
#     8. register the definitions without a service, only when every service was released: whoever starts
#        the newest one must never get the version of a release that failed
#
#                   With ECS_BEFORE it goes BACK instead: steps 1 and 5 to 7, with the definitions that ran before
#                   and that Amazon still has. No image, no file, no one-time task, no new revision.
#   run.sh cancelled  after `deploy` was cut off: says what runs, gives a service that was started for the
#                   check only its zero copies back, and prints the commands to go back. It does not go back:
#                   Amazon's own guard goes on deciding.
#
# Until step 5 nothing that runs is touched, so a failure before it replaces nothing.
#
# NOTHING THAT A PROGRAM SAID IS SHOWN: not the log of the one-time task, unless ECS_SHOW_LOG asks for it,
# nor the answer of the function or of the public address. An error of a database can carry a person's data,
# and more people read the log of a run than the log at Amazon.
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
#   ECS_BEFORE                    go back: the output `before` of the release that is taken back. It names the
#                                 services too. Not together with ECS_IMAGE
#   ECS_SHOW_LOG                  `true` shows the log of the one-time task in the run
#   ECS_ALLOW_OTHER_VERSION       `true` releases, on a release tag, an image that was not published under it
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

_changing='changing'

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
TOOL_NAME="deploy-ecs" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
. "$SCRIPTS_DIR/global/scripts/deploy/common.sh"
. "$SCRIPTS_DIR/global/scripts/shared/install-release-tool.sh"

MODE="${1:-deploy}"
case "$MODE" in
  files | check | deploy | cancelled) ;;
  *)
    echo "usage: $0 [files|check|deploy|cancelled]" >&2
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
ECS_BEFORE="${ECS_BEFORE:-}"
ECS_SHOW_LOG="${ECS_SHOW_LOG:-false}"
ECS_ALLOW_OTHER_VERSION="${ECS_ALLOW_OTHER_VERSION:-false}"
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
  _rs_variable="$1"
  _rs_title="$2"
  eval "_rs_value=\${$_rs_variable:-}"
  # shellcheck disable=SC2154  # assigned by the eval above
  [ -n "$_rs_value" ] || fail "$_rs_title is empty ($_rs_variable). $NOTHING_CHANGED"
}

# require_seconds <variable>
require_seconds() {
  _rn_variable="$1"
  eval "_rs_value=\${$_rn_variable:-}"
  case "$_rs_value" in
    '' | *[!0-9]*) fail "$_rn_variable must be a whole number of seconds, got '$_rs_value'. $NOTHING_CHANGED" ;;
    *) ;;
  esac
}

# require_name <what it is> <value>: it becomes a folder and an argument.
require_name() {
  _rq_title="$1"
  _rq_name="$2"
  case "$_rq_name" in
    '' | -* | *[!A-Za-z0-9_-]*) fail "$_rq_title '$_rq_name' is no name (letters, digits, '-' and '_'). $NOTHING_CHANGED" ;;
    *) ;;
  esac
}

# wanted_copies <service>: the number that ECS_DESIRED_COUNT asks for, or nothing.
wanted_copies() {
  _wc_service="$1"
  for _wc_entry in $ECS_DESIRED_COUNT; do
    case "$_wc_entry" in
      "$_wc_service="*) printf '%s' "${_wc_entry#*=}" ;;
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
  _cd_folder="$1"
  if [ ! -f "$_cd_folder/task-definition.json" ]; then
    echo "ERROR: $_cd_folder/task-definition.json does not exist" >&2
    return 1
  fi
  # shellcheck disable=SC2086  # a list of names
  check_json "$_cd_folder/task-definition.json" "$ECS_FILES/check-definition.jq" \
    --argjson plain "$(jq -nc '$ARGS.positional' --args ${ECS_PLAIN_NAMES:-})"
}

check_way() {
  _cy_folder="$1"
  [ ! -f "$_cy_folder/service.json" ] \
    || check_json "$_cy_folder/service.json" "$ECS_FILES/check-service.jq" --argjson limit "$ECS_SERVICE_TIMEOUT"
}

check_network() {
  _cn_folder="$1"
  [ ! -f "$_cn_folder/run-task.json" ] \
    || jq -e 'type == "object" and keys == ["networkConfiguration"]' "$_cn_folder/run-task.json" > /dev/null 2>&1 \
    || { echo "ERROR: $_cn_folder/run-task.json: it may hold \`networkConfiguration\` and nothing else" >&2; return 1; }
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

# going_back: whether this run takes a release back.
going_back() {
  [ -n "$ECS_BEFORE" ]
}

# check_before: what ECS_BEFORE must look like. Its services take the place of the list.
check_before() {
  [ -z "${ECS_IMAGE:-}" ] || fail "an image and ECS_BEFORE were given. One releases and the other goes back: give one. $NOTHING_CHANGED"
  printf '%s' "$ECS_BEFORE" | jq -es 'length == 1 and (.[0] | type == "object" and length > 0 and all(to_entries[];
      (.key | test("^[A-Za-z0-9_][A-Za-z0-9_-]*$")) and (.value | type == "array"
        and all(.[]; .definition | type == "string" and test("^[A-Za-z0-9_-]+:[0-9]+$")))))' > /dev/null 2>&1 \
    || fail "ECS_BEFORE is not the output \`before\` of a release. $NOTHING_CHANGED"
  ECS_SERVICES="$(printf '%s' "$ECS_BEFORE" | jq -r 'keys[]')"
  ECS_RUN_ONCE=''
  ECS_DEFINITIONS=''
}

check() {
  command -v jq > /dev/null 2>&1 || fail "'jq' is not installed. $NOTHING_CHANGED"
  require_setting AWS_REGION 'the region'
  require_setting ECS_CLUSTER 'the cluster'
  if going_back; then
    check_before
  else
    require_setting ECR_REPOSITORY "the name of Amazon's image store"
    require_setting ECS_IMAGE 'the image'
    require_setting ECS_DIRECTORY 'the folder of the definitions'
  fi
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
  case "${ECS_IMAGE:-}" in
    *[!A-Za-z0-9._/:@-]*) fail "ECS_IMAGE is no image reference: '$ECS_IMAGE'. $NOTHING_CHANGED" ;;
    *) ;;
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
      *) ;;
    esac
    _ch_seen="$_ch_seen$_ch_name "
    going_back || check_definition "$ECS_DIRECTORY/$_ch_name" || _ch_bad=1
  done
  for _ch_name in $ECS_SERVICES; do
    FIRST_SERVICE="${FIRST_SERVICE:-$_ch_name}"
    going_back || check_way "$ECS_DIRECTORY/$_ch_name" || _ch_bad=1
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
      *) ;;
    esac
  done
  for _ch_name in $ECS_SERVICES; do
    case "$(wanted_copies "$_ch_name")" in
      '') ;;
      0* | *[!0-9]* | ????*) fail "ECS_DESIRED_COUNT asks for no good number of copies of '$_ch_name': one number from 1 on, or one '<service>=<number>' a line. $NOTHING_CHANGED" ;;
      *) ;;
    esac
  done
  [ "$_ch_bad" -eq 0 ] || fail "the files in '$ECS_DIRECTORY' may not be released; each reason is above. $NOTHING_CHANGED"
  if going_back; then
    echo "The settings are in order. This run goes back."
  else
    echo "The settings and the files in '$ECS_DIRECTORY' are in order."
  fi
}

# need_aws: the command line is there and knows blue/green. It asks nobody and needs no sign-in, so `check`
# says it too, before there is anything to sign in with.
need_aws() {
  command -v aws > /dev/null 2>&1 \
    || fail "the AWS command line ('aws', version 2) is not installed on this runner. $NOTHING_CHANGED"
  # An older command line knows no blue/green and refuses the file with a page of parameter names.
  aws ecs update-service --generate-cli-skeleton input 2> /dev/null | grep -q 'bakeTimeInMinutes' \
    || fail "the AWS command line on this runner is too old: it does not know blue/green changes. $NOTHING_CHANGED"
}

# What `cancelled` needs to know, kept outside the folder that `deploy` removes: it may be killed at any moment.
# The names of services and definitions only.
# Without RUNNER_TEMP, on somebody's own machine, it goes with the rest and there is no `cancelled`.
STATE="${RUNNER_TEMP:+$RUNNER_TEMP/ecs-release}"

if [ "$MODE" = 'cancelled' ]; then
  if [ -z "$STATE" ] || [ ! -f "$STATE/services" ]; then
    echo "The release was cancelled before it changed anything. $NOTHING_CHANGED"
    exit 0
  fi
  AWS_REGION="$(cat "$STATE/region")"
  ECS_CLUSTER="$(cat "$STATE/cluster")"
else
  check
  if deploy_is_dry_run; then
    echo "DRY RUN: nothing was asked and nothing was changed."
    exit 0
  fi
  need_aws
  if [ "$MODE" = 'check' ]; then
    exit 0
  fi
fi

# ---------------------------------------------------------------------------
# Asking Amazon
# ---------------------------------------------------------------------------

WORK="$(mktemp -d)" || exit 1
STATE="${STATE:-$WORK/state}"
RESTORE_TO_ZERO=''

# amazon <arguments>: one question or one order, with a limit in time. JSON on stdout.
amazon() {
  timeout 150 aws --region "$AWS_REGION" --output json --no-cli-pager \
    --cli-connect-timeout 10 --cli-read-timeout 120 "$@"
}

# restore_zero: the services that only ran for the check have zero copies again, however this ends.
restore_zero() {
  _rz_left=''
  for _rz_service in $RESTORE_TO_ZERO; do
    if amazon ecs update-service --cluster "$ECS_CLUSTER" --service "$_rz_service" --desired-count 0 > /dev/null; then
      echo "$_rz_service has zero copies again."
    else
      warn "$_rz_service ran for the check only and could not be set back to zero copies. Do it by hand."
      _rz_left="$_rz_left $_rz_service"
    fi
  done
  RESTORE_TO_ZERO=''
  [ ! -d "$STATE" ] || printf '%s' "$_rz_left" > "$STATE/zero"
}

finish() {
  _fi_status=$?
  trap - EXIT
  restore_zero
  rm -rf "$WORK"
  # After a cancelled run `cancelled` still has to read it.
  [ "$_fi_status" -eq 143 ] || rm -rf "$STATE"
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
  _ru_service="$1"
  amazon ecs describe-services --cluster "$ECS_CLUSTER" --services "$_ru_service" > "$WORK/$_ru_service.service" || return 1
  jq -r '.services[0].currentServiceRevisions // [] | .[].arn' "$WORK/$_ru_service.service" > "$WORK/$_ru_service.revisions"
  if [ ! -s "$WORK/$_ru_service.revisions" ]; then
    echo '[]'
    return 0
  fi
  # shellcheck disable=SC2046  # a list of ARNs, which hold no blank
  amazon ecs describe-service-revisions --service-revision-arns $(cat "$WORK/$_ru_service.revisions") > "$WORK/$_ru_service.described" || return 1
  jq -c --slurpfile service "$WORK/$_ru_service.service" '
    ($service[0].services[0].currentServiceRevisions | map({key: .arn, value: .}) | from_entries) as $current
    | [.serviceRevisions[]
       | {arn: .taskDefinition,
          definition: (.taskDefinition | split("/") | last),
          image: ([.containerImages[]? | (.image | split("@")[1]) // .imageDigest // empty] | unique | join(" ")),
          running: ($current[.serviceRevisionArn].runningTaskCount // 0),
          requested: ($current[.serviceRevisionArn].requestedTaskCount // 0)}
       | select(.running > 0 or .requested > 0)]' "$WORK/$_ru_service.described"
}

# definitions_of <file of running>: their names, for a person.
definitions_of() {
  _do_file="$1"
  jq -r 'map(.definition) | join(", ")' "$_do_file"
}

# how_to_go_back <service>: the exact command, or nothing when there is nothing to take back. No account number
# is in it: GitHub would print `***` in its place, and the command would be worth nothing.
how_to_go_back() {
  _hb_service="$1"
  _hb_name="--region $AWS_REGION --cluster $ECS_CLUSTER --service $_hb_service"
  amazon ecs list-service-deployments --cluster "$ECS_CLUSTER" --service "$_hb_service" --status PENDING IN_PROGRESS > "$WORK/$_hb_service.going" || return 1
  if [ "$(jq -r '.serviceDeployments | length' "$WORK/$_hb_service.going")" -gt 0 ]; then
    echo "aws ecs stop-service-deployment --region $AWS_REGION --stop-type ROLLBACK --service-deployment-arn \"\$(aws ecs list-service-deployments $_hb_name --status PENDING IN_PROGRESS --query 'serviceDeployments[0].serviceDeploymentArn' --output text)\""
  elif [ "$(definitions_of "$WORK/$_hb_service.after")" != "$(definitions_of "$STATE/$_hb_service.before")" ] \
    || [ "$(jq -r '.services[0].taskDefinition // "" | split("/") | last // ""' "$WORK/$_hb_service.service")" != "$(cat "$STATE/$_hb_service.was")" ]; then
    echo "aws ecs update-service $_hb_name --task-definition $(cat "$STATE/$_hb_service.was") --desired-count $(cat "$STATE/$_hb_service.copies")"
  fi
}

# report_cancelled: what runs after the release was cut off.
report_cancelled() {
  RESTORE_TO_ZERO="$(cat "$STATE/zero" 2> /dev/null)"
  restore_zero
  {
    echo "**The release was cancelled.** What Amazon was asked to do goes on there, and its own guard decides how it ends."
    if [ -s "$STATE/once" ]; then
      echo
      echo "The one-time task $(cat "$STATE/once") was started. It is not stopped, and the next release waits for it."
    fi
    echo
    echo "| Service | Before | Now | Changed by this release |"
    echo "|---|---|---|---|"
    # shellcheck disable=SC2013  # a list of names, separated by blanks or lines
    for service in $(cat "$STATE/services"); do
      _rc_now='could not be read'
      running "$service" > "$WORK/$service.after" && _rc_now="$(definitions_of "$WORK/$service.after")"
      _rc_changed='no'
      if grep -qxF "$service" "$STATE/changed" 2> /dev/null; then
        _rc_changed='yes'
        how_to_go_back "$service" >> "$WORK/commands" || echo "# $service could not be read: look at it at Amazon" >> "$WORK/commands"
      fi
      printf '| %s | %s | %s | %s |\n' "$service" "$(definitions_of "$STATE/$service.before")" "$_rc_now" "$_rc_changed"
    done
    if [ -s "$WORK/commands" ]; then
      echo
      echo "To go back, which nobody has ordered:"
      echo
      echo '```bash'
      cat "$WORK/commands"
      echo '```'
    fi
  } > "$WORK/summary"
  cat "$WORK/summary"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || cat "$WORK/summary" >> "$GITHUB_STEP_SUMMARY"
}

if [ "$MODE" = 'cancelled' ]; then
  report_cancelled
  exit 0
fi

rm -rf "$STATE"
mkdir -p "$STATE" || exit 1
printf '%s' "$AWS_REGION" > "$STATE/region"
printf '%s' "$ECS_CLUSTER" > "$STATE/cluster"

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
  cp "$WORK/$service.before" "$WORK/$service.copies" "$STATE/"
  # The one that runs; a service that runs none, or two, is asked which one it should run.
  jq -r --slurpfile service "$WORK/$service.service" \
    'if length == 1 then .[0].definition else $service[0].services[0].taskDefinition // "" | split("/") | last // "" end' \
    "$WORK/$service.before" > "$STATE/$service.was"
  echo "$service runs $(jq -r 'map(.definition) | join(", ") | if . == "" then "nothing" else . end' "$WORK/$service.before"), $(cat "$WORK/$service.copies") copies."
  # Amazon calls a service without copies stable at once, whatever the new version is worth.
  if [ "$(cat "$WORK/$service.copies")" -eq 0 ] && [ -z "$(wanted_copies "$service")" ] && ! deploy_is_truthy "$ECS_CHECK_STOPPED"; then
    fail "'$service' has zero copies, so a release would start nothing and prove nothing. Give the number of copies (ECS_DESIRED_COUNT), or have one started for the check only (ECS_CHECK_STOPPED). $NOTHING_CHANGED"
  fi
done
printf '%s' "$ECS_SERVICES" > "$STATE/services"

# ---------------------------------------------------------------------------
# The image
# ---------------------------------------------------------------------------

is_digest() {
  _id_text="$1"
  printf '%s' "$_id_text" | grep -Eqx 'sha256:[0-9a-f]{64}'
}

# check_version_of_image <store>: on a release tag, the image must be the one that was published under that
# very version. Otherwise a hand-typed or stale reference would put another version out under this one's name,
# with this one's definitions. The registry is the witness: its tag `<version>` has the same digest.
check_version_of_image() {
  _cv_repository="$1"
  [ "${GITHUB_REF_TYPE:-}" = 'tag' ] || return 0
  ! deploy_is_truthy "$ECS_ALLOW_OTHER_VERSION" || return 0
  # A `+` cannot stand in the tag of an image, and the delivery writes `-` there.
  _cv_version="$(printf '%s' "${GITHUB_REF_NAME:-}" | tr '+' '-')"
  _cv_name="${ECS_IMAGE%%@*}"
  case "${_cv_name##*/}" in
    *:*) _cv_name="${_cv_name%:*}" ;;
    *) ;;
  esac
  # A digest wins over a tag that stands beside it.
  case "$ECS_IMAGE" in
    *@*) _cv_given="${ECS_IMAGE##*@}" ;;
    "$_cv_name:$_cv_version" | "$_cv_name:${_cv_version#v}") return 0 ;;
    *) _cv_given="$(timeout 60 crane digest "$ECS_IMAGE" 2> /dev/null)" ;;
  esac
  for _cv_tag in "$_cv_version" "${_cv_version#v}"; do
    [ -z "$_cv_given" ] || [ "$(timeout 60 crane digest "$_cv_name:$_cv_tag" 2> /dev/null)" != "$_cv_given" ] || return 0
  done
  # The registry cannot be asked at all. That must not keep somebody from going back to an image that an
  # earlier release put into the store.
  if [ "${GITHUB_EVENT_NAME:-}" = 'workflow_dispatch' ] && is_digest "$_cv_given" \
    && ! timeout 60 crane digest "$_cv_name@$_cv_given" > /dev/null 2>&1 \
    && [ "$(timeout 60 crane digest "$_cv_repository@$_cv_given" 2> /dev/null)" = "$_cv_given" ]; then
    warn "the registry of the image does not answer, so nobody could confirm that it is version $_cv_version. It goes on, because the image was released before."
    return 0
  fi
  fail "the image is not the one published as version $_cv_version: '$_cv_name:${_cv_version#v}' is missing or has another digest. Give that version's image, or allow another one on purpose (allow_other_version). $NOTHING_CHANGED"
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
  mkdir -p "$WORK/docker" "$WORK/tools"
  install_crane "$WORK/tools" || fail "crane could not be installed. $NOTHING_CHANGED"
  PATH="$WORK/tools:$PATH"
  export PATH
  DOCKER_CONFIG="$WORK/docker"
  export DOCKER_CONFIG
  timeout 60 aws --region "$AWS_REGION" ecr get-login-password \
    | crane auth login "${_ci_store%%/*}" --username AWS --password-stdin > /dev/null \
    || fail "could not sign in to Amazon's image store. $NOTHING_CHANGED"

  if [ -n "${ECS_IMAGE_REGISTRY_PASSWORD:-}" ]; then
    case "${ECS_IMAGE%%/*}" in
      *.* | *:* | localhost) _ci_registry="${ECS_IMAGE%%/*}" ;;
      *) _ci_registry='index.docker.io' ;;
    esac
    printf '%s' "$ECS_IMAGE_REGISTRY_PASSWORD" \
      | crane auth login "$_ci_registry" --username "${ECS_IMAGE_REGISTRY_USERNAME:-}" --password-stdin > /dev/null \
      || fail "could not store the credentials for '$_ci_registry'. $NOTHING_CHANGED"
  fi
  check_version_of_image "$_ci_store"

  # Going back must not depend on the registry the image came from.
  DIGEST="${ECS_IMAGE##*@}"
  if [ -z "$ECS_PLATFORM" ] && is_digest "$DIGEST" \
    && [ "$(timeout 60 crane digest "$_ci_store@$DIGEST" 2> /dev/null)" = "$DIGEST" ]; then
    echo "The image $DIGEST is in Amazon's store already."
  else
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
if going_back; then
  DIGEST=''
else
  copy_image
fi

# ---------------------------------------------------------------------------
# The definitions. Amazon gives each one a new revision, which is how this release knows its own.
# ---------------------------------------------------------------------------

# register <name>: leaves the ARN of the new revision in $WORK/<name>.arn.
register() {
  _re_name="$1"
  jq --arg image "$IMAGE" '(.containerDefinitions[] | select(.image == "<IMAGE>") | .image) = $image' \
    "$ECS_DIRECTORY/$_re_name/task-definition.json" > "$WORK/$_re_name.definition"
  amazon ecs register-task-definition --cli-input-json "file://$WORK/$_re_name.definition" \
    | jq -r '.taskDefinition.taskDefinitionArn // empty' > "$WORK/$_re_name.arn"
  [ -s "$WORK/$_re_name.arn" ] || return 1
  echo "Registered $(without_account "$(cat "$WORK/$_re_name.arn")") for $_re_name."
}

# ---------------------------------------------------------------------------
# The task that runs once
# ---------------------------------------------------------------------------

# show_log <task id>: where the log of the one-time task is, and the log itself only when asked for. Its lines
# are not commands for GitHub.
show_log() {
  _sl_task="$1"
  _sl_container="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .name' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  _sl_group="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .logConfiguration | select(.logDriver == "awslogs") | .options["awslogs-group"] // empty' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  _sl_prefix="$(jq -r 'first(.containerDefinitions[] | select(.image == "<IMAGE>")) | .logConfiguration.options["awslogs-stream-prefix"] // empty' "$ECS_DIRECTORY/$ECS_RUN_ONCE/task-definition.json")"
  if [ -z "$_sl_group" ] || [ -z "$_sl_prefix" ]; then
    echo "The log of '$ECS_RUN_ONCE' cannot be named: its container names no awslogs-group and awslogs-stream-prefix."
    return 0
  fi
  if ! deploy_is_truthy "$ECS_SHOW_LOG"; then
    echo "The log of '$ECS_RUN_ONCE' is not shown here. To read it at Amazon:"
    echo "  aws logs tail '$_sl_group' --region $AWS_REGION --since 1d --log-stream-names '$_sl_prefix/$_sl_container/$_sl_task'"
    return 0
  fi
  if ! amazon logs get-log-events --log-group-name "$_sl_group" --start-from-head --limit 2000 \
    --log-stream-name "$_sl_prefix/$_sl_container/$_sl_task" > "$WORK/log" 2> /dev/null; then
    echo "The log of '$ECS_RUN_ONCE' could not be read ($_sl_group, $_sl_prefix/$_sl_container/$_sl_task)."
    return 0
  fi
  _sl_stop="log-$_sl_task"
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
  printf '%s' "$ECS_RUN_ONCE (${_ro_task##*/})" > "$STATE/once"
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
    0)
      rm -f "$STATE/once"
      echo "$ECS_RUN_ONCE ended with exit code 0."
      ;;
    *none* | '') fail "'$ECS_RUN_ONCE' never ran: it has no exit code ($_ro_reason). $NOTHING_CHANGED" ;;
    *) fail "'$ECS_RUN_ONCE' failed with exit code $_ro_codes ($_ro_reason). $NOTHING_CHANGED" ;;
  esac
}
if [ -n "$ECS_RUN_ONCE" ]; then
  register "$ECS_RUN_ONCE" || fail "Amazon did not take the definition of '$ECS_RUN_ONCE'. $NOTHING_CHANGED"
  run_once
fi
for name in $ECS_SERVICES; do
  # Going back registers nothing: change() names the definition that Amazon has.
  going_back && break
  register "$name" \
    || fail "Amazon did not take the definition of '$name'. ${ECS_RUN_ONCE:+The one-time task has done its work already. }$NOTHING_CHANGED"
done

# ---------------------------------------------------------------------------
# The change. Each service has a state in $WORK/<service>.state:
#   changing   Amazon is at work
#   released   Amazon calls this very change successful
#   failed     it does not, or it went back; the reason is in $WORK/<service>.reason
# ---------------------------------------------------------------------------

state() {
  _sa_service="$1"
  cat "$WORK/$_sa_service.state"
}

# settle <service> <state> [reason]
settle() {
  _se_service="$1"
  _se_state="$2"
  _se_reason="${3:-}"
  printf '%s' "$_se_state" > "$WORK/$_se_service.state"
  printf '%s' "$_se_reason" > "$WORK/$_se_service.reason"
  echo "$_se_service: $_se_state${_se_reason:+ ($_se_reason)}"
}

# take_older <service>: leaves the ARN of the definition to go back to, as register() does for a new one. Fails
# when there is nothing to order, and has settled the service then.
take_older() {
  _to_service="$1"
  _to_older="$(printf '%s' "$ECS_BEFORE" | jq -r --arg service "$_to_service" '.[$service] | if length == 1 then .[0].definition else empty end')"
  if [ -z "$_to_older" ]; then
    settle "$_to_service" failed 'before the release it ran no version, or two, so there is none to go back to'
    return 1
  fi
  # The output has no account number, so the rest of the name comes from the service itself.
  _to_arn="$(jq -r '.services[0].taskDefinition // empty' "$WORK/$_to_service.found")"
  printf '%s' "${_to_arn%/*}/$_to_older" > "$WORK/$_to_service.arn"
  if ! amazon ecs list-service-deployments --cluster "$ECS_CLUSTER" --service "$_to_service" --max-results 100 > "$WORK/$_to_service.known"; then
    settle "$_to_service" failed 'Amazon did not say which changes it had before'
    return 1
  fi
  if jq -e --arg arn "${_to_arn%/*}/$_to_older" 'length == 1 and .[0].arn == $arn' "$WORK/$_to_service.before" > /dev/null \
    && jq -e 'all(.serviceDeployments[]?; .status != "PENDING" and .status != "IN_PROGRESS")' "$WORK/$_to_service.known" > /dev/null; then
    echo "$_to_service runs $_to_older already."
    settle "$_to_service" released
    return 1
  fi
}

# change <service>: orders the change. Nothing is forced.
change() {
  _cg_service="$1"
  if going_back; then
    take_older "$_cg_service" || return 0
  fi
  set -- --cluster "$ECS_CLUSTER" --service "$_cg_service" --task-definition "$(cat "$WORK/$_cg_service.arn")"
  if ! going_back && [ -f "$ECS_DIRECTORY/$_cg_service/service.json" ]; then
    jq -c '.deploymentConfiguration' "$ECS_DIRECTORY/$_cg_service/service.json" > "$WORK/$_cg_service.way"
    set -- "$@" --deployment-configuration "file://$WORK/$_cg_service.way"
  fi
  _cg_copies="$(wanted_copies "$_cg_service")"
  if [ -n "$_cg_copies" ]; then
    set -- "$@" --desired-count "$_cg_copies"
  elif [ "$(cat "$WORK/$_cg_service.copies")" -eq 0 ]; then
    set -- "$@" --desired-count 1
    RESTORE_TO_ZERO="$RESTORE_TO_ZERO $_cg_service"
    printf '%s' "$RESTORE_TO_ZERO" > "$STATE/zero"
  fi
  # Before the order: a run that is cut off in the middle of it may have given it.
  echo "$_cg_service" >> "$STATE/changed"
  if ! amazon ecs update-service "$@" > "$WORK/$_cg_service.update"; then
    settle "$_cg_service" failed 'Amazon refused the change'
  else
    settle "$_cg_service" changing
  fi
}

# find_change <service>: the ARN of OUR change, in $WORK/<service>.change. Amazon lists the changes by the
# revision of the service they lead to, and only ours leads to the definition registered above. An older
# definition was the aim of an older change too, so going back leaves out the changes it found.
find_change() {
  _fc_service="$1"
  [ -s "$WORK/$_fc_service.change" ] && return 0
  amazon ecs list-service-deployments --cluster "$ECS_CLUSTER" --service "$_fc_service" --max-results 10 > "$WORK/$_fc_service.listed" || return 1
  [ -f "$WORK/$_fc_service.known" ] || echo '{}' > "$WORK/$_fc_service.known"
  jq --slurpfile known "$WORK/$_fc_service.known" '[$known[0].serviceDeployments[]?.serviceDeploymentArn] as $old
    | {serviceDeployments: [.serviceDeployments[]? | select(.serviceDeploymentArn as $arn | $old | index($arn) == null)]}' \
    "$WORK/$_fc_service.listed" > "$WORK/$_fc_service.changes"
  _fc_revisions="$(jq -r '[.serviceDeployments[]?.targetServiceRevisionArn // empty] | unique | .[]' "$WORK/$_fc_service.changes")"
  [ -n "$_fc_revisions" ] || return 1
  # shellcheck disable=SC2086  # a list of ARNs, which hold no blank
  amazon ecs describe-service-revisions --service-revision-arns $_fc_revisions > "$WORK/$_fc_service.targets" || return 1
  jq -r --arg arn "$(cat "$WORK/$_fc_service.arn")" --slurpfile targets "$WORK/$_fc_service.targets" '
    [$targets[0].serviceRevisions[] | select(.taskDefinition == $arn) | .serviceRevisionArn] as $ours
    | first(.serviceDeployments[] | select(.targetServiceRevisionArn as $target | $ours | index($target) != null)) | .serviceDeploymentArn // empty' \
    "$WORK/$_fc_service.changes" > "$WORK/$_fc_service.change"
  [ -s "$WORK/$_fc_service.change" ]
}

# look <service>: reads how our change goes, and settles it when Amazon says that it ended.
look() {
  _lo_service="$1"
  find_change "$_lo_service" || return 0
  amazon ecs describe-service-deployments --service-deployment-arns "$(cat "$WORK/$_lo_service.change")" > "$WORK/$_lo_service.progress" || return 0
  _lo_status="$(jq -r '.serviceDeployments[0].status // empty' "$WORK/$_lo_service.progress")"
  case "$_lo_status" in
    SUCCESSFUL) settle "$_lo_service" released ;;
    STOPPED | ROLLBACK_SUCCESSFUL | ROLLBACK_FAILED)
      settle "$_lo_service" failed "$_lo_status: $(jq -r '.serviceDeployments[0] | .statusReason // .rollback.reason // "Amazon gives no reason"' "$WORK/$_lo_service.progress")"
      ;;
    *) ;;
  esac
}

# order_back <service> <why>: asks Amazon to end our change by going back.
order_back() {
  _ob_service="$1"
  _gb_reason="$2"
  if going_back; then
    # Back from going back is the version that was taken away.
    settle "$_ob_service" failed "$_gb_reason; this was the way back, so nothing else is ordered"
    return 0
  fi
  echo "$_ob_service: going back: $_gb_reason"
  if ! find_change "$_ob_service" \
    || ! amazon ecs stop-service-deployment --stop-type ROLLBACK --service-deployment-arn "$(cat "$WORK/$_ob_service.change")" > /dev/null; then
    settle "$_ob_service" failed "$_gb_reason; Amazon did not take the order to go back"
  fi
}

# await_back <service> <why>: waits until Amazon went back, never past the time that all going back may take.
await_back() {
  _ab_service="$1"
  [ "$(state "$_ab_service")" = "$_changing" ] || return 0
  _gb_reason="$2"
  _gb_end=$(($(now) + ECS_ROLLBACK_TIMEOUT))
  [ "$_gb_end" -le "$BACK_END" ] || _gb_end="$BACK_END"
  while [ "$(state "$_ab_service")" = "$_changing" ] && [ "$(now)" -lt "$_gb_end" ]; do
    sleep "$ECS_POLL_SECONDS"
    look "$_ab_service"
  done
  if [ "$(state "$_ab_service")" = "$_changing" ]; then
    _gb_reason="$_gb_reason; Amazon is still going back"
  fi
  settle "$_ab_service" failed "$_gb_reason"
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
    if [ "$(state "$ECS_ADDRESS_SERVICE")" = "$_changing" ]; then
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
if [ -n "$ECS_ADDRESS_FUNCTION$ECS_CHECK_URL" ] && [ "$(state "$ECS_ADDRESS_SERVICE")" = "$_changing" ]; then
  ADDRESS='waiting'
fi
CHANGE_END=$(($(now) + ECS_SERVICE_TIMEOUT))
BACK_END=$((CHANGE_END + ECS_ADDRESS_TIMEOUT + ECS_ROLLBACK_TIMEOUT))
while :; do
  CHANGING=''
  for service in $ECS_SERVICES; do
    [ "$(state "$service")" != "$_changing" ] || look "$service"
    [ "$(state "$service")" != "$_changing" ] || CHANGING="$CHANGING $service"
  done
  case "$ADDRESS" in
    waiting | moved)
      if [ "$(state "$ECS_ADDRESS_SERVICE")" = 'failed' ]; then
        ADDRESS='given up'
      else
        check_address
      fi
      ;;
    *) ;;
  esac
  if [ "$ADDRESS" = 'bad' ]; then
    if [ "$(state "$ECS_ADDRESS_SERVICE")" = "$_changing" ]; then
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
  _ro_service="$1"
  running "$_ro_service" > "$WORK/$_ro_service.after" || return 1
  jq -e --arg arn "$(cat "$WORK/$_ro_service.arn")" \
    'length == 1 and .[0].arn == $arn and .[0].running > 0 and .[0].running >= .[0].requested' "$WORK/$_ro_service.after" > /dev/null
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

# Last, and only after a good release. A release that failed must not leave its version as the newest one.
NOT_TAKEN=''
if [ -z "$FAILED" ]; then
  for name in $ECS_DEFINITIONS; do
    register "$name" || NOT_TAKEN="$NOT_TAKEN $name"
  done
elif [ -n "$ECS_DEFINITIONS" ]; then
  echo "Not registered, because a service was not released: $(printf '%s' "$ECS_DEFINITIONS" | tr -s '[:space:]' ' ')."
fi

# by_service <suffix>: {service: [{definition, image}]}
by_service() {
  _bs_state="$1"
  for _bs_service in $ECS_SERVICES; do
    jq -c --arg service "$_bs_service" '{($service): map({definition, image})}' "$WORK/$_bs_service.$_bs_state"
  done | jq -sc 'add // {}'
}
BEFORE="$(by_service before)"
AFTER="$(by_service after)"
DEFINITIONS="$(for name in $ECS_SERVICES $ECS_RUN_ONCE $ECS_DEFINITIONS; do
  [ -s "$WORK/$name.arn" ] || continue
  jq -nc --arg name "$name" --arg definition "$(without_account "$(cat "$WORK/$name.arn")")" '{($name): $definition}'
done | jq -sc 'add // {}')"

jq -n --arg environment "${DEPLOY_ENVIRONMENT:-production}" --arg image "$DIGEST" --arg failed "$FAILED$NOT_TAKEN" \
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
  ! going_back || fail "these did not go back:$FAILED. The table above says which version each service runs."
  fail "not released:$FAILED. The table above says which version each service runs. To go back with all of them, run this step with the image and the files of the older version."
fi
[ -z "$NOT_TAKEN" ] \
  || fail "the services run the new version, but Amazon did not take the definition of:$NOT_TAKEN. Whoever starts one of these still gets the version before."
if going_back; then
  echo "Every service runs the version from before."
else
  echo "Released $DIGEST."
fi
