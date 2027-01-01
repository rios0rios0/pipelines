#!/usr/bin/env sh

# Sourced, never executed. It gives the deployment scripts `crane`, which copies an image from
# one registry to another with no Docker daemon. The caller sources `cleanup.sh` (which puts
# `$HOME/.local/bin` on PATH), `pinned-versions.sh` and `verify-download.sh` first.

# install_crane
#
# The pinned version, whose release archive must match the digest committed in
# `pinned-versions.sh` before anything is unpacked. Only `crane` is taken from the archive, which
# also carries `gcrane` and `krane`. The archive lands in a private directory rather than at a fixed
# name under /tmp, so two deploys on one self-hosted host cannot swap each other's download.
install_crane() {
  command -v crane > /dev/null 2>&1 && return 0
  echo "Downloading crane..."

  ARCH=$(uname -m)
  case "$ARCH" in
    x86_64)        CRANE_ARCH="x86_64"; CRANE_DIGEST_ARCH="X86_64" ;;
    aarch64|arm64) CRANE_ARCH="arm64";  CRANE_DIGEST_ARCH="ARM64" ;;
    *)
      echo "Unsupported architecture: $ARCH" >&2
      return 1
      ;;
  esac

  CRANE_SHA256=$(pinned_digest CRANE "$CRANE_DIGEST_ARCH") || return 1

  CRANE_DOWNLOAD_DIR=$(mktemp -d) || return 1
  echo "Installing crane v$CRANE_VERSION (Linux/$CRANE_ARCH)..."
  if ! download_verified \
    "https://github.com/google/go-containerregistry/releases/download/v${CRANE_VERSION}/go-containerregistry_Linux_${CRANE_ARCH}.tar.gz" \
    "$CRANE_DOWNLOAD_DIR/crane.tar.gz" \
    "$CRANE_SHA256"; then
    rm -rf "$CRANE_DOWNLOAD_DIR"
    return 1
  fi
  if ! tar -xzf "$CRANE_DOWNLOAD_DIR/crane.tar.gz" -C "$CRANE_DOWNLOAD_DIR" crane; then
    echo "ERROR: failed to extract crane from its release archive (corrupt download or no space left)." >&2
    rm -rf "$CRANE_DOWNLOAD_DIR"
    return 1
  fi
  chmod +x "$CRANE_DOWNLOAD_DIR/crane"
  mv "$CRANE_DOWNLOAD_DIR/crane" "$HOME/.local/bin/crane"
  rm -rf "$CRANE_DOWNLOAD_DIR"

  if ! command -v crane > /dev/null 2>&1; then
    echo "ERROR: crane installation did not produce a runnable 'crane' binary." >&2
    return 1
  fi
}
