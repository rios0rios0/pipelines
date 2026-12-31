#!/usr/bin/env sh

# Check every stylesheet of a static site with stylelint: unknown properties and values, invalid
# media queries, selectors that match nothing. A project's own `.stylelintrc.json`, at its root,
# replaces the default configuration.

. "$(dirname "$(realpath "$0")")/../common.sh"
TOOL_NAME="stylelint" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
static_require_site

report="$REPORT_PATH/stylelint.json"

if [ -z "$(find "$STATIC_SITE_DIRECTORY" -type f -name '*.css' -print -quit)" ]; then
  echo "'$STATIC_SITE_DIRECTORY' holds no stylesheet, nothing to check."
  echo '[]' > "$report"
  exit 0
fi

static_install "$STYLELINT_SPEC" "$STYLELINT_CONFIG_SPEC" || exit 1

config="$SCRIPTS_DIR/global/scripts/languages/static/css/.stylelintrc.json"
[ -f ".stylelintrc.json" ] && config=".stylelintrc.json"

echo "Checking the CSS of '$STATIC_SITE_DIRECTORY' ($STYLELINT_SPEC)..."
stylelint() {
  "$STATIC_TOOLS/node_modules/.bin/stylelint" --config "$config" \
    --config-basedir "$STATIC_TOOLS" --max-warnings 0 "$@" "$STATIC_SITE_DIRECTORY/**/*.css"
}
stylelint --formatter json --output-file "$report" > /dev/null 2>&1
stylelint --formatter string || exit 1
echo "The CSS is valid."
