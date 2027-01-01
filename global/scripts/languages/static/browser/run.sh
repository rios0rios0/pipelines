#!/usr/bin/env sh

# Check a static site in a real browser: `check.mjs` says what is checked.
#
# The browser comes from the pinned Playwright image through Docker, so a runner needs Docker
# and Node, and no browser, no system library and no root. Set STATIC_BROWSER to a Chromium
# executable to use that one instead, without Docker.
#
# Variables, all optional:
#   STATIC_SITE_DIRECTORY     the folder that is published (default `public`)
#   STATIC_SITE_URL           a deployed address to check; empty serves the folder here
#   STATIC_PRODUCTION_URL     the site's public address
#   STATIC_NOINDEX_ADDRESSES  the addresses that must tell search engines to stay out, separated by
#                             spaces or lines; every other checked address must let them in
#   STATIC_ALLOWED_COOKIES    names of the cookies a deployed address may set
#   STATIC_LIGHTHOUSE_FLOORS  see `lighthouse.mjs`
#   STATIC_REDIRECT_ADDRESSES addresses that must redirect to the public one, path and query kept
#   STATIC_COMPARE_CACHE      `false` leaves `Cache-Control` out of the comparison with `_headers`
#   STATIC_VERSION_FILE, STATIC_COMMIT   the file and the commit that prove which version answers
#   STATIC_USER_AGENT         the browser's name for a deployed address
#   STATIC_HEADERS            `Name: value` lines sent to the deployed address only; may be secret

. "$(dirname "$(realpath "$0")")/../common.sh"
TOOL_NAME="static-site" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
static_require_site

# GitHub hides a secret only as it was given, here the whole `Name: value` line. Each value alone is
# registered too, on stdout, before anything can print it.
if [ "${GITHUB_ACTIONS:-}" = 'true' ]; then
  printf '%s\n' "${STATIC_HEADERS:-}" \
    | sed -n -e 's/%/%25/g' -e 's/^[^:]*:[[:space:]]*\(.*[^[:space:]]\)[[:space:]]*$/::add-mask::\1/p'
fi

here="$SCRIPTS_DIR/global/scripts/languages/static/browser"

# The tools run where the browser does, and the local server has a part made for one platform. npm
# takes this machine's, so it is told the container's: on a Mac that server would not start.
set --
if [ -z "${STATIC_BROWSER:-}" ]; then
  if ! command -v docker > /dev/null 2>&1; then
    echo "ERROR: Docker is needed to run the browser; or set STATIC_BROWSER to a Chromium executable." >&2
    exit 1
  fi
  image="$(sed -n 's/^FROM //p' "$here/Dockerfile")"
  cpu="$(docker run --rm "$image" node -p process.arch)" || exit 1
  set -- --os=linux --libc=glibc "--cpu=$cpu"
fi

# Lighthouse only measures the folder. The local server serves it, and is what a deployed address
# is compared with.
[ -n "${STATIC_SITE_URL:-}" ] || set -- "$@" "$LIGHTHOUSE_SPEC"
static_install "$@" "$PLAYWRIGHT_SPEC" "$AXE_CORE_SPEC" "$WRANGLER_CLI_SPEC" || exit 1

site="$(realpath "$STATIC_SITE_DIRECTORY")"
report="$(realpath "$REPORT_PATH")"

# The check runs in the background and is waited for, because a shell answers a signal only after the
# command in front of it has ended: a cancelled job would be killed first and clean nothing.
work=''
container=''
check=''
finish() {
  [ -z "$check" ] || kill "$check" 2> /dev/null
  [ -z "$container" ] || docker rm --force "$container" > /dev/null 2>&1
  [ -z "$work" ] || rm -rf "$work"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP

if [ -n "${STATIC_BROWSER:-}" ]; then
  STATIC_SITE_DIRECTORY="$site" STATIC_REPORT="$report" STATIC_TOOLS="$STATIC_TOOLS" \
    node "$here/check.mjs" &
  check=$!
  wait "$check"
  code=$?
  check=''
  exit "$code"
fi

# The files are copied in and the report is copied out, never mounted: a Docker daemon does not always
# see the folders of the job (one that runs as another user, or with a `/tmp` of its own), and what is
# copied out belongs to whoever runs this.
work="$(mktemp -d)" || exit 1
mkdir -p "$work/work/report"
cp -R "$here" "$work/work/check"
cp -R "$site" "$work/work/site"
# The browser runs as the image's own user, who must read the first two and write the last.
chmod -R a+rX "$work/work"
chmod a+rwx "$work/work/report"

# Every variable is passed by name: `ps` shows a command line to every user of the machine, and
# STATIC_HEADERS may hold a key.
export STATIC_SITE_URL STATIC_PRODUCTION_URL STATIC_NOINDEX_ADDRESSES STATIC_ALLOWED_COOKIES \
  STATIC_LIGHTHOUSE_FLOORS STATIC_VERSION_FILE STATIC_COMMIT STATIC_USER_AGENT STATIC_HEADERS \
  STATIC_REDIRECT_ADDRESSES STATIC_COMPARE_CACHE

container="$(docker create --init --shm-size=1gb --user pwuser \
  --env HOME=/tmp \
  --env STATIC_SITE_DIRECTORY=/work/site \
  --env STATIC_REPORT=/work/report \
  --env STATIC_TOOLS=/work/tools \
  --env STATIC_SITE_URL \
  --env STATIC_PRODUCTION_URL \
  --env STATIC_NOINDEX_ADDRESSES \
  --env STATIC_ALLOWED_COOKIES \
  --env STATIC_LIGHTHOUSE_FLOORS \
  --env STATIC_VERSION_FILE \
  --env STATIC_COMMIT \
  --env STATIC_USER_AGENT \
  --env STATIC_REDIRECT_ADDRESSES \
  --env STATIC_COMPARE_CACHE \
  --env STATIC_HEADERS \
  "$image" node /work/check/check.mjs)" || exit 1
docker cp --quiet "$work/work" "$container:/" || exit 1
docker cp --quiet "$STATIC_TOOLS" "$container:/work/tools" || exit 1

docker start --attach "$container" &
check=$!
wait "$check"
code=$?
check=''
docker cp --quiet "$container:/work/report/." "$report" || exit 1
exit "$code"
