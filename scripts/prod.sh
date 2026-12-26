#!/usr/bin/env bash
# Runs a script with the Notion of production. Set these three in the terminal first (export):
# NOTION_TOKEN, NOTION_LINKS_DB_ID, NOTION_BRAIN_DB_ID. For example:
#   bash scripts/prod.sh scripts/add_prompt_to_brain.rb --apply

: "${NOTION_TOKEN:?is missing}" "${NOTION_LINKS_DB_ID:?is missing}" "${NOTION_BRAIN_DB_ID:?is missing}"
docker compose run --rm -e NOTION_TOKEN -e NOTION_LINKS_DB_ID -e NOTION_BRAIN_DB_ID kalavarastash ruby "$@"
