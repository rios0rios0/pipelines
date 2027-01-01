#!/usr/bin/env sh
# Uploads the CycloneDX BOM at $PREFIX$REPORT_PATH/bom.json to Dependency-Track.
# Set DEBUG=1 to print curl validation logs (URL and form params).
#
# WORKS ON DEPENDENCY-TRACK 4.14.x AND 5.0.x WITH ONE CODE PATH. That is a
# verified finding, not an assumption, and it is recorded here so the next
# person does not add version detection this does not need. Read against the
# `5.0.5` tag of `DependencyTrack/dependency-track` (whose tree moved to
# `apiserver/src/main/java/...`, which is why the file looks absent at the 4.x
# path):
#
#   - `BomResource` is still `@Path("/v1/bom")`. v5 does add a `resources/v2`
#     package, but it holds no BOM resource -- uploads stay on v1.
#   - The multipart form parameters are IDENTICAL: `project`, `autoCreate`,
#     `projectName`, `projectVersion`, `projectTags`, `parentName`,
#     `parentVersion`, `parentUUID`, `isLatest`, `bom`.
#   - Authentication is still the `X-Api-Key` header
#     (`alpine.server.auth.ApiKeyAuthenticationService`).
#
# One model change DOES land in v5 and is called out because it bites anything
# that READS a project back: the `ACTIVE` column became `INACTIVE_SINCE`
# (a nullable timestamp, `READ_ONLY` in the schema), with `isActive()` kept as
# a derived accessor. Nothing here reads a project, so nothing here changes.

bomFile="$PREFIX$REPORT_PATH/bom.json"
moduleBomDir="$PREFIX$REPORT_PATH/modules"

# Which layout the generator wrote. `bom.json` is one project, as it always was.
# A repository with no Go module at its root and several below it gets one BOM
# per module instead, at `modules/<module directory>/bom.json` (KI-08): each is
# uploaded as a project of its own, named after its module path like any other
# BOM, under a project for the repository (see "One project per module" below).
#
# Skip the upload cleanly when no CycloneDX BOM was produced. This happens
# for consumers without a language-specific BOM generator. Without this
# guard `jq`/`curl` would error on the missing file and red the job.
if [ -f "$bomFile" ]; then
  layout='single'
elif [ -d "$moduleBomDir" ] && [ -n "$(find "$moduleBomDir" -type f -name bom.json | head -n 1)" ]; then
  layout='modules'
else
  echo "No CycloneDX BOM at $bomFile — skipping Dependency-Track upload."
  exit 0
fi

if [ "$layout" = 'single' ]; then
  # `// empty` rather than a bare path, because `jq -r` prints the STRING `null`
  # for a missing key. That string is a perfectly valid project name, so a BOM
  # without `metadata.component` used to create a project literally called
  # `null` and then keep updating it on every build -- a silent, portfolio-wide
  # mess that no exit code ever reported.
  #
  # The `/` -> `-` normalisation is applied to BOTH sources, not just the
  # BOM-derived one. An override names the SAME project the BOM path would
  # produce, so if `@org/app` becomes `@org-app` from a BOM it has to become
  # `@org-app` from the variable too. Applying it to only one of them lets an
  # override re-open the exact cross-platform split this script exists to close:
  # one platform overriding with `@org/app` and another falling through to the
  # BOM would file one application under two projects, silently, with both
  # uploads returning 200.
  rawProjectName="${DEPENDENCY_TRACK_PROJECT_NAME:-$(jq -r '.metadata.component.name // empty' "$bomFile")}"
  projectName=$(printf '%s' "$rawProjectName" | sed 's|/|-|g')
  if [ -z "$projectName" ]; then
    echo "ERROR: $bomFile has no .metadata.component.name." >&2
    echo "       Dependency-Track identifies a project by (name, version), so an" >&2
    echo "       upload without a name cannot be attributed to anything. Fix the" >&2
    echo "       BOM generator, or set DEPENDENCY_TRACK_PROJECT_NAME explicitly." >&2
    exit 1
  fi

  # A missing version is NOT fatal. Dependency-Track trims an empty
  # `projectVersion` to null and keeps a single versionless project, which is a
  # stable identity that every build updates -- strictly better than the old
  # behaviour of creating one project pinned to the literal version `null`.
  projectVersion="${DEPENDENCY_TRACK_PROJECT_VERSION:-$(jq -r '.metadata.component.version // empty' "$bomFile")}"
  if [ -z "$projectVersion" ]; then
    echo "WARNING: $bomFile has no .metadata.component.version — uploading as a versionless project." >&2
  fi

fi

# --- One project per module ----------------------------------------------------
#
# The module projects are created under a project for the repository, so they
# stay together in the portfolio. It is named after the repository --
# `DEPENDENCY_TRACK_PROJECT_NAME` when set, as it names "this repository's
# project" for a single BOM, else the CI platform's repository name, else the
# directory's -- and normalised like any other name. It is versionless: a stable
# home under which every version of every module is a child, which is the shape
# a collection project aggregating its latest children reads.
#
# Every module BOM is checked BEFORE anything is uploaded: a missing name would
# create a project called nothing, and two modules declaring the same module
# path would silently overwrite each other's inventory.
dt_repository_name() {
  if [ -n "${DEPENDENCY_TRACK_PROJECT_NAME:-}" ]; then
    printf '%s' "$DEPENDENCY_TRACK_PROJECT_NAME"
  elif [ -n "${BUILD_REPOSITORY_NAME:-}" ]; then
    printf '%s' "$BUILD_REPOSITORY_NAME"
  elif [ -n "${CI_PROJECT_NAME:-}" ]; then
    printf '%s' "$CI_PROJECT_NAME"
  elif [ -n "${GITHUB_REPOSITORY:-}" ]; then
    printf '%s' "${GITHUB_REPOSITORY##*/}"
  elif _dt_top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$_dt_top" ]; then
    basename "$_dt_top"
  else
    basename "$(pwd)"
  fi
}

if [ "$layout" = 'modules' ]; then
  moduleBoms="$(find "$moduleBomDir" -type f -name bom.json | sort)"
  repositoryName=$(dt_repository_name | sed 's|/|-|g')
  moduleNames=''
  # A here-document rather than a pipe, so the loop runs in this shell: its
  # `exit` ends the script and `moduleNames` survives it. Paths may hold spaces.
  while IFS= read -r moduleBom; do
    moduleName=$(jq -r '.metadata.component.name // empty' "$moduleBom" | sed 's|/|-|g')
    if [ -z "$moduleName" ]; then
      echo "ERROR: $moduleBom has no .metadata.component.name." >&2
      echo "       Every module is uploaded as the project its module path names, so a" >&2
      echo "       BOM without one cannot be attributed to anything. Fix the generator." >&2
      exit 1
    fi
    if printf '%s\n' "$moduleNames" | grep -qxF -- "$moduleName"; then
      echo "ERROR: two modules both declare '$moduleName' (the second is $moduleBom)." >&2
      echo "       Each would overwrite the other's inventory in Dependency-Track. Give" >&2
      echo "       every module of the repository its own module path." >&2
      exit 1
    fi
    moduleNames="$moduleNames$moduleName
"
  done <<EOF
$moduleBoms
EOF
  if [ -z "$repositoryName" ]; then
    echo "ERROR: could not name the repository's project; set DEPENDENCY_TRACK_PROJECT_NAME." >&2
    exit 1
  fi
fi

# normalize base URL (strip trailing slash and trailing /api to avoid /api/api)
baseUrl="${DEPENDENCY_TRACK_HOST_URL%/}"
baseUrl="${baseUrl%/api}"
bomUploadUrl="$baseUrl/api/v1/bom"

# --- Which ref is this, and what may it do? --------------------------------
#
# Two separate questions, deliberately, because only one of them can be
# answered on every platform:
#
#   dt_is_release_ref     -- is this the default branch or a tag? Answerable on
#                            GitLab (which publishes CI_DEFAULT_BRANCH) and for
#                            tags everywhere. NOT answerable for a branch build
#                            on Azure DevOps or GitHub Actions unless the caller
#                            says what the default branch is.
#   dt_is_pull_request    -- is this a merge/pull request? Answerable on all
#                            three from an unambiguous ref shape.
#
# The asymmetry is not laziness. Azure DevOps publishes NO variable carrying the
# repository's default branch: `Build.Repository.*` is Name, Uri, Provider, ID,
# LocalPath, Clean, Tfvc.Workspace and Git.SubmoduleCheckout, and nothing else
# (checked against Microsoft's predefined-variables reference, not assumed --
# an earlier draft of this script used `Build.Repository.DefaultBranch`, which
# does not exist, so the comparison would have been against an empty string and
# every Azure upload would have silently stopped). GitHub Actions exposes the
# default branch only through the `github.event.repository` context, not the
# environment.
#
# DEPENDENCY_TRACK_DEFAULT_BRANCH supplies it where the platform cannot.

# Is this ref a merge/pull request? Positively identifiable everywhere.
dt_is_pull_request() {
  [ -n "${CI_MERGE_REQUEST_IID:-}" ] && return 0
  case "${BUILD_SOURCEBRANCH:-}" in refs/pull/*) return 0 ;; *) ;; esac
  case "${GITHUB_REF:-}" in refs/pull/*) return 0 ;; *) ;; esac
  [ "${BUILD_REASON:-}" = 'PullRequest' ] && return 0
  return 1
}

# Is this ref one whose BOM represents a release? Returns 1 when it is not, and
# also when it simply cannot be told -- the caller treats "unknown" as "not
# latest", which withholds a flag rather than moving one.
dt_is_release_ref() {
  dt_is_pull_request && return 1

  # Tags are unambiguous on all three platforms.
  [ -n "${CI_COMMIT_TAG:-}" ] && return 0
  case "${BUILD_SOURCEBRANCH:-}" in refs/tags/*) return 0 ;; *) ;; esac
  case "${GITHUB_REF:-}" in refs/tags/*) return 0 ;; *) ;; esac

  # GitLab publishes the default branch, so a branch build is decidable.
  if [ -n "${CI_COMMIT_BRANCH:-}" ] && [ -n "${CI_DEFAULT_BRANCH:-}" ]; then
    [ "$CI_COMMIT_BRANCH" = "$CI_DEFAULT_BRANCH" ] && return 0
    return 1
  fi

  # Elsewhere, only if the caller told us. Both the bare name (`main`) and the
  # full ref (`refs/heads/main`) are accepted so a consumer can paste whichever
  # their platform hands them.
  if [ -n "${DEPENDENCY_TRACK_DEFAULT_BRANCH:-}" ]; then
    _want="${DEPENDENCY_TRACK_DEFAULT_BRANCH#refs/heads/}"
    for _ref in "${BUILD_SOURCEBRANCH:-}" "${GITHUB_REF:-}" "${CI_COMMIT_BRANCH:-}"; do
      [ -n "$_ref" ] || continue
      [ "${_ref#refs/heads/}" = "$_want" ] && return 0
    done
    return 1
  fi

  return 1
}

# A merge/pull request must not create a project.
#
# `(name, version)` IS a project's identity, so an upload from a branch whose
# version file has already been bumped creates that version's project BEFORE
# the merge — and if the merge never happens, the project stays forever. This
# is the single largest contributor to portfolio sprawl and it is gated HERE,
# in the one shared script, rather than in each platform's YAML: a consumer
# pinned to an older template revision still gets the fix, and it is the only
# form of the rule that `make test ONLY=dependency-track` can exercise offline.
#
# Only a POSITIVELY identified pull request is skipped. A branch build that
# cannot be classified still uploads, because "I could not tell" must not
# silently mean "nothing was recorded".
if dt_is_pull_request && [ "${DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST:-false}" != 'true' ]; then
  echo "Merge/pull request build — skipping Dependency-Track upload."
  echo "  A pull request's BOM would create a permanent project for a version that may never merge."
  echo "  Set DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST=true to upload anyway."
  exit 0
fi

# Whether this upload claims the "latest version" flag.
#
# WHY THIS IS NOT UNCONDITIONALLY TRUE ANY MORE. `isLatest` is what a collection
# project with `AGGREGATE_LATEST_VERSION_CHILDREN` reads its metrics from, and at
# most one version per name can carry it. Asserting it from every pipeline run
# meant a build of an OLD version silently moved the flag backwards, and the
# parent then aggregated a stale child — reporting a risk score that was simply
# the wrong version's. Nothing errors when that happens.
if [ -n "${DEPENDENCY_TRACK_IS_LATEST:-}" ]; then
  isLatest="$DEPENDENCY_TRACK_IS_LATEST"
elif dt_is_release_ref; then
  isLatest='true'
else
  isLatest='false'
fi

# The API key goes in through a curl config file on STDIN, never on argv.
#
# `-H "X-Api-Key: $DEPENDENCY_TRACK_TOKEN"` builds a byte-identical request, but
# argv is world-readable through `ps` and `/proc/<pid>/cmdline` for the lifetime
# of the process — which on a shared or self-hosted runner means any other job
# on that host. This is the same reasoning that keeps the token off argv in
# `global/scripts/deploy/render/run.sh` (`curl --config -`) and the NVD key off
# argv in the Dependency-Check runner (`-DnvdApiKeyEnvironmentVariable`).
#
# Backslashes and double quotes are escaped because curl parses a double-quoted
# config value with C-style escapes; an unescaped one would truncate the header.
# A line break in the token is rejected outright rather than escaped. curl's
# config format is LINE-based, so a newline ends the `header = "..."` directive
# no matter how the value is quoted, and everything after it is parsed as a
# further directive -- `output = ...` to redirect the response, another
# `header = ...` to tamper with the request. Escaping `\` and `"` (below) does
# not close that: those are within-line concerns. No legitimate Dependency-Track
# API key contains a line break, so the safe handling is to refuse and say why.
# Same raw-vs-clean byte comparison the NVD key sanitiser uses, which catches a
# CR as well as an LF.
rawTokenLen=$(printf '%s' "${DEPENDENCY_TRACK_TOKEN:-}" | wc -c | tr -d ' ')
cleanTokenLen=$(printf '%s' "${DEPENDENCY_TRACK_TOKEN:-}" | tr -d '\r\n' | wc -c | tr -d ' ')
if [ "$rawTokenLen" != "$cleanTokenLen" ]; then
  echo "ERROR: DEPENDENCY_TRACK_TOKEN contains a line break." >&2
  echo "       The key is passed to curl through its line-based config format, so" >&2
  echo "       a newline would terminate the header directive and let the rest of" >&2
  echo "       the value be parsed as further curl directives. Check the secret" >&2
  echo "       for a trailing newline picked up by the secret store." >&2
  exit 1
fi

escapedToken=$(printf '%s' "${DEPENDENCY_TRACK_TOKEN:-}" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')

# --- A server that is briefly away is retried --------------------------------
#
# A Dependency-Track instance that is restarting answers for a few minutes with
# nothing a client can act on: no HTTP response at all (`000`, a refused or
# reset connection), `502`/`503`/`504` from the proxy in front of it, or `521`
# from Cloudflare ("origin down"). On 2026-10-21 a consuming organisation's
# instance and the SonarQube server beside it, both behind Cloudflare, went away
# together for about two minutes: the upload that reached Dependency-Track then
# was answered `521`, the analyses that reached SonarQube failed too, and the
# next run of each one reached its server without trouble. The upload is an
# upsert keyed by `(projectName, projectVersion)`, so sending it again is safe.
#
# Only those answers are retried, plus `408` and `429`, which ask for exactly
# that. Anything else -- `400` for a BOM the server will not take, `401`/`403`
# for the key, `404` for a missing collection parent -- would be the same on
# every attempt, so it fails at once. The wait grows with each attempt (one
# delay, then two, then three...): the defaults keep trying for five minutes,
# long enough to ride out a restart, and a server that is still away after that
# fails the job as before. A value that is not an integer falls back to the
# default with a warning, as the Semgrep probe's knobs do: the loop exists for
# resilience, so a typo must not be able to end it early or hang it.
uploadAttempts="${DEPENDENCY_TRACK_ATTEMPTS:-5}"
case "$uploadAttempts" in
  '' | *[!0-9]* | 0)
    echo "WARNING: DEPENDENCY_TRACK_ATTEMPTS='$uploadAttempts' is not an integer >= 1; using 5." >&2
    uploadAttempts=5
    ;;
  *) ;;
esac
uploadRetryDelay="${DEPENDENCY_TRACK_RETRY_DELAY:-30}"
case "$uploadRetryDelay" in
  '' | *[!0-9]*)
    echo "WARNING: DEPENDENCY_TRACK_RETRY_DELAY='$uploadRetryDelay' is not an integer >= 0; using 30." >&2
    uploadRetryDelay=30
    ;;
  *) ;;
esac

responseFile="${TMPDIR:-/tmp}/dependency-track-response.$$"

# Capture the HTTP status and response body instead of `curl --fail`, which
# hides Dependency-Track's error message and leaves only a bare
# `curl: (22) ... 400` in the log. On failure the body is echoed so the
# actual rejection reason is visible in the pipeline output.
# TLS certificate verification is ON by default so the API key (sent in the
# `X-Api-Key` header) cannot be captured via a MITM. Set
# DEPENDENCY_TRACK_INSECURE=1 to skip verification for a DT endpoint with a
# self-signed / private-CA certificate (prefer trusting the CA on the agent).
# `set --` builds every flag as a quoted positional (no word-splitting), which
# is also what keeps a project name containing a space intact.
#
# dt_upload <bom file> <project name> <project version> <isLatest> <parent name> <parent version> [collection-ok]
#
# Returns 0 once the server took the BOM, 1 when it refused it or stayed away,
# with its answer printed. `collection-ok` accepts one refusal as success: the
# repository's project that the module projects live under is created by an
# upload of a component-free BOM, and if someone has since turned it into a
# collection project the server answers `400 BOM cannot be uploaded to a
# collection project.` -- which means it exists, the one thing that upload asks.
dt_upload() {
  _dtu_file="$1"
  _dtu_name="$2"
  _dtu_version="$3"
  _dtu_latest="$4"
  _dtu_parent="$5"
  _dtu_parent_version="$6"
  _dtu_collection_ok="${7:-}"

  set --
  if [ -n "${DEPENDENCY_TRACK_INSECURE:-}" ]; then
    set -- "$@" --insecure
  fi

  # Upload via the projectName + projectVersion + autoCreate path (an
  # idempotent upsert). Dependency-Track's `/api/v1/bom` treats `project`
  # (a project UUID) and `projectName`/`projectVersion` as MUTUALLY EXCLUSIVE
  # — since 4.12 a request carrying both is rejected with HTTP 400. The
  # previous implementation looked up the existing project's UUID and then
  # POSTed it *together with* `projectVersion`, so every build after the
  # project's first upload failed with 400 (the UUID lookup only misses on
  # the very first run, which is why the job was "always breaking"). Sending
  # only `projectName` + `projectVersion` with `autoCreate=true` creates the
  # project on the first upload and updates it on every subsequent one.
  #
  # Every text field goes as `--form-string`, never `-F`: curl reads a `-F` value
  # that starts with `@` or `<` as a FILE to attach, so the project name of a
  # scoped npm package (`@org/app`, normalised to `@org-app`) made curl look for a
  # file called `org-app`, exit 26 before sending anything, and the upload retry
  # as an unreachable server for five minutes before failing. `--form-string`
  # sends the value as it is; only the BOM itself is a file.
  set -- "$@" \
    --form-string "projectName=$_dtu_name" \
    --form-string "projectVersion=$_dtu_version" \
    --form-string 'autoCreate=true' \
    --form-string "isLatest=$_dtu_latest"

  # Optional collection parent.
  #
  # READ THIS BEFORE RELYING ON IT. `BomResource.uploadBom` resolves and attaches
  # the parent ONLY inside its `if (project == null && autoCreate)` branch — the
  # same in 4.14 and in 5.0.5, checked in both. For a project that ALREADY exists
  # both `parentName` and `parentVersion` are read and then ignored: no error, no
  # warning, no field in the response to notice. So these fields parent the
  # projects this pipeline creates from here on, and can never re-parent one that
  # is already in the portfolio. Adopting an existing portfolio needs
  # `PATCH /api/v1/project/{uuid}` from an administrative job, not this script.
  #
  # The parent must exist before the first child upload; a missing one is
  # answered with HTTP 404 `The parent project could not be found.` even with
  # `autoCreate=true`.
  if [ -n "$_dtu_parent" ]; then
    set -- "$@" --form-string "parentName=$_dtu_parent"
    if [ -n "$_dtu_parent_version" ]; then
      set -- "$@" --form-string "parentVersion=$_dtu_parent_version"
    fi
  fi

  set -- "$@" -F "bom=@$_dtu_file"

  [ -n "${DEBUG:-}" ] && echo "[DEBUG] POST bom: url=$bomUploadUrl projectName=$_dtu_name projectVersion=$_dtu_version isLatest=$_dtu_latest parentName=${_dtu_parent:-<none>} bomFile=$_dtu_file" >&2

  uploadAttempt=1
  while :; do
    httpStatus=$(printf 'header = "X-Api-Key: %s"\n' "$escapedToken" | curl --config - "$@" --silent --show-error \
      --output "$responseFile" --write-out '%{http_code}' \
      --request POST "$bomUploadUrl")
    # `--write-out` always prints a status; `000` means curl never received an
    # HTTP response (DNS/TLS/connection failure).
    httpStatus="${httpStatus:-000}"

    if [ "$httpStatus" -ge 200 ] && [ "$httpStatus" -lt 300 ]; then
      echo "Uploaded BOM to Dependency-Track (projectName=$_dtu_name projectVersion=$_dtu_version isLatest=$_dtu_latest, HTTP $httpStatus)."
      rm -f "$responseFile"
      return 0
    fi

    if [ -n "$_dtu_collection_ok" ] && [ "$httpStatus" = '400' ] \
      && grep -q 'cannot be uploaded to a collection project' "$responseFile" 2>/dev/null; then
      echo "Dependency-Track keeps $_dtu_name as a collection project; its modules are uploaded under it."
      rm -f "$responseFile"
      return 0
    fi

    case "$httpStatus" in
      000 | 408 | 429 | 5??) retryable='true' ;;
      *) retryable='false' ;;
    esac
    if [ "$retryable" = 'false' ] || [ "$uploadAttempt" -ge "$uploadAttempts" ]; then
      if [ "$retryable" = 'true' ]; then
        echo "ERROR: Dependency-Track answered HTTP $httpStatus on all $uploadAttempts attempts of the BOM upload. Response body:" >&2
      else
        echo "ERROR: Dependency-Track rejected the BOM upload (HTTP $httpStatus). Response body:" >&2
      fi
      [ -s "$responseFile" ] && sed 's/^/  | /' "$responseFile" >&2
      rm -f "$responseFile"
      return 1
    fi

    uploadWait=$((uploadAttempt * uploadRetryDelay))
    echo "Dependency-Track answered HTTP $httpStatus to the BOM upload (attempt $uploadAttempt of $uploadAttempts), an answer a restarting or unreachable server gives; retrying in ${uploadWait}s." >&2
    sleep "$uploadWait"
    uploadAttempt=$((uploadAttempt + 1))
  done
}

if [ "$layout" = 'single' ]; then
  dt_upload "$bomFile" "$projectName" "$projectVersion" "$isLatest" \
    "${DEPENDENCY_TRACK_PARENT_NAME:-}" "${DEPENDENCY_TRACK_PARENT_VERSION:-}"
  exit $?
fi

# One project per module. The repository's project comes first, because a child
# naming a parent that does not exist is answered `404 The parent project could
# not be found.` even with `autoCreate=true`. It is created, or kept, by uploading
# a BOM with no component, so it holds nothing of its own; it is created under
# DEPENDENCY_TRACK_PARENT_NAME when that is set, as any project this pipeline
# creates is, and it never claims `isLatest`. Then every module is uploaded under
# it, each with its own module path and version and the `isLatest` of this build.
# A module the server refuses does not stop the others; the job fails at the end.
repositoryBom="${TMPDIR:-/tmp}/dependency-track-repository.$$.json"
jq -n --arg name "$repositoryName" \
  '{bomFormat: "CycloneDX", specVersion: "1.6", version: 1, metadata: {component: {type: "application", name: $name}}}' \
  > "$repositoryBom"
echo "Uploading $(printf '%s\n' "$moduleBoms" | grep -c .) module BOM(s) under the repository's project $repositoryName."
if ! dt_upload "$repositoryBom" "$repositoryName" '' 'false' \
  "${DEPENDENCY_TRACK_PARENT_NAME:-}" "${DEPENDENCY_TRACK_PARENT_VERSION:-}" collection-ok; then
  rm -f "$repositoryBom"
  echo "ERROR: the repository's project $repositoryName could not be created, so no module was uploaded." >&2
  exit 1
fi
rm -f "$repositoryBom"

failedModules=''
while IFS= read -r moduleBom; do
  moduleName=$(jq -r '.metadata.component.name // empty' "$moduleBom" | sed 's|/|-|g')
  moduleVersion="${DEPENDENCY_TRACK_PROJECT_VERSION:-$(jq -r '.metadata.component.version // empty' "$moduleBom")}"
  if [ -z "$moduleVersion" ]; then
    echo "WARNING: $moduleBom has no .metadata.component.version — uploading as a versionless project." >&2
  fi
  if ! dt_upload "$moduleBom" "$moduleName" "$moduleVersion" "$isLatest" "$repositoryName" ''; then
    failedModules="$failedModules $moduleName"
  fi
done <<EOF
$moduleBoms
EOF
if [ -n "$failedModules" ]; then
  echo "ERROR: Dependency-Track did not take the BOM of:$failedModules" >&2
  exit 1
fi
