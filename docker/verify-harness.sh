#!/usr/bin/env bash
# Assert that the agent harnesses installed in the image match the versions and
# npm packages pinned in /opt/ctf/MANIFEST.yaml (the single source of truth).
#
# Used at the end of the image build and by the release smoke test, so a
# partial/rolled-back npm install can never be published silently.
set -euo pipefail

manifest="${CTF_MANIFEST:-/opt/ctf/MANIFEST.yaml}"
if [ ! -f "${manifest}" ]; then
  printf 'MISS manifest (%s)\n' "${manifest}" >&2
  exit 1
fi

# lookup <component> <field> -> a single manifest field value
lookup() {
  python3 - "${manifest}" "$1" "$2" <<'PY'
import sys

import yaml

path, name, field = sys.argv[1:4]
with open(path, encoding="utf-8") as fh:
    data = yaml.safe_load(fh)
for body in (data.get("categories") or {}).values():
    for component in body.get("components") or []:
        if component.get("name") == name:
            print(component.get(field, ""))
            raise SystemExit(0)
raise SystemExit(1)
PY
}

check() {
  local name="$1" cmd="$2" pkg want got path
  pkg="$(lookup "${name}" package)" || {
    printf 'MISS %s (no manifest entry)\n' "${name}" >&2
    return 1
  }
  want="$(lookup "${name}" version)" || true
  if [ -z "${pkg}" ] || [ -z "${want}" ]; then
    printf 'MISS %s (manifest entry lacks package/version)\n' "${name}" >&2
    return 1
  fi
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    printf 'MISS %s (command not found)\n' "${cmd}" >&2
    return 1
  fi
  path="/usr/local/lib/node_modules/${pkg}/package.json"
  if [ ! -f "${path}" ]; then
    printf 'MISS %s (%s)\n' "${pkg}" "${path}" >&2
    return 1
  fi
  got="$(node -p "require('${path}').version")"
  if [ "${got}" != "${want}" ]; then
    printf 'MISMATCH %s: got %s, want %s\n' "${pkg}" "${got}" "${want}" >&2
    return 1
  fi
  printf 'ok   %s %s\n' "${pkg}" "${got}"
}

check pi pi
check codex codex
check dsh dsh
