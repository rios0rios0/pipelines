#!/usr/bin/env sh

# Sourced, never executed. It gives a deployment script a tool from a release archive, in a folder the
# caller made for this run and deletes afterwards. Nothing looks for the tool on the runner first: a tool
# that handles a deployment's key must be the one that was checked. The caller sources
# `pinned-versions.sh` and `verify-download.sh` first.

# unpack_release_tool <name> <folder>
#
# Takes only <name> from <folder>/<name>.tar.gz, which `download_verified` has already compared with its
# digest, and deletes the archive.
unpack_release_tool() {
  _ur_tool="$1"
  _ur_folder="$2"
  if ! tar -xzf "$_ur_folder/$_ur_tool.tar.gz" -C "$_ur_folder" "$_ur_tool" || [ ! -f "$_ur_folder/$_ur_tool" ]; then
    echo "ERROR: failed to extract '$_ur_tool' from its release archive (corrupt download or no space left)." >&2
    return 1
  fi
  rm -f "$_ur_folder/$_ur_tool.tar.gz"
  chmod +x "$_ur_folder/$_ur_tool"
}

# install_crane <folder>
#
# The pinned `crane`, which copies an image from one registry to another with no Docker daemon.
install_crane() {
  _ic_folder="$1"
  case "$(uname -m)" in
    x86_64)        _ic_arch="x86_64"; _ic_digest_arch="X86_64" ;;
    aarch64|arm64) _ic_arch="arm64";  _ic_digest_arch="ARM64" ;;
    *)
      echo "Unsupported architecture: $(uname -m)" >&2
      return 1
      ;;
  esac
  _ic_sha256=$(pinned_digest CRANE "$_ic_digest_arch") || return 1
  echo "Installing crane v$CRANE_VERSION (Linux/$_ic_arch)..."
  download_verified \
    "https://github.com/google/go-containerregistry/releases/download/v${CRANE_VERSION}/go-containerregistry_Linux_${_ic_arch}.tar.gz" \
    "$_ic_folder/crane.tar.gz" \
    "$_ic_sha256" || return 1
  unpack_release_tool crane "$_ic_folder"
}
