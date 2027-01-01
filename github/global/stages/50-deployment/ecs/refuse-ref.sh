#!/bin/sh
# Ends the release unless this run stands on the default branch or on a release tag, and was started by a
# push or by hand.
#
# The job can sign in to Amazon and change production, and it takes its files from the checkout that comes
# next. So it must never stand on code that nobody merged. The `if:` of a workflow can be written wrongly or
# left out; this stands in the action itself, before the checkout, whoever calls it.
#
#   pull_request (a fork's too)     refused: the code of the request
#   pull_request_target, workflow_run, issue_comment, ...
#                                   refused: they stand on the default branch, but somebody from outside
#                                   can start them and choose what the caller hands on
#   push, workflow_dispatch         the default branch or a release tag only, no other branch
#
# GitHub sets GITHUB_EVENT_NAME and GITHUB_REF, and a workflow cannot overwrite them.
set -eu

refuse() {
  echo "::error::$1 Nothing was checked out and nobody was asked." >&2
  exit 1
}

case "${GITHUB_EVENT_NAME:-}" in
  push | workflow_dispatch) ;;
  *) refuse "A release is started by a push or by hand, not by '${GITHUB_EVENT_NAME:-}'." ;;
esac

if [ -n "${DEFAULT_BRANCH:-}" ] && [ "${GITHUB_REF:-}" = "refs/heads/$DEFAULT_BRANCH" ]; then
  exit 0
fi
# The whole text must match: `grep` alone would accept one good line of several.
if [ "$(printf '%s\n' "${GITHUB_REF:-}" | wc -l)" -eq 1 ] \
  && printf '%s\n' "${GITHUB_REF:-}" | grep -Eqx 'refs/tags/v?[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.+-]+)?'; then
  exit 0
fi
refuse "Only the default branch ('${DEFAULT_BRANCH:-unknown}') or a release tag (1.2.3) is released, not '${GITHUB_REF:-}'."
