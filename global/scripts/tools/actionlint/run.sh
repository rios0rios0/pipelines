#!/usr/bin/env sh

# Check the GitHub Actions workflow files of a project with actionlint: syntax, expressions, job
# dependencies, the inputs of the actions they use. ShellCheck and pyflakes are left out of it on
# purpose: actionlint would run whatever copy the machine has, so the same file could pass on one
# machine and fail on another.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
TOOL_NAME="actionlint" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"

report="$REPORT_PATH/actionlint.json"

if [ -z "$(find .github/workflows -type f \( -name '*.yaml' -o -name '*.yml' \) -print -quit 2> /dev/null)" ]; then
  echo "No workflow files found, skipping actionlint."
  echo '[]' > "$report"
  exit 0
fi

actionlint_matches_pin() {
  [ "$(actionlint --version 2> /dev/null | head -n 1 | sed 's/^v//')" = "$ACTIONLINT_VERSION" ]
}

if ! command -v actionlint > /dev/null 2>&1 || ! actionlint_matches_pin; then
  case "$(uname -s)/$(uname -m)" in
    Linux/x86_64)                ARCH="amd64"; DIGEST_ARCH="AMD64" ;;
    Linux/aarch64 | Linux/arm64) ARCH="arm64"; DIGEST_ARCH="ARM64" ;;
    *)
      echo "ERROR: no actionlint digest is pinned for $(uname -s)/$(uname -m)." >&2
      exit 1
      ;;
  esac
  ACTIONLINT_SHA256=$(pinned_digest ACTIONLINT "$DIGEST_ARCH") || exit 1

  work=$(mktemp -d "$HOME/.local/bin/.actionlint.XXXXXX") || exit 1
  trap 'rm -rf "$work"' EXIT
  echo "Installing actionlint v$ACTIONLINT_VERSION (linux/$ARCH)..."
  download_verified \
    "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_$ARCH.tar.gz" \
    "$work/actionlint.tar.gz" "$ACTIONLINT_SHA256" || exit 1
  tar -xzf "$work/actionlint.tar.gz" -C "$work" actionlint || exit 1
  mv "$work/actionlint" "$HOME/.local/bin/actionlint"
fi

echo "Checking the workflow files (actionlint v$ACTIONLINT_VERSION)..."
actionlint -shellcheck= -pyflakes= -format '{{json .}}' > "$report"
actionlint -shellcheck= -pyflakes= || exit 1
echo "The workflow files are valid."
