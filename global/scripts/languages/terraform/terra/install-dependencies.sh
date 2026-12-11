#!/usr/bin/env sh

# Run `terra install`, and when it fails, install the pinned, checksum-verified
# Terragrunt and run it once more.
#
# `terra install` resolves Terragrunt's newest release on api.github.com, which
# allows an unauthenticated address 60 requests an hour. GitHub Actions passes
# the job's token; GitLab CI and Azure DevOps have none, and runners that share
# an address spend the limit between them. terra retries the lookup and, when it
# still fails, keeps a Terragrunt that is already installed, but a fresh hosted
# agent has none, so terra stops with "Could not find the latest Terragrunt
# version to install" (see KI-06 in `.docs/known-issues.md`).
#
# The pinned Terragrunt comes from the release DOWNLOAD url, which is not rate
# limited, into `$HOME/.local/bin`, where terra installs it itself. The second
# `terra install` then finds it and keeps it.
#
# Only a failed `terra install` reaches the fallback, on purpose. Installed
# BEFORE `terra install`, the pinned Terragrunt would be an older installed
# version on every run, and terra skips that update in a non-interactive session
# unless `TERRA_ASSUME_YES` is set: every run would keep the pin, not only the
# rate-limited ones. This way a run whose lookup answers is exactly what it was.
#
# The fallback never fails the step on its own: a failed download, checksum or
# unsupported architecture only warns, and the second `terra install` decides
# the exit status, as the first one did before.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi

mkdir -p "$HOME/.local/bin"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) PATH="$HOME/.local/bin:$PATH" && export PATH ;;
esac

# install_pinned_terragrunt: in a subshell, so a helper that cannot be sourced,
# or any other failure, ends the fallback and never this script.
install_pinned_terragrunt() (
  . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh" || exit 1
  . "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh" || exit 1

  if terragrunt -v > /dev/null 2>&1; then
    echo "Terragrunt is already installed; keeping it."
    exit 0
  fi

  case "$(uname -m)" in
    x86_64)        _tg_arch="amd64"; _tg_digest_arch="AMD64" ;;
    aarch64|arm64) _tg_arch="arm64"; _tg_digest_arch="ARM64" ;;
    *)
      echo "unsupported architecture for Terragrunt: $(uname -m)" >&2
      exit 1
      ;;
  esac
  _tg_sha256=$(pinned_digest TERRAGRUNT "$_tg_digest_arch") || exit 1

  # Staged in a directory of this run's own beside the destination and renamed
  # into place, as `install.sh` does for terra: jobs sharing a `$HOME` never see
  # a file still being written.
  _tg_work=$(mktemp -d "$HOME/.local/bin/.terragrunt.XXXXXX") || exit 1
  trap 'rm -rf "$_tg_work"' EXIT

  echo "Installing the pinned Terragrunt $TERRAGRUNT_VERSION (linux/$_tg_arch)..."
  download_verified \
    "https://github.com/gruntwork-io/terragrunt/releases/download/v${TERRAGRUNT_VERSION}/terragrunt_linux_${_tg_arch}" \
    "$_tg_work/terragrunt" \
    "$_tg_sha256" || exit 1
  chmod 755 "$_tg_work/terragrunt" || exit 1
  mv -f "$_tg_work/terragrunt" "$HOME/.local/bin/terragrunt" || exit 1
  terragrunt -v > /dev/null 2>&1
)

if terra install; then
  exit 0
fi

echo "WARNING: \`terra install\` failed. Installing the pinned Terragrunt and running it once more." >&2
if ! install_pinned_terragrunt; then
  echo "WARNING: could not install the pinned Terragrunt; running \`terra install\` once more as it is." >&2
fi
terra install
