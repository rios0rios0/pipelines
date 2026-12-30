#!/usr/bin/env sh
set -e

# Publishes a JavaScript library to its npm registry, on a tag build, for the `40-delivery` stage of
# the library templates. The project's dependencies are installed already, and Yarn 2+ is signed in.
#
# A version cannot be replaced once published, so everything that can be wrong is checked first:
#
#   - the tag is a version, X.Y.Z with an optional fourth segment. A tag trigger is a glob and cannot
#     say so; any other tag is skipped;
#   - the tag is the version in `package.json`, the one the registry would record;
#   - the tagged commit is on `main`, where the tests ran: a tag build does not run them again;
#   - a package with a private scope names its registry in `publishConfig`. Without it Yarn sends the
#     package, and the scope's token, to the public one;
#   - `yarn pack:check` passes: the project's own build, and its checks of what would be shipped.
#
# `private: true` in `package.json` is npm's own way to say "never published", and is skipped too. A
# template repository sets it, so that only the projects made from it publish.

# package_json <path>: the value at a jq path of package.json, empty when it is not set.
package_json() {
  _pj_path="$1"
  jq -r "$_pj_path // \"\"" package.json
}

TAG="${BUILD_SOURCEBRANCH#refs/tags/}"
if ! printf '%s\n' "$TAG" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+([.-][0-9]+)?'; then
  echo "Tag '$TAG' is not a release version; nothing to publish."
  exit 0
fi

PACKAGE="$(package_json '.name')"
PRIVATE="$(package_json '.private')"
if [ "$PRIVATE" = 'true' ]; then
  echo "package.json marks $PACKAGE as private; nothing to publish."
  exit 0
fi

VERSION="$(package_json '.version')"
if [ "$TAG" != "$VERSION" ]; then
  echo "ERROR: tag '$TAG' is not the version in package.json, '$VERSION'." >&2
  exit 1
fi

if ! git merge-base --is-ancestor HEAD origin/main; then
  echo "ERROR: the commit tagged '$TAG' is not on main." >&2
  exit 1
fi

REGISTRY="$(package_json '.publishConfig.registry')"
if [ -n "${NPM_SCOPE:-}" ] && [ -z "$REGISTRY" ]; then
  echo "ERROR: package.json sets no 'publishConfig.registry', so $PACKAGE would go to the public registry." >&2
  exit 1
fi

echo "=== Building and checking $PACKAGE $VERSION ==="
yarn pack:check

echo ""
echo "=== Publishing to ${REGISTRY:-the default registry} ==="
# A re-run of a build that had already published succeeds instead of failing on its own version.
yarn npm publish --tolerate-republish
