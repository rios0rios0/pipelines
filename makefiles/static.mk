# static.mk -- Targets of a site made of plain files (lint, test): HTML and CSS, no build.
#
# Usage: Add the following to your project's Makefile:
#   SCRIPTS_DIR ?= $(HOME)/Development/github.com/rios0rios0/pipelines
#   -include $(SCRIPTS_DIR)/makefiles/common.mk
#   -include $(SCRIPTS_DIR)/makefiles/static.mk
#
# Targets provided: lint, test
#
# Variables: STATIC_SITE_DIRECTORY     the folder that is published (default: `public`)
#            STATIC_PRODUCTION_URL     the site's public address
#            STATIC_NOINDEX_ADDRESSES  the addresses that must keep search engines out; while the
#                                      public one is among them, so must the folder
#            STATIC_LIGHTHOUSE_FLOORS  see `lighthouse_floors` in static.yaml
#            STATIC_BROWSER            a Chromium executable to use instead of Docker
#
# CODEQL_LANGUAGE is not set: HTML and CSS are no language of CodeQL. A project whose tests are
# written in one sets it, and SEMGREP_LANGUAGE, itself.
#
# Prerequisites: Node.js, and Docker for `test` unless STATIC_BROWSER is set.

SEMGREP_LANGUAGE ?= none
STATIC_SITE_DIRECTORY ?= public
export STATIC_SITE_DIRECTORY STATIC_PRODUCTION_URL STATIC_NOINDEX_ADDRESSES \
  STATIC_LIGHTHOUSE_FLOORS STATIC_BROWSER

.PHONY: lint test

lint:
	@$(SCRIPTS_DIR)/global/scripts/languages/static/html/run.sh
	@$(SCRIPTS_DIR)/global/scripts/languages/static/css/run.sh
	@$(SCRIPTS_DIR)/global/scripts/tools/actionlint/run.sh

test:
	@$(SCRIPTS_DIR)/global/scripts/languages/static/browser/run.sh
