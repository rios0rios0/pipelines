#!/usr/bin/env sh
#
# Prints the key code scanning files this run's CodeQL alerts under: the caller's workflow and the
# job that analyses. Both sides use it, the job that analyses and the job that uploads, so an alert
# stays the same alert whichever of them names it.
#
# The analysis needs it too, although it uploads nothing: without CODEQL_ACTION_ANALYSIS_KEY the
# CodeQL action asks GitHub for its own workflow run. In a private repository that takes
# `actions: read`, which the job that compiles the project does not have, and the refusal fails the
# analysis. Asking for the right instead would stop every caller that does not grant it.

set -eu

workflow="${GITHUB_WORKFLOW_REF#"$GITHUB_REPOSITORY/"}"
printf '%s\n' "${workflow%%@*}:security-sast_codeql"
