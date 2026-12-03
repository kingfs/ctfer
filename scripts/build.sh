#!/usr/bin/env bash
# Build the ctfer image locally.
#
# Pinned versions come from docker/MANIFEST.yaml, the same file the release
# workflow reads; there is no separate versions.env. On arm64 hosts an amd64
# build goes through QEMU and is very slow; prefer the GitHub Actions workflow
# for multi-arch builds.
#
#   ./scripts/build.sh                     # linux/amd64 -> kingfs/ctfer:dev
#   IMAGE=kingfs/ctfer:test PLATFORM=linux/arm64 ./scripts/build.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="${IMAGE:-kingfs/ctfer:dev}"
platform="${PLATFORM:-linux/amd64}"

mapfile -t pins < <(python3 - "${root}/docker/MANIFEST.yaml" <<'PY'
import sys

import yaml

data = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
wanted = {
    "pi": "PI_VERSION",
    "codex": "CODEX_VERSION",
    "dsh": "DSH_VERSION",
    "pnpm": "PNPM_VERSION",
    "rea": "REA_VERSION",
    "craft-anything": "CRAFT_VERSION",
    "go": "GO_VERSION",
}
found: dict[str, str] = {}
for body in (data.get("categories") or {}).values():
    for component in body.get("components") or []:
        arg = wanted.get(str(component.get("name", "")))
        if arg:
            found[arg] = str(component.get("version", ""))
missing = sorted(set(wanted.values()) - set(found))
if missing:
    sys.exit("MANIFEST.yaml is missing: " + ", ".join(missing))
for arg in wanted.values():
    print(f"{arg}={found[arg]}")
PY
)

args=()
for pin in "${pins[@]}"; do
  args+=(--build-arg "${pin}")
done

exec docker buildx build \
  --platform "${platform}" \
  --load \
  --tag "${image}" \
  "${args[@]}" \
  "${root}/docker" \
  "$@"
