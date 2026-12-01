#!/usr/bin/env bash
# Install the three agent harnesses at the versions pinned in versions.env.
#
# Shared by the full Dockerfile and Dockerfile.patch so both build paths install
# exactly the same way. Versions are required: an empty value must fail the
# build instead of silently installing "latest".
set -euo pipefail

: "${PI_VERSION:?PI_VERSION is required (source docker/versions.env)}"
: "${CODEX_VERSION:?CODEX_VERSION is required (source docker/versions.env)}"
: "${DSH_VERSION:?DSH_VERSION is required (source docker/versions.env)}"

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
