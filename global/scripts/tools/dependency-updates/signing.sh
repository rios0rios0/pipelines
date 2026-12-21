#!/usr/bin/env sh
# Decide how the scheduled pull request's commit is signed, and prepare git to sign it.
#
# Usage:
#   signing.sh <repository-dir> <key-dir>
#
# Environment:
#   DEPENDENCY_UPDATES_TOKEN        the personal access token the pull request is opened with;
#                                   empty when the job's own token opens it
#   DEPENDENCY_UPDATES_SIGNING_KEY  the SSH signing key of that token's owner: an OpenSSH private
#                                   key without a passphrase, its public half one of the owner's
#                                   signing keys on GitHub (optional)
#   GITHUB_ACTOR, GITHUB_ACTOR_ID   who started the run, for the action's default author
#
# Prints, for `$GITHUB_OUTPUT`:
#   sign-commits=true|false  `true` has GitHub sign the commit through its API, which it does for
#                            the job's own token and for a GitHub App's; `false` commits through
#                            git, signed with the key
#   committer=Name <email>   who the commit names: the key's owner when the key signs it, the
#   author=Name <email>      action's own defaults otherwise -- it parses both even when
#                            `sign-commits` makes it ignore them
#
# Why: `peter-evans/create-pull-request` never signs for a personal access token, so the pull
# request a token opened carried an unsigned commit, and a rule requiring signed commits held it
# until somebody bypassed the rule. Given the key, git signs the commit as the token's owner, and
# GitHub verifies it against the signing keys that owner registered.
#
# The key is written under <key-dir>, which must lie outside <repository-dir>: the pull request
# step runs `git add -A` there, and would commit a key it found.
#
# Exit codes:
#   0  ready: the lines above were printed
#   1  the key cannot sign a commit GitHub will verify -- it is not a passphrase-free OpenSSH
#      private key, or not a signing key of the token's owner -- or the owner could not be read.
#      An unverified commit is held exactly like an unsigned one, so the step fails rather than
#      opening the pull request either way.

set -u

DEFAULT_COMMITTER='github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>'

notice() { printf '::notice::%s\n' "$1" >&2; }
warn() { printf '::warning::%s\n' "$1" >&2; }
die() {
  printf '::error::%s\n' "$1" >&2
  exit 1
}

# `gh api <path>` with the token in the environment, never on the command line, asked three times
# so a gateway blip is not a failed run. Only the answer that succeeded is printed: `gh api` writes
# an error's body to stdout too, and a failed attempt's body before the good one would not parse.
# SIGNING_RETRY_DELAY (seconds, default 2) is multiplied by the attempt number.
api_get() {
  attempt=1
  while :; do
    if response="$(GH_TOKEN="$DEPENDENCY_UPDATES_TOKEN" gh api "$1")"; then
      printf '%s\n' "$response"
      return 0
    fi
    [ "$attempt" -ge 3 ] && return 1
    sleep $((${SIGNING_RETRY_DELAY:-2} * attempt))
    attempt=$((attempt + 1))
  done
}

# The lines GitHub's own signing takes: the action ignores the identity then, but reads it.
print_github_signs() {
  actor="${GITHUB_ACTOR:-github-actions[bot]}"
  actor_id="${GITHUB_ACTOR_ID:-41898282}"
  printf 'sign-commits=true\n'
  printf 'committer=%s\n' "$DEFAULT_COMMITTER"
  printf 'author=%s <%s+%s@users.noreply.github.com>\n' "$actor" "$actor_id" "$actor"
}

[ "$#" -eq 2 ] || die 'usage: signing.sh <repository-dir> <key-dir>'
repository="$1"
key_dir="$2"
[ -d "$repository" ] || die "the repository directory '$repository' does not exist"

if [ -z "${DEPENDENCY_UPDATES_TOKEN:-}" ]; then
  if [ -n "${DEPENDENCY_UPDATES_SIGNING_KEY:-}" ]; then
    warn "'dependency_updates_signing_key' is ignored without 'dependency_updates_token': the job's own token opens the pull request, and GitHub signs its commits itself."
  fi
  print_github_signs
  exit 0
fi

if [ -z "${DEPENDENCY_UPDATES_SIGNING_KEY:-}" ]; then
  notice "The pull request's commit is unsigned: GitHub signs commits only for a bot's token, never for 'dependency_updates_token'. Pass 'dependency_updates_signing_key', the SSH signing key of that token's owner, to sign it."
  print_github_signs
  exit 0
fi

for tool in gh git jq ssh-keygen; do
  command -v "$tool" > /dev/null 2>&1 || die "'$tool' is needed to sign the pull request's commit and is not installed"
done

umask 077
mkdir -p "$key_dir" || die "cannot create the key directory '$key_dir'"
repository_path="$(cd "$repository" && pwd -P)" || die "cannot resolve '$repository'"
key_dir_path="$(cd "$key_dir" && pwd -P)" || die "cannot resolve '$key_dir'"
case "$key_dir_path/" in
  "$repository_path"/*)
    die "refusing to write the signing key inside the repository ('$key_dir_path'), where the pull request step would commit it"
    ;;
  *) ;;
esac

key="$key_dir_path/signing_key"
# From here on, a failure takes the key with it: nothing after this step may sign with it.
fail() {
  failure="$1"
  rm -f "$key"
  die "$failure"
}

# An OpenSSH private key must end with a newline, which a pasted secret often lacks, and
# ssh-keygen cannot parse the carriage returns a secret pasted on Windows carries.
printf '%s\n' "$DEPENDENCY_UPDATES_SIGNING_KEY" | tr -d '\r' > "$key" || fail "cannot write the signing key to '$key'"
chmod 600 "$key" || fail "cannot restrict the signing key to its owner"

# `-P ''` and the closed stdin keep ssh-keygen from prompting: a key that needs a passphrase
# fails here instead of hanging the job.
if ! public_key="$(ssh-keygen -y -P '' -f "$key" < /dev/null 2> /dev/null)"; then
  fail "'dependency_updates_signing_key' is not a passphrase-free OpenSSH private key. Store the whole private key file, as written by: ssh-keygen -t ed25519 -N '' -f signing_key"
fi
public_key="$(printf '%s\n' "$public_key" | awk 'NR == 1 { print $1 " " $2 }')"

owner="$(api_get user)" || fail "cannot read the owner of 'dependency_updates_token' from the GitHub API"
login="$(printf '%s' "$owner" | jq -r '.login // empty')"
user_id="$(printf '%s' "$owner" | jq -r '.id // empty')"
name="$(printf '%s' "$owner" | jq -r '.name // empty')"
case "$login" in
  '' | *[!A-Za-z0-9-]*) fail "the GitHub API named no usable login for the owner of 'dependency_updates_token'" ;;
  *) ;;
esac
case "$user_id" in
  '' | *[!0-9]*) fail "the GitHub API named no numeric id for '$login'" ;;
  *) ;;
esac
# The action parses `Name <email>` and refuses a blank name, so a display name it could misread,
# or none, gives way to the login. A control character -- a newline above all -- would also split
# the `$GITHUB_OUTPUT` line it is written on.
case "$name" in
  *'<'* | *'>'* | *[[:cntrl:]]*) name="$login" ;;
  *) ;;
esac
case "$name" in
  *[![:space:]]*) ;;
  *) name="$login" ;;
esac

registered="$(api_get "users/$login/ssh_signing_keys?per_page=100")" ||
  fail "cannot read the signing keys of '$login' from the GitHub API"
if ! printf '%s' "$registered" | jq -r '.[].key' | awk '{ print $1 " " $2 }' | grep -qxF "$public_key"; then
  fail "'dependency_updates_signing_key' is not a signing key of '$login', who owns 'dependency_updates_token', so GitHub would show its commits as unverified. Add its public half to that account as a Signing Key (Settings > SSH and GPG keys > New SSH key)."
fi

if ! { git -C "$repository" config gpg.format ssh &&
  git -C "$repository" config user.signingkey "$key" &&
  git -C "$repository" config commit.gpgsign true; }; then
  fail "cannot configure git in '$repository' to sign with the key"
fi

# GitHub verifies an SSH signature against the account a verified email of the committer belongs
# to, and the no-reply address is always one: the owner's public email may be unset or private.
identity="$name <$user_id+$login@users.noreply.github.com>"
printf 'sign-commits=false\n'
printf 'committer=%s\n' "$identity"
printf 'author=%s\n' "$identity"
