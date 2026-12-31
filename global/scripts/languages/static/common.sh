#!/usr/bin/env sh
# shellcheck shell=sh
#
# What the checks of a site made of plain files share. SOURCED, never executed.
#
# Such a site has no `package.json`, so its tools are installed outside it, at the versions
# `pinned-versions.sh` names, and nothing is ever written beside its pages.

if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"

STATIC_SITE_DIRECTORY="${STATIC_SITE_DIRECTORY:-public}"
export STATIC_SITE_DIRECTORY

# static_require_site: stop when the folder is not there. A function, because a project may create
# the folder in its prepare command.
static_require_site() {
  [ -d "$STATIC_SITE_DIRECTORY" ] && return 0
  echo "ERROR: the site's folder '$STATIC_SITE_DIRECTORY' does not exist; name it in STATIC_SITE_DIRECTORY." >&2
  exit 1
}

# static_install [npm option]... <npm spec>...
#
# Install the packages in a folder of their own and leave its path in STATIC_TOOLS. The folder is
# named after the arguments, so a machine that keeps its disk installs each set once. It is filled
# beside its final place and renamed, so two jobs at once never run a half-installed tool.
# Dependency lifecycle scripts never run.
static_install() {
  _si_parent="${XDG_CACHE_HOME:-$HOME/.cache}/pipelines/static"
  _si_key="$(printf '%s ' "$@" | cksum | tr -d ' ')"
  STATIC_TOOLS="$_si_parent/$_si_key"
  [ -d "$STATIC_TOOLS/node_modules" ] && return 0

  mkdir -p "$_si_parent"
  _si_work="$(mktemp -d "$_si_parent/.install.XXXXXX")" || return 1
  echo "Installing $*..."
  if ! npm install --prefix "$_si_work" --ignore-scripts --no-audit --no-fund --loglevel=error "$@"; then
    rm -rf "$_si_work"
    echo "ERROR: could not install $*." >&2
    return 1
  fi
  # The browser's container reads it as another user.
  chmod -R a+rX "$_si_work"
  # Another job may have finished first; its copy is the same, and this rename fails. A plain `mv`
  # would put this copy inside that one, and macOS has no `mv -T`, which refuses to.
  if ! node -e 'require("fs").renameSync(process.argv[1], process.argv[2])' "$_si_work" "$STATIC_TOOLS" 2> /dev/null; then
    rm -rf "$_si_work"
  fi
  [ -d "$STATIC_TOOLS/node_modules" ] && return 0
  echo "ERROR: could not put $* in '$STATIC_TOOLS'." >&2
  return 1
}
