#!/usr/bin/env bash
# Assert that the three agent harnesses installed in the image are exactly the
# versions recorded in /opt/ctf/versions.env (or the environment).
#
# Used at the end of Dockerfile.patch and by the release smoke test, so a
# partial/rolled-back npm install can never be published silently.
set -euo pipefail

if [ -f /opt/ctf/versions.env ]; then
  # shellcheck disable=SC1091
  . /opt/ctf/versions.env
fi

: "${PI_VERSION:?PI_VERSION is required}"
: "${CODEX_VERSION:?CODEX_VERSION is required}"
: "${DSH_VERSION:?DSH_VERSION is required}"

for cmd in pi codex dsh; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    printf 'MISS %s (command not found)\n' "${cmd}" >&2
    exit 1
  fi
done

check() {
  local pkg="$1" want="$2" path got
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

check "@earendil-works/pi-coding-agent" "${PI_VERSION}"
check "@openai/codex" "${CODEX_VERSION}"
check "@deepseek-ai/dsh" "${DSH_VERSION}"
