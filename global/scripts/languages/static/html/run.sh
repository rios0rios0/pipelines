#!/usr/bin/env sh

# Validate every HTML file of a static site with html-validate. A project's own
# `.htmlvalidate.json`, at its root, replaces the default configuration.

. "$(dirname "$(realpath "$0")")/../common.sh"
TOOL_NAME="html-validate" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
static_require_site

static_install "$HTML_VALIDATE_SPEC" || exit 1

config="$SCRIPTS_DIR/global/scripts/languages/static/html/.htmlvalidate.json"
[ -f ".htmlvalidate.json" ] && config=".htmlvalidate.json"

if [ -z "$(find "$STATIC_SITE_DIRECTORY" -type f -name '*.html' -print -quit)" ]; then
  echo "ERROR: '$STATIC_SITE_DIRECTORY' holds no HTML file." >&2
  exit 1
fi

echo "Validating the HTML of '$STATIC_SITE_DIRECTORY' ($HTML_VALIDATE_SPEC)..."
find "$STATIC_SITE_DIRECTORY" -type f -name '*.html' -exec \
  "$STATIC_TOOLS/node_modules/.bin/html-validate" --config "$config" \
  --formatter "stylish,json=$REPORT_PATH/html-validate.json" {} + || exit 1
echo "The HTML is valid."
