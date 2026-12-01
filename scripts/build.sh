#!/usr/bin/env bash
# Build the ctfer image locally. On arm64 hosts this goes through QEMU and is
# very slow; prefer the GitHub Actions workflow for full builds.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="${IMAGE:-kingfs/ctfer:dev}"
platform="${PLATFORM:-linux/amd64}"

set -a
# shellcheck disable=SC1091
. "${root}/docker/versions.env"
set +a

exec docker buildx build \
  --platform "${platform}" \
  --load \
  --tag "${image}" \
  --build-arg GO_VERSION="${GO_VERSION}" \
  --build-arg PI_VERSION="${PI_VERSION}" \
  --build-arg CODEX_VERSION="${CODEX_VERSION}" \
  --build-arg DSH_VERSION="${DSH_VERSION}" \
  --build-arg PNPM_VERSION="${PNPM_VERSION}" \
  --build-arg REA_VERSION="${REA_VERSION}" \
  --build-arg CRAFT_VERSION="${CRAFT_VERSION}" \
  --build-arg BASE_TAG="${BASE_TAG}" \
  "${root}/docker" \
  "$@"
