#!/usr/bin/env bash
# Install the three agent harnesses at the versions pinned in MANIFEST.yaml.
#
# The release workflow reads the manifest and passes the versions down as build
# args. Versions are required: an empty value must fail the build instead of
# silently installing "latest".
set -euo pipefail

: "${PI_VERSION:?PI_VERSION is required (from docker/MANIFEST.yaml)}"
: "${CODEX_VERSION:?CODEX_VERSION is required (from docker/MANIFEST.yaml)}"
: "${DSH_VERSION:?DSH_VERSION is required (from docker/MANIFEST.yaml)}"

printf '\n==> Agent harnesses (pi=%s codex=%s dsh=%s)\n' \
  "${PI_VERSION}" "${CODEX_VERSION}" "${DSH_VERSION}"

npm install -g --no-fund --no-audit --loglevel=error \
  --fetch-retries=5 \
  --fetch-retry-mintimeout=20000 \
  --fetch-retry-maxtimeout=120000 \
  "@earendil-works/pi-coding-agent@${PI_VERSION}" \
  "@openai/codex@${CODEX_VERSION}" \
  "@deepseek-ai/dsh@${DSH_VERSION}"

npm cache clean --force >/dev/null 2>&1 || true
