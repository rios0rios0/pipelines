#!/usr/bin/env sh

# Shared helpers for the Dart / Flutter language scripts.
#
# This file is SOURCED, never executed, so it carries no `run.sh` name and no
# executable bit -- same contract as `global/scripts/deploy/common.sh`.
#
# Three decisions shape this family; none of them is incidental.
#
# 1. THE SDK IS INSTALLED FROM GOOGLE'S OWN ARCHIVE, NEVER FROM DOCKER HUB.
#    The obvious way to get Flutter into CI is `image: ghcr.io/cirruslabs/flutter`
#    or `docker run instrumentisto/flutter`, and the obvious way is the one this
#    repository has already ruled out everywhere else: Docker Hub rate-limits
#    anonymous pulls, so a cache-cold runner fails the whole job with
#    `toomanyrequests` for a reason unrelated to the code under scan. Both SDKs
#    publish plain archives on `storage.googleapis.com`, which is neither rate
#    limited nor a third-party mirror, so that is what these scripts fetch.
#
# 2. EVERY SCRIPT IS SELF-SUFFICIENT ABOUT THE SDK.
#    CI jobs on all three platforms run each step in a fresh shell, so a `PATH`
#    exported by a previous step is gone. Rather than make every template repeat
#    an install step, each `run.sh` calls `dart_ensure_sdk`, which reuses an SDK
#    already on `PATH` (or already unpacked under `~/.local/share`) and only
#    downloads when there is nothing to reuse. The cost of the check is one
#    `command -v` -- plus one version file read when `FLUTTER_VERSION` pins an
#    exact version, because then only an SDK of THAT version may be reused (see
#    `dart_ensure_pinned_flutter`).
#
# 3. `DART_DRY_RUN=true` RESOLVES AND RECORDS COMMANDS WITHOUT RUNNING THEM.
#    This is the only reason `make test` can exercise the whole Dart family
#    offline, on a machine with no Dart SDK, no Flutter SDK and no network. A
#    dry run installs nothing and touches no network, so the validation harness
#    asserts on the argv each script actually builds rather than on what the
#    source looks like it says -- the same technique `test-deploy-providers.sh`
#    and `test-dependency-check.sh` already use.

# The integrity-checked downloader, used for both SDK archives below. Sourced
# here rather than in each `run.sh` because `common.sh` is the one file every
# Dart script already loads.
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
# `git_trust_directory`, for the Flutter SDK (see `dart_trust_flutter_sdk`).
. "$SCRIPTS_DIR/global/scripts/shared/git-config.sh"

# dart_is_truthy <value>
#
# Case-insensitive boolean test. Azure DevOps stringifies a `boolean` template
# parameter as `True` / `False` (PascalCase), so a strict `= "true"` comparison
# silently turns a requested dry run into a real run on that platform alone.
# Same reasoning as `deploy_is_truthy`.
dart_is_truthy() {
  case "$(printf '%s' "${1:-false}" | tr '[:upper:]' '[:lower:]')" in
    true | 1 | yes) return 0 ;;
    *) return 1 ;;
  esac
}

# dart_is_dry_run
dart_is_dry_run() {
  dart_is_truthy "${DART_DRY_RUN:-false}"
}

# dart_report_root
#
# The directory every Dart script writes into. `PREFIX` is honoured because the
# GitLab templates set it (see `gitlab/python/stages/35-management/pdm.yaml`).
#
# The value is memoised on first use. That is not a micro-optimisation: the
# shared `cleanup.sh` REWRITES `REPORT_PATH` to a per-tool subdirectory, so a
# root recomputed from `REPORT_PATH` after any such rewrite would nest one level
# deeper on every call and land the reports somewhere no template looks. Pinning
# it once removes the ordering dependency entirely.
dart_report_root() {
  if [ -z "${DART_REPORT_ROOT:-}" ]; then
    DART_REPORT_ROOT="${PREFIX:-}${REPORT_PATH:-build/reports}"
    export DART_REPORT_ROOT
  fi
  printf '%s' "$DART_REPORT_ROOT"
}

# dart_prepare_reports <name>
#
# Create this job's private report directory under the report root and point the
# command journal at it. Exports:
#
#   DART_TOOL_REPORT_PATH -- <root>/<name>, freshly emptied
#   DART_COMMAND_LOG      -- <root>/<name>/command.txt
#
# `REPORT_PATH` itself is deliberately left ALONE. The test runner publishes
# `junit.xml` and `cobertura.xml` at the report root (that is where every
# platform's publish step looks for them) while still wanting a private command
# journal, so a helper that redirected `REPORT_PATH` would force that script to
# undo the redirection. Being explicit about which of the two paths each file
# belongs to is shorter than the alternative and impossible to get subtly wrong.
#
# The journal is APPENDED to, not overwritten as in the deploy family: a Dart
# job legitimately runs several commands in sequence (activate a global package,
# fetch dependencies, run tests, format coverage), and the interesting assertion
# is usually the whole sequence rather than its last line.
dart_prepare_reports() {
  DART_TOOL_REPORT_PATH="$(dart_report_root)/$1"
  export DART_TOOL_REPORT_PATH
  rm -rf "$DART_TOOL_REPORT_PATH"
  mkdir -p "$DART_TOOL_REPORT_PATH"

  DART_COMMAND_LOG="$DART_TOOL_REPORT_PATH/command.txt"
  export DART_COMMAND_LOG
  : > "$DART_COMMAND_LOG"
}

# dart_run <command> [args...]
#
# Record the resolved command line, then run it -- or, on a dry run, stop at the
# recording and return success so the rest of the script continues to resolve.
#
# Recording unconditionally (not only on the dry-run path) means a failed real
# job also leaves the exact invocation that failed in its published artifact,
# which is the first thing anyone debugging a red job asks for.
#
# EVERY line this function prints itself goes to STDERR, and that is load-
# bearing rather than stylistic. Several callers capture the wrapped command's
# stdout because that stdout IS the machine-readable payload -- `dart test
# --reporter json`, `flutter test --machine` and `osv-scanner --format json` all
# write their entire result there. A progress line on stdout would be
# interleaved into that payload, and the consumer on the other side (`tojunit`,
# `jq`) would reject the whole document over one unexpected leading line. The
# command journal, not stdout, is what the validation harness asserts on.
dart_run() {
  if [ -n "${DART_COMMAND_LOG:-}" ]; then
    printf '%s\n' "$*" >> "$DART_COMMAND_LOG"
  fi

  if dart_is_dry_run; then
    echo "DRY RUN (not executed): $*" >&2
    return 0
  fi

  echo "Running: $*" >&2
  "$@"
}

# dart_detect_toolchain
#
# Echo `flutter` or `dart`. An explicit `DART_TOOLCHAIN` always wins; otherwise
# the project's own `pubspec.yaml` decides.
#
# The detection reads the `sdk: flutter` dependency rather than the top-level
# `flutter:` key. A pure Dart package can carry a `flutter:` section (to declare
# assets consumed by a dependent app) without depending on Flutter at all, while
# EVERY Flutter project -- app, plugin and package alike -- declares
# `flutter:\n    sdk: flutter` under `dependencies`. Getting this backwards
# picks the wrong CLI, and the failure is confusing rather than obvious: `dart
# test` on a Flutter project fails deep inside the widget-test bindings.
dart_detect_toolchain() {
  if [ -n "${DART_TOOLCHAIN:-}" ] && [ "$DART_TOOLCHAIN" != "auto" ]; then
    printf '%s' "$DART_TOOLCHAIN"
    return 0
  fi

  if [ -f "${DART_PUBSPEC:-pubspec.yaml}" ] &&
    grep -qE '^[[:space:]]+sdk:[[:space:]]*flutter[[:space:]]*$' "${DART_PUBSPEC:-pubspec.yaml}"; then
    printf 'flutter'
  else
    printf 'dart'
  fi
}

# dart_sdk_install_dir
#
# The PARENT directory both SDKs are unpacked into (they each carry their own
# top-level directory inside the archive, `dart-sdk/` and `flutter/`).
#
# Overridable via `DART_SDK_INSTALL_DIR` because GitLab CI can only cache paths
# INSIDE `$CI_PROJECT_DIR` -- an SDK under `$HOME` is re-downloaded by every job
# of every pipeline there, which for Flutter is several hundred megabytes each
# time. The GitLab templates point this at `$CI_PROJECT_DIR/.sdk` and cache it.
dart_sdk_install_dir() {
  printf '%s' "${DART_SDK_INSTALL_DIR:-$HOME/.local/share}"
}

# dart_sdk_arch
#
# Map `uname -m` onto the architecture slug Google uses in both archive layouts
# (`x64` / `arm64`). Unknown architectures fail loudly rather than producing a
# 404 that reads like a network problem.
dart_sdk_arch() {
  case "$(uname -m)" in
    x86_64 | amd64) printf 'x64' ;;
    aarch64 | arm64) printf 'arm64' ;;
    *)
      echo "ERROR: no Dart/Flutter SDK archive is published for architecture '$(uname -m)'." >&2
      echo "Supported: x86_64 (x64) and aarch64 (arm64). Run this stage on a supported runner." >&2
      exit 1
      ;;
  esac
}

# dart_extract_archive <archive> <destination-dir>
#
# Unpack a `.zip` or `.tar.xz`. `unzip` is absent from several slim CI images,
# and its absence used to surface as `unzip: not found` three lines after a
# successful download, so it is checked first and named. Every Dart template
# provisions it (the GitLab abstract installs it; GitHub's and Azure DevOps'
# hosted images carry it), which is why no other extractor stands in for it.
dart_extract_archive() {
  _da_archive="$1"
  _da_dest="$2"

  mkdir -p "$_da_dest"
  case "$_da_archive" in
    *.zip)
      if ! command -v unzip > /dev/null 2>&1; then
        echo "ERROR: cannot unpack '$_da_archive' -- 'unzip' is not installed." >&2
        echo "Install it on the runner (the 'unzip' package on Debian and Ubuntu)." >&2
        exit 1
      fi
      # The status is returned rather than left to `set -e`, which does not
      # apply when the caller tests this function in an `if`.
      unzip -q "$_da_archive" -d "$_da_dest" || return 1
      ;;
    *.tar.xz)
      # BusyBox tar understands `-J`; GNU tar does too. `xz` itself is the part
      # that is occasionally missing, and tar reports that clearly.
      tar -xJf "$_da_archive" -C "$_da_dest" || return 1
      ;;
    *)
      echo "ERROR: unsupported archive format for '$_da_archive'." >&2
      exit 1
      ;;
  esac

  unset _da_archive _da_dest
  return 0
}

# dart_install_dart_sdk
#
# Install the standalone Dart SDK under `~/.local/share/dart-sdk`.
#
# `DART_SDK_VERSION` defaults to `latest`, which the archive server accepts as a
# path segment -- so the common case needs no version lookup and no `jq`.
dart_install_dart_sdk() {
  _dd_channel="${DART_SDK_CHANNEL:-stable}"
  _dd_version="${DART_SDK_VERSION:-latest}"
  _dd_arch="$(dart_sdk_arch)"
  _dd_root="$(dart_sdk_install_dir)/dart-sdk"

  if [ -x "$_dd_root/bin/dart" ]; then
    echo "Reusing the Dart SDK already unpacked at $_dd_root."
  else
    _dd_url="https://storage.googleapis.com/dart-archive/channels/$_dd_channel/release/$_dd_version/sdk/dartsdk-linux-$_dd_arch-release.zip"
    echo "Downloading the Dart SDK ($_dd_channel/$_dd_version/$_dd_arch)..."
    # Verified against the `.sha256sum` Google publishes beside every archive,
    # rather than against a digest committed here.
    #
    # The distinction matters and is worth stating plainly: which Dart SDK a
    # project builds with is the CONSUMER's choice (`DART_SDK_CHANNEL`,
    # `DART_SDK_VERSION`, and `latest` by default), so this repository cannot
    # know the version in advance and cannot commit its digest. That makes this
    # weaker than the pinned tools -- a compromised publisher would serve a
    # matching checksum too. It is still a real gain over the nothing that was
    # checked before: it catches a truncated or corrupted transfer, a cache
    # serving the wrong bytes, and any tamper that cannot also rewrite a second
    # HTTPS request. A consumer wanting the strong guarantee pins
    # `DART_SDK_VERSION` and verifies the SDK out of band.
    if ! download_verified_against_manifest \
      "$_dd_url" /tmp/dartsdk.zip "$_dd_url.sha256sum" \
      "dartsdk-linux-$_dd_arch-release.zip"; then
      echo "ERROR: could not install the Dart SDK from $_dd_url" >&2
      echo "Check DART_SDK_CHANNEL ('stable', 'beta' or 'dev') and DART_SDK_VERSION." >&2
      exit 1
    fi
    # The archive already contains a top-level `dart-sdk/` directory, so extract
    # into the PARENT and let it create that directory itself.
    rm -rf "$_dd_root"
    dart_extract_archive /tmp/dartsdk.zip "$(dart_sdk_install_dir)"
    rm -f /tmp/dartsdk.zip
    chmod +x "$_dd_root/bin/dart" 2>/dev/null || true
  fi

  ln -sf "$_dd_root/bin/dart" "$HOME/.local/bin/dart"

  unset _dd_channel _dd_version _dd_arch _dd_root _dd_url
  return 0
}

# dart_resolve_flutter_archive <channel>
#
# Echo the archive path (relative to the releases base URL) for the requested
# Flutter release.
#
# An explicit `FLUTTER_VERSION` short-circuits the lookup and composes the path
# directly, so pinning a version needs neither the network manifest nor `jq`.
# Resolving "whatever is current on this channel" does need the manifest, and
# `jq` with it; that is stated in the error rather than left to a `jq: not
# found` further down.
dart_resolve_flutter_archive() {
  _df_channel="$1"
  _df_arch="$(dart_sdk_arch)"

  if [ -n "${FLUTTER_VERSION:-}" ]; then
    if [ "$_df_arch" = "arm64" ]; then
      printf '%s/linux/flutter_linux_arm64_%s-%s.tar.xz' "$_df_channel" "$FLUTTER_VERSION" "$_df_channel"
    else
      printf '%s/linux/flutter_linux_%s-%s.tar.xz' "$_df_channel" "$FLUTTER_VERSION" "$_df_channel"
    fi
    return 0
  fi

  if ! command -v jq > /dev/null 2>&1; then
    echo "ERROR: resolving the current Flutter '$_df_channel' release needs 'jq' to read the release manifest." >&2
    echo "Install jq on the runner, or pin an exact version with FLUTTER_VERSION (e.g. FLUTTER_VERSION=3.47.0)." >&2
    exit 1
  fi

  _df_manifest="$(mktemp)"
  if ! curl -fsSL --show-error --proto '=https' --proto-redir '=https' \
    "https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json" \
    -o "$_df_manifest"; then
    echo "ERROR: could not download the Flutter release manifest." >&2
    rm -f "$_df_manifest"
    exit 1
  fi

  # Pick the release whose hash the manifest names as current for the channel,
  # narrowed to this machine's architecture -- the manifest carries x64 and
  # arm64 entries under the same hash.
  _df_archive="$(jq -r --arg ch "$_df_channel" --arg arch "$_df_arch" '
    .current_release[$ch] as $hash
    | [ .releases[]
        | select(.hash == $hash and .channel == $ch and ((.dart_sdk_arch // "x64") == $arch)) ]
    | first
    | .archive // empty
  ' "$_df_manifest")"
  rm -f "$_df_manifest"

  if [ -z "$_df_archive" ]; then
    echo "ERROR: the Flutter manifest lists no '$_df_channel' release for architecture '$_df_arch'." >&2
    echo "Pin one explicitly with FLUTTER_VERSION." >&2
    exit 1
  fi

  printf '%s' "$_df_archive"
  unset _df_channel _df_arch _df_manifest _df_archive
  return 0
}

# dart_flutter_archive_sha256 <channel> <archive-path>
#
# Echo the SHA-256 `releases_linux.json` publishes for a given archive, or
# nothing when it publishes none.
#
# The manifest carries a `sha256` beside every release, which is what makes the
# Flutter SDK download verifiable at all -- the version is the consumer's to
# choose (`FLUTTER_VERSION`, or "current on this channel"), so no digest for it
# can be committed here. Echoing empty rather than failing is deliberate: an
# older manifest entry may carry no `sha256`, and a missing digest must degrade
# to a warned, unverified download rather than break a Flutter build outright.
#
# Needs `jq`, exactly like the resolver above. When `FLUTTER_VERSION` is pinned
# the resolver never reads the manifest, so `jq` may legitimately be absent --
# hence the quiet return instead of the resolver's hard error.
dart_flutter_archive_sha256() {
  _dfs_channel="$1"
  _dfs_archive="$2"

  if ! command -v jq > /dev/null 2>&1; then
    return 0
  fi

  _dfs_manifest="$(mktemp)"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' \
    "https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json" \
    -o "$_dfs_manifest" 2>/dev/null; then
    rm -f "$_dfs_manifest"
    return 0
  fi

  jq -r --arg archive "$_dfs_archive" '
    [ .releases[] | select(.archive == $archive) ] | first | .sha256 // empty
  ' "$_dfs_manifest" 2>/dev/null

  rm -f "$_dfs_manifest"
  unset _dfs_channel _dfs_archive _dfs_manifest
  return 0
}

# dart_flutter_pin
#
# Echo the exact Flutter version `FLUTTER_VERSION` pins, or return 1 when it
# pins none.
#
# Exact means MAJOR.MINOR.PATCH with an optional pre-release or build suffix
# (`3.50.1`, `3.51.0-0.3.pre`) -- the shape of every release
# `releases_linux.json` has listed since April 2020; only the older ones carry a
# leading `v`. The value becomes a directory name under the install root, so its
# characters are checked before anything else: a `/` or a `..` would otherwise
# put the SDK somewhere else entirely. An empty value pins nothing, which keeps
# today's "whatever Flutter is there" behaviour, and so does anything else that
# names no exact version (`stable`, `3.50`); `dart_ensure_sdk` warns about those.
dart_flutter_pin() {
  case "${FLUTTER_VERSION:-}" in
    '' | *[!0-9A-Za-z.+-]*) return 1 ;;
    *) ;;
  esac
  if ! printf '%s\n' "$FLUTTER_VERSION" \
    | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+.][0-9A-Za-z.+-]*)?$'; then
    return 1
  fi
  printf '%s' "$FLUTTER_VERSION"
}

# dart_json_string <field>
#
# The value of the first `"<field>": "<value>"` pair in the JSON on stdin, or
# nothing. Flutter writes both documents read with it --
# `bin/cache/flutter.version.json` and `flutter --version --machine` -- one key
# per line, but nothing here depends on that: the pair is matched wherever it
# sits on its line. Not `jq`: pinning a version needs neither the release
# manifest nor `jq` (see `dart_resolve_flutter_archive`), and finding out which
# Flutter is already installed must not start to.
dart_json_string() {
  _djs_key="$1"
  sed -n 's/^.*"'"$_djs_key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*$/\1/p' | sed -n '1p'
}

# dart_flutter_version_from_files <sdk-root>
#
# Echo the framework version the Flutter SDK at <sdk-root> records in its own
# files, without running anything: `bin/cache/flutter.version.json`
# (`frameworkVersion`), which current SDKs write and their release archives
# carry, then the root `version` file older SDKs kept instead. Nothing when it
# records none.
dart_flutter_version_from_files() {
  _dvf_root="$1"
  _dvf_version=""
  if [ -r "$_dvf_root/bin/cache/flutter.version.json" ]; then
    _dvf_version="$(dart_json_string frameworkVersion < "$_dvf_root/bin/cache/flutter.version.json")" \
      || _dvf_version=""
  fi
  if [ -z "$_dvf_version" ] && [ -r "$_dvf_root/version" ]; then
    _dvf_version="$(sed -n '1{s/[[:space:]]//g;p;}' "$_dvf_root/version")" || _dvf_version=""
  fi
  printf '%s' "$_dvf_version"
  unset _dvf_version
  return 0
}

# dart_flutter_sdk_version <sdk-root>
#
# Echo the framework version of the Flutter SDK at <sdk-root>, or nothing when
# it cannot be read -- which every caller treats as NOT the pinned version.
#
# The SDK's own files come first because reading one costs nothing and runs
# nothing. Only an SDK that records its version in neither -- a git checkout
# that has never run, say -- is asked with `flutter --version --machine`, which
# can take a while there because that first run bootstraps the SDK's cache.
dart_flutter_sdk_version() {
  _dsv_root="$1"
  _dsv_version="$(dart_flutter_version_from_files "$_dsv_root")"
  if [ -z "$_dsv_version" ] && [ -x "$_dsv_root/bin/flutter" ]; then
    _dsv_version="$("$_dsv_root/bin/flutter" --version --machine 2> /dev/null \
      | dart_json_string frameworkVersion)" || _dsv_version=""
  fi
  printf '%s' "$_dsv_version"
  unset _dsv_version
  return 0
}

# dart_flutter_sdk_is <sdk-root> [version]
#
# 0 when <sdk-root> holds a runnable Flutter SDK -- of <version>, when one is
# given.
dart_flutter_sdk_is() {
  _dsi_root="$1"
  _dsi_version="${2:-}"
  [ -x "$_dsi_root/bin/flutter" ] || return 1
  [ -z "$_dsi_version" ] || [ "$(dart_flutter_sdk_version "$_dsi_root")" = "$_dsi_version" ]
}

# dart_flutter_root_of <flutter-executable>
#
# Echo the root of the Flutter SDK a `flutter` found on PATH belongs to, or
# nothing when it belongs to none (a version manager's shim, say). Links are
# followed the way the SDK's own launcher follows them -- `~/.local/bin/flutter`
# is one -- and the root is printed as a PHYSICAL path, so a job pinned to it
# is not moved by a link somebody re-points later.
dart_flutter_root_of() {
  _dfr_path="$1"
  _dfr_hops=0
  while [ -L "$_dfr_path" ] && [ "$_dfr_hops" -lt 32 ]; do
    _dfr_link="$(readlink "$_dfr_path")" || break
    case "$_dfr_link" in
      /*) _dfr_path="$_dfr_link" ;;
      *) _dfr_path="${_dfr_path%/*}/$_dfr_link" ;;
    esac
    _dfr_hops=$((_dfr_hops + 1))
  done
  _dfr_root="$(cd -P "${_dfr_path%/*}/.." 2> /dev/null && pwd -P)" || _dfr_root=""
  # `packages/flutter_tools` tells an SDK from any other directory that happens
  # to hold a `bin/flutter`, such as `~/.local` itself.
  if [ -n "$_dfr_root" ] && [ "${_dfr_path##*/}" = "flutter" ] \
    && [ -x "$_dfr_root/bin/flutter" ] && [ -d "$_dfr_root/packages/flutter_tools" ]; then
    printf '%s' "$_dfr_root"
  fi
  unset _dfr_path _dfr_hops _dfr_link _dfr_root
  return 0
}

# dart_flutter_versions_dir
#
# Where this library unpacks a Flutter SDK BESIDE the one at
# `$(dart_sdk_install_dir)/flutter`: one directory per version, named after it
# (`flutter-versions/3.50.1`). A pinned version always goes here, never over the
# SDK at `flutter`, which other jobs on the host may be running -- and which the
# previous revision of these scripts still deletes and unpacks in place when it
# finds it incomplete, so a pinned SDK placed there could be removed under a
# job by a pipeline that has not picked this revision up yet. An unpinned
# install comes here too when something that is not a runnable SDK holds
# `flutter` (see `dart_install_flutter_sdk`).
dart_flutter_versions_dir() {
  printf '%s' "$(dart_sdk_install_dir)/flutter-versions"
}

# dart_flutter_archive_version <archive-path>
#
# Echo the version a release archive's name carries
# (`stable/linux/flutter_linux_arm64_3.50.1-stable.tar.xz` -> `3.50.1`), or
# nothing when that is not a name a directory can safely take.
dart_flutter_archive_version() {
  _dav_version="${1##*/}"
  _dav_version="${_dav_version#flutter_linux_}"
  _dav_version="${_dav_version#arm64_}"
  _dav_version="${_dav_version%.tar.xz}"
  _dav_version="${_dav_version%-*}"
  case "$_dav_version" in
    '' | .* | *[!0-9A-Za-z.+-]*) _dav_version="" ;;
    *) ;;
  esac
  printf '%s' "$_dav_version"
  unset _dav_version
}

# dart_place_directory <source> <destination>
#
# Rename <source> onto <destination> in ONE step, or fail and change nothing.
#
# `mv -T` is that single rename(2): it succeeds onto a name nothing holds (or an
# empty directory) and fails onto a directory with anything in it. A plain `mv`
# onto an existing directory moves the source INTO it instead -- here, nesting
# one SDK inside the SDK another job placed a moment earlier. `-T` is GNU's and
# BusyBox's, which every image the Dart templates run on carries (the family
# needs glibc for the SDK itself); where it is refused and nothing is at
# <destination> yet, a plain rename into that free name does the same.
dart_place_directory() {
  _dpd_from="$1"
  _dpd_to="$2"
  if mv -T "$_dpd_from" "$_dpd_to" 2> /dev/null; then
    return 0
  fi
  if [ ! -e "$_dpd_to" ] && [ ! -L "$_dpd_to" ] && mv "$_dpd_from" "$_dpd_to" 2> /dev/null; then
    return 0
  fi
  return 1
}

# dart_unpack_flutter_sdk <archive-path> <destination> [expected-version]
#
# Download a Flutter release archive and put its SDK at <destination>, then set
# `DART_FLUTTER_UNPACKED` to the SDK root the caller is to use.
#
# THE SDK APPEARS AT <destination> WHOLE OR NOT AT ALL, AND NOTHING ALREADY ON
# DISK IS DELETED OR OVERWRITTEN. Several runner instances on one host share
# `$HOME` and a pipeline's parallel jobs get here together, so the archive is
# downloaded and unpacked in a directory of this job's own BESIDE <destination>
# (one filesystem) and the finished SDK is renamed onto it with
# `dart_place_directory`. Another job therefore finds no SDK there or a complete
# one, never one still being written; it used to unpack in place, after deleting
# whatever was there, through a fixed `/tmp/flutter-sdk.tar.xz` every
# concurrent install also wrote. Two jobs that race to the same version both
# download it; the one whose rename comes second uses the winner's SDK and
# deletes only its own copy.
#
# No lock is taken, deliberately. `flock(1)` would be available on every image
# the templates use -- it is util-linux's, which Debian and Ubuntu mark
# Essential, and BusyBox carries an applet -- but it buys nothing the rename
# does not: the race costs at most one extra download, while a lock would hold
# every job on the host behind a transfer of more than a gigabyte, and would add
# a second mechanism whose failure modes (a lock file on a network home) have to
# be understood as well.
#
# When <destination> is already taken by something that is NOT the SDK asked
# for, it is left exactly as it is: it may be in use, and nothing a check could
# see from outside proves that it is not. This job keeps its own copy where it
# unpacked it, says so, and leaves the stray directory to a person.
#
# A digest is used when `releases_linux.json` publishes one. Same trade-off as
# the Dart SDK above: the version is the consumer's to choose, so this verifies
# transport and storage integrity rather than publisher identity.
dart_unpack_flutter_sdk() {
  _du_archive="$1"
  _du_dest="$2"
  _du_expect="${3:-}"
  _du_url="https://storage.googleapis.com/flutter_infra_release/releases/$_du_archive"
  DART_FLUTTER_UNPACKED=""

  if ! mkdir -p "${_du_dest%/*}" \
    || ! _du_stage="$(mktemp -d "${_du_dest%/*}/.${_du_dest##*/}.XXXXXX")"; then
    echo "ERROR: could not create a directory to unpack the Flutter SDK in, beside $_du_dest." >&2
    exit 1
  fi

  echo "Downloading the Flutter SDK ($_du_archive)..."
  _du_sha="$(dart_flutter_archive_sha256 "${FLUTTER_CHANNEL:-stable}" "$_du_archive")"
  if [ -z "$_du_sha" ]; then
    echo "WARNING: no sha256 published for '$_du_archive'; downloading without verification." >&2
    _du_sha="SKIP"
  fi
  if ! download_verified "$_du_url" "$_du_stage/flutter-sdk.tar.xz" "$_du_sha"; then
    rm -rf "$_du_stage"
    exit 1
  fi
  # The archive contains a top-level `flutter/` directory.
  if ! dart_extract_archive "$_du_stage/flutter-sdk.tar.xz" "$_du_stage" \
    || [ ! -x "$_du_stage/flutter/bin/flutter" ]; then
    echo "ERROR: $_du_url did not unpack into a Flutter SDK." >&2
    rm -rf "$_du_stage"
    exit 1
  fi
  rm -f "$_du_stage/flutter-sdk.tar.xz"

  # Read from the archive's own version file, never by running the SDK from
  # here: a first run writes paths into its cache, and this directory is about
  # to be renamed. An archive that records no version is taken on its name.
  if [ -n "$_du_expect" ]; then
    _du_found="$(dart_flutter_version_from_files "$_du_stage/flutter")"
    if [ -n "$_du_found" ] && [ "$_du_found" != "$_du_expect" ]; then
      echo "ERROR: $_du_url unpacked Flutter $_du_found, not $_du_expect." >&2
      rm -rf "$_du_stage"
      exit 1
    fi
  fi

  if dart_place_directory "$_du_stage/flutter" "$_du_dest"; then
    rm -rf "$_du_stage"
    DART_FLUTTER_UNPACKED="$_du_dest"
  elif dart_flutter_sdk_is "$_du_dest" "$_du_expect"; then
    echo "Another job unpacked this Flutter SDK at $_du_dest first; using that one."
    rm -rf "$_du_stage"
    DART_FLUTTER_UNPACKED="$_du_dest"
  else
    _du_what="${_du_expect:+Flutter $_du_expect}"
    echo "WARNING: $_du_dest holds something that is not ${_du_what:-a runnable Flutter SDK}; it is left as it is, in case a job is using it." >&2
    echo "         This job uses its own copy at $_du_stage/flutter. Remove $_du_dest once nothing runs from it." >&2
    DART_FLUTTER_UNPACKED="$_du_stage/flutter"
  fi

  unset _du_archive _du_dest _du_expect _du_url _du_stage _du_sha _du_found _du_what
  return 0
}

# dart_flutter_use <sdk-root>
#
# Point this job at the SDK at <sdk-root> by putting its `bin` FIRST on PATH, so
# `flutter` and the SDK's own `dart` resolve to it whatever else PATH holds --
# `~/.local/bin`, a runner's own SDK, a `subosito/flutter-action` install.
#
# PATH, not the `~/.local/bin` links, is what selects the SDK. The runner
# instances on a host share `$HOME`, so re-pointing a link there would swap the
# SDK under every job of theirs that is mid-build. The SDK's own `dart` matters
# as much as `flutter`: `dart analyze --format=machine` is the only
# machine-readable analyzer output there is (`flutter analyze` has no
# `--format` -- flutter/flutter#95090), so the analyze and format jobs drive
# `dart` even on a Flutter project, and it must be the Flutter SDK's OWN Dart or
# the analysis runs against another SDK than the app is built with.
dart_flutter_use() {
  _dfu_root="$1"
  DART_FLUTTER_ROOT="$_dfu_root"
  case ":$PATH:" in
    ":$_dfu_root/bin:"*) ;;
    *) PATH="$_dfu_root/bin:$PATH" && export PATH ;;
  esac
}

# dart_flutter_link <sdk-root>
#
# Link `flutter` and its bundled `dart` into `~/.local/bin`, as the first
# install on a machine always has, for a command run outside these scripts --
# a template's own step, a consumer's build command.
#
# A link is written only where nothing runnable stands (no file, or a link into
# an SDK that is gone), never over a working one: other jobs on this host may be
# running whatever it points at. A failure is not fatal, because PATH (see
# `dart_flutter_use`), not the link, is what this job runs through.
dart_flutter_link() {
  _dfl_root="$1"
  for _dfl_tool in flutter dart; do
    if [ ! -x "$HOME/.local/bin/$_dfl_tool" ]; then
      ln -sf "$_dfl_root/bin/$_dfl_tool" "$HOME/.local/bin/$_dfl_tool" 2> /dev/null || true
    fi
  done
  unset _dfl_tool
  return 0
}

# dart_install_flutter_sdk
#
# Make a Flutter SDK runnable when no version is pinned and none is on PATH:
# reuse the one unpacked at `$(dart_sdk_install_dir)/flutter`, or install the
# current release of `FLUTTER_CHANNEL` there, then link `flutter` and its `dart`
# into `~/.local/bin` (see `dart_flutter_link`) and put the SDK first on PATH.
#
# Something at that root that is NOT a runnable SDK -- an unpack that died half
# way under the code that unpacked in place, or one still in progress under it
# in another job -- used to be deleted here. Nothing proves no job is using it,
# so it is now left alone and the release is unpacked beside it, under its own
# version; the link written below leads the next job there, since the old one
# leads nowhere.
dart_install_flutter_sdk() {
  _dfi_root="$(dart_sdk_install_dir)/flutter"

  if [ -x "$_dfi_root/bin/flutter" ]; then
    echo "Reusing the Flutter SDK already unpacked at $_dfi_root."
  else
    _dfi_archive="$(dart_resolve_flutter_archive "${FLUTTER_CHANNEL:-stable}")" || exit 1
    if [ -e "$_dfi_root" ] || [ -L "$_dfi_root" ]; then
      _dfi_version="$(dart_flutter_archive_version "$_dfi_archive")"
      if [ -z "$_dfi_version" ]; then
        echo "ERROR: $_dfi_root is not a runnable Flutter SDK, and '$_dfi_archive' names no version to unpack it beside." >&2
        echo "       Remove $_dfi_root once nothing runs from it, or pin FLUTTER_VERSION." >&2
        exit 1
      fi
      echo "$_dfi_root is not a runnable Flutter SDK; it is left as it is, and this release is unpacked beside it."
      _dfi_root="$(dart_flutter_versions_dir)/$_dfi_version"
    fi
    if dart_flutter_sdk_is "$_dfi_root"; then
      echo "Reusing the Flutter SDK already unpacked at $_dfi_root."
    else
      dart_unpack_flutter_sdk "$_dfi_archive" "$_dfi_root"
      _dfi_root="$DART_FLUTTER_UNPACKED"
    fi
  fi

  dart_flutter_link "$_dfi_root"
  dart_flutter_use "$_dfi_root"

  unset _dfi_root _dfi_archive _dfi_version
  return 0
}

# dart_ensure_pinned_flutter <version>
#
# Make <version> the Flutter every later command of this job runs, and say
# which SDK that is.
#
# THE FIRST SDK FOUND THAT *IS* <version> WINS, in this order: the `flutter`
# already on PATH (a runner's own SDK, `subosito/flutter-action`, an earlier
# step of this job), this library's side-by-side install of the version (see
# `dart_flutter_versions_dir`), then the SDK an unpinned run unpacked at
# `$(dart_sdk_install_dir)/flutter`. When none is, the version is installed
# beside them. Its version is read from each SDK's own files (see
# `dart_flutter_sdk_version`) and one that cannot be read is not the pin.
#
# This is the fix for a pin that only ever applied to a machine with no Flutter
# at all: a `flutter` on PATH used to win whatever its version, and an SDK
# unpacked under an earlier pin was reused forever, so the self-hosted runners
# of one pool built the same commit with different Flutters.
#
# An SDK that is not <version> is never modified, moved or deleted -- whoever
# installed it, and whichever job may be running it right now. The chosen one
# goes FIRST on PATH instead (`dart_flutter_use`), and the `~/.local/bin` links
# are written only when no `flutter` was on PATH at all, exactly when the first
# install on a machine has always written them.
dart_ensure_pinned_flutter() {
  _dp_pin="$1"
  _dp_root=""
  _dp_other=""

  _dp_exe="$(command -v flutter 2> /dev/null)" || _dp_exe=""
  if [ -n "$_dp_exe" ]; then
    _dp_root="$(dart_flutter_root_of "$_dp_exe")"
    if [ -n "$_dp_root" ]; then
      _dp_version="$(dart_flutter_sdk_version "$_dp_root")"
      _dp_where="$_dp_root"
    else
      # Not an SDK's own launcher: only it can say what it runs, and where.
      _dp_machine="$("$_dp_exe" --version --machine 2> /dev/null)" || _dp_machine=""
      _dp_version="$(printf '%s\n' "$_dp_machine" | dart_json_string frameworkVersion)" \
        || _dp_version=""
      _dp_root="$(printf '%s\n' "$_dp_machine" | dart_json_string flutterRoot)" || _dp_root=""
      if [ -z "$_dp_root" ] || [ ! -x "$_dp_root/bin/flutter" ]; then
        _dp_root=""
      fi
      _dp_where="$_dp_exe"
    fi
    if [ "$_dp_version" = "$_dp_pin" ]; then
      if [ -n "$_dp_root" ]; then
        dart_flutter_use "$_dp_root"
      fi
      echo "Using Flutter $_dp_pin from ${_dp_root:-$_dp_exe} (FLUTTER_VERSION)."
      unset _dp_pin _dp_root _dp_other _dp_exe _dp_version _dp_where _dp_machine
      return 0
    fi
    _dp_other="the Flutter at $_dp_where is ${_dp_version:-of a version that cannot be read}"
    _dp_root=""
  fi

  _dp_versioned="$(dart_flutter_versions_dir)/$_dp_pin"
  _dp_legacy="$(dart_sdk_install_dir)/flutter"
  if dart_flutter_sdk_is "$_dp_versioned" "$_dp_pin"; then
    _dp_root="$_dp_versioned"
  elif [ -x "$_dp_legacy/bin/flutter" ]; then
    _dp_version="$(dart_flutter_sdk_version "$_dp_legacy")"
    if [ "$_dp_version" = "$_dp_pin" ]; then
      _dp_root="$_dp_legacy"
    elif [ -z "$_dp_other" ]; then
      _dp_other="the Flutter at $_dp_legacy is ${_dp_version:-of a version that cannot be read}"
    fi
  fi
  if [ -z "$_dp_root" ]; then
    _dp_archive="$(dart_resolve_flutter_archive "${FLUTTER_CHANNEL:-stable}")" || exit 1
    dart_unpack_flutter_sdk "$_dp_archive" "$_dp_versioned" "$_dp_pin"
    _dp_root="$DART_FLUTTER_UNPACKED"
  fi

  if [ -z "$_dp_exe" ]; then
    dart_flutter_link "$_dp_root"
  fi
  dart_flutter_use "$_dp_root"
  if [ -n "$_dp_other" ]; then
    echo "FLUTTER_VERSION is $_dp_pin, but $_dp_other; this job uses Flutter $_dp_pin from $_dp_root."
  else
    echo "Using Flutter $_dp_pin from $_dp_root (FLUTTER_VERSION)."
  fi

  unset _dp_pin _dp_root _dp_other _dp_exe _dp_version _dp_where _dp_machine _dp_versioned \
    _dp_legacy _dp_archive
  return 0
}

# dart_trust_flutter_sdk
#
# The Flutter SDK is a git checkout and `flutter` shells out to git on almost
# every invocation. When the checkout's owner differs from the process user --
# routine on shared and containerised runners -- git refuses with `detected
# dubious ownership in repository`, and `flutter` reports that as its own
# unrelated-looking startup failure. Marking the SDK this library unpacks safe
# up front costs nothing and removes a failure mode that is very hard to read
# from the flutter side. `git_trust_directory` writes it into the global git
# configuration on a CI runner, once, where the template's later commands find
# it too; on a developer's machine it hands it to this process and its children
# only, through the environment, and never writes the developer's own
# `~/.gitconfig`. That is why this runs on every call rather than once, at
# install: every Dart runner is a process of its own.
#
# Two SDKs qualify: the one unpacked at `$(dart_sdk_install_dir)/flutter`, as
# always, and the one this job resolved when it is one this library unpacked
# beside it (`DART_FLUTTER_ROOT` under the install root) -- a pinned version.
# An SDK somebody else installed is theirs to configure.
dart_trust_flutter_sdk() {
  if ! command -v git > /dev/null 2>&1; then
    return 0
  fi
  _dtf_root="$(dart_sdk_install_dir)/flutter"
  if [ -d "$_dtf_root" ]; then
    git_trust_directory "$_dtf_root"
  fi
  case "${DART_FLUTTER_ROOT:-}" in
    "$(dart_sdk_install_dir)"/*)
      if [ "$DART_FLUTTER_ROOT" != "$_dtf_root" ] && [ -d "$DART_FLUTTER_ROOT" ]; then
        git_trust_directory "$DART_FLUTTER_ROOT"
      fi
      ;;
    *) ;;
  esac
  unset _dtf_root
  return 0
}

# dart_ensure_sdk
#
# Make the toolchain this project needs runnable, and export `DART_TOOLCHAIN`.
# Idempotent and cheap when the SDK is already present.
dart_ensure_sdk() {
  DART_TOOLCHAIN="$(dart_detect_toolchain)"
  export DART_TOOLCHAIN

  mkdir -p "$HOME/.local/bin" "$(dart_sdk_install_dir)"
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH="$HOME/.local/bin:$PATH" && export PATH ;;
  esac
  # `dart pub global activate` drops launchers here for both toolchains.
  # `PUB_CACHE` is honoured rather than assuming `$HOME/.pub-cache`: the GitLab
  # templates relocate it into `$CI_PROJECT_DIR` so it can be cached, and a
  # hardcoded `$HOME` path would leave `tojunit` and `metrics` off `PATH` there
  # -- installed successfully, then reported as "not found".
  _de_pub_bin="${PUB_CACHE:-$HOME/.pub-cache}/bin"
  mkdir -p "$_de_pub_bin"
  case ":$PATH:" in
    *":$_de_pub_bin:"*) ;;
    *) PATH="$PATH:$_de_pub_bin" && export PATH ;;
  esac
  unset _de_pub_bin

  if dart_is_dry_run; then
    echo "DRY RUN: skipping SDK installation (toolchain resolved as '$DART_TOOLCHAIN')."
    return 0
  fi

  if [ "$DART_TOOLCHAIN" = "flutter" ]; then
    DART_FLUTTER_ROOT=""
    if _de_pin="$(dart_flutter_pin)"; then
      dart_ensure_pinned_flutter "$_de_pin"
    else
      if [ -n "${FLUTTER_VERSION:-}" ]; then
        echo "WARNING: FLUTTER_VERSION='$FLUTTER_VERSION' names no exact Flutter version (such as 3.50.1), so it is not enforced." >&2
      fi
      if ! command -v flutter > /dev/null 2>&1; then
        dart_install_flutter_sdk
      fi
    fi
    unset _de_pin
    dart_trust_flutter_sdk
    # A pre-installed Flutter (e.g. `subosito/flutter-action`, or a self-hosted
    # agent's own SDK) puts `flutter` on PATH but not always `dart`. Recover the
    # bundled one from the SDK root rather than installing a second SDK.
    if ! command -v dart > /dev/null 2>&1; then
      _de_flutter_bin="$(dirname "$(command -v flutter)")"
      if [ -x "$_de_flutter_bin/dart" ]; then
        ln -sf "$_de_flutter_bin/dart" "$HOME/.local/bin/dart"
      fi
      unset _de_flutter_bin
    fi
  else
    if ! command -v dart > /dev/null 2>&1; then
      dart_install_dart_sdk
    fi
  fi

  return 0
}

# dart_publish_sdk_path
#
# Hand the toolchain `dart_ensure_sdk` resolved to the CI steps that run after
# this one. Each of them starts in a fresh shell, so the PATH set here is gone
# by then: GitHub Actions reads one directory per line of `$GITHUB_PATH`, Azure
# DevOps one `##vso[task.prependpath]` per directory. GitLab CI runs a job's
# `before_script` and `script` in one shell and needs neither, so nothing is
# written there -- nor on a developer's machine.
#
# THE ORDER IS THE POINT. Both runners put the directory handed over LAST at the
# FRONT of PATH, so `~/.local/bin` and the pub cache go first and the SDK's own
# `bin` last. Written the other way round, as the GitHub build action used to
# write them, `~/.local/bin` comes first, and on a self-hosted runner its
# `flutter` is whatever SDK the host's first install linked there -- not
# necessarily the version FLUTTER_VERSION pins, which every later step would
# then lose.
#
# Each tool is looked up under `if`, never `cmd && dir >> file`: a GitHub step
# runs under `set -e`, where a `&&` list whose left side is false exits 1 --
# precisely when a toolchain is legitimately absent, which is every pure Dart
# project for `flutter`.
dart_publish_sdk_path() {
  dart_publish_path_entry "$HOME/.local/bin"
  dart_publish_path_entry "${PUB_CACHE:-$HOME/.pub-cache}/bin"
  # `dart` before `flutter`, so a Flutter SDK's `bin` -- where both live -- is
  # handed over last; once, when the two share it.
  _dps_last=""
  for _dps_tool in dart flutter; do
    _dps_exe="$(command -v "$_dps_tool" 2> /dev/null)" || _dps_exe=""
    case "$_dps_exe" in
      /*)
        if [ "${_dps_exe%/*}" != "$_dps_last" ]; then
          _dps_last="${_dps_exe%/*}"
          dart_publish_path_entry "$_dps_last"
        fi
        ;;
      *) ;;
    esac
  done
  unset _dps_tool _dps_exe _dps_last
  return 0
}

# dart_publish_path_entry <directory>
#
# Hand one directory to the steps after this one, through whichever channel the
# CI platform running this step reads (see `dart_publish_sdk_path`).
dart_publish_path_entry() {
  if [ -n "${GITHUB_PATH:-}" ]; then
    printf '%s\n' "$1" >> "$GITHUB_PATH"
  elif [ -n "${TF_BUILD:-}" ]; then
    printf '##vso[task.prependpath]%s\n' "$1"
  fi
  return 0
}

# dart_pub_get
#
# Resolve dependencies with the project's own toolchain. `flutter pub get` and
# `dart pub get` are not interchangeable on a Flutter project: only the former
# resolves the `sdk: flutter` pseudo-dependencies.
dart_pub_get() {
  if [ "${DART_SKIP_PUB_GET:-false}" != "false" ] && dart_is_truthy "${DART_SKIP_PUB_GET}"; then
    echo "DART_SKIP_PUB_GET is set; not resolving dependencies."
    return 0
  fi

  if [ "$DART_TOOLCHAIN" = "flutter" ]; then
    dart_run flutter pub get
  else
    dart_run dart pub get
  fi
}

# dart_global_activate <package> [binary]
#
# Install a pub-published CLI (`junitreport`, `dart_code_linter`, `coverage`)
# and make its launcher runnable. Skipped when the launcher is already present,
# so a persistent agent pays for it once.
#
# `dart pub global activate` is used even under Flutter: Flutter's `pub` is the
# same tool and shares `~/.pub-cache`.
dart_global_activate() {
  _dga_package="$1"
  _dga_binary="${2:-$1}"

  if command -v "$_dga_binary" > /dev/null 2>&1; then
    unset _dga_package _dga_binary
    return 0
  fi

  dart_run dart pub global activate "$_dga_package"

  unset _dga_package _dga_binary
  return 0
}

# dart_pubspec_field <field>
#
# Read a top-level scalar from `pubspec.yaml` (`name`, `version`, ...) without a
# YAML parser. Only top-level keys are matched -- the leading-space anchor is
# what stops a nested `version:` under `dependencies:` from winning.
dart_pubspec_field() {
  _dpf_field="$1"
  _dpf_file="${DART_PUBSPEC:-pubspec.yaml}"
  [ -f "$_dpf_file" ] || return 0
  sed -n "s/^$_dpf_field:[[:space:]]*['\"]\{0,1\}\([^'\"#]*\)['\"]\{0,1\}[[:space:]]*$/\1/p" "$_dpf_file" |
    head -n 1 |
    sed 's/[[:space:]]*$//'
  unset _dpf_file
}
