#!/usr/bin/env python3
"""Plan a ctfer release.

`docker/MANIFEST.yaml` is the only source of pinned versions: every release
builds `docker/Dockerfile` from scratch with the versions recorded there. There
is no incremental base image and no second version file to keep in sync, so a
`vX.Y.Z` tag needs no preparation beyond being pushed.

  push (vX.Y.Z tag)  build that tag as-is; the manifest already records the pins
  schedule           check npm for pi/codex/dsh; if any is newer, bump the
                     manifest, mint vX.Y.(Z+1) and build it in the same run
  workflow_dispatch  same detection, with an optional image_tag override

Outputs (GITHUB_OUTPUT): mode (release|none), next_tag, changed, reason, and one
build arg per pinned component (pi/codex/dsh/pnpm/rea/craft/go).

Inputs are environment variables (set by .github/workflows/release.yml):
  EVENT_NAME        schedule | workflow_dispatch | push
  INPUT_IMAGE_TAG   optional vX.Y.Z override      (workflow_dispatch)
  GITHUB_REF_NAME   tag name                      (push)
  GITHUB_OUTPUT     GitHub Actions output file
"""

from __future__ import annotations

import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

try:
    from packaging.version import Version
except ImportError:  # pragma: no cover - the workflow installs packaging
    sys.exit("packaging is required: pip install packaging")

try:
    import yaml
except ImportError:  # pragma: no cover - the workflow installs pyyaml
    sys.exit("PyYAML is required: pip install pyyaml")

ROOT = Path(__file__).resolve().parent.parent
DOCKER = ROOT / "docker"
MANIFEST = DOCKER / "MANIFEST.yaml"

# component name -> npm package, for the daily update check
HARNESSES = {
    "pi": "@earendil-works/pi-coding-agent",
    "codex": "@openai/codex",
    "dsh": "@deepseek-ai/dsh",
}

# component name -> GITHUB_OUTPUT name (and therefore build-arg prefix)
BUILD_COMPONENTS = {
    "pi": "pi",
    "codex": "codex",
    "dsh": "dsh",
    "pnpm": "pnpm",
    "rea": "rea",
    "craft-anything": "craft",
    "go": "go",
}

SEMVER = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")


class PlanError(RuntimeError):
    pass


# ---------------------------------------------------------------------------
# MANIFEST.yaml
# ---------------------------------------------------------------------------
def load_manifest() -> dict:
    try:
        return yaml.safe_load(MANIFEST.read_text())
    except Exception as exc:  # noqa: BLE001 - surface a readable plan error
        raise PlanError(f"cannot parse {MANIFEST}: {exc}") from exc


def component_versions(manifest: dict) -> dict[str, str]:
    """component name -> pinned version, from the component list."""
    versions: dict[str, str] = {}
    for body in (manifest.get("categories") or {}).values():
        for component in body.get("components") or []:
            name = component.get("name")
            if name:
                versions[str(name)] = str(component.get("version", ""))
    return versions


def update_manifest(updates: dict[str, str]) -> None:
    """Rewrite only the version lines of the given components.

    Line-based editing keeps the manifest's formatting (comments, ordering,
    long descriptions) intact; a YAML round-trip would reformat all 1400 lines.
    """
    lines = MANIFEST.read_text().splitlines()
    current: str | None = None
    changed: set[str] = set()
    out: list[str] = []
    for line in lines:
        name_match = re.match(r"^(\s*)- name:\s*(\S+)\s*$", line)
        if name_match:
            current = name_match.group(2)
        if current in updates:
            version_match = re.match(r"^(\s*)version:\s*(\S+)\s*$", line)
            if version_match:
                line = f"{version_match.group(1)}version: {updates[current]}"
                changed.add(current)
                current = None
        out.append(line)

    missing = set(updates) - changed
    if missing:
        raise PlanError(
            "MANIFEST.yaml has no version field for: " + ", ".join(sorted(missing))
        )

    text = "\n".join(out) + "\n"
    today = dt.date.today().isoformat()
    text = re.sub(r"^updated: '[^']*'$", f"updated: '{today}'", text, count=1, flags=re.M)
    MANIFEST.write_text(text)


def build_args(versions: dict[str, str]) -> dict[str, str]:
    missing = [name for name in BUILD_COMPONENTS if not versions.get(name)]
    if missing:
        raise PlanError(
            "MANIFEST.yaml is missing a pinned version for: " + ", ".join(missing)
        )
    return {out: versions[name] for name, out in BUILD_COMPONENTS.items()}


# ---------------------------------------------------------------------------
# npm registry
# ---------------------------------------------------------------------------
def npm_latest(name: str, tag: str = "latest") -> str:
    url = "https://registry.npmjs.org/" + name.replace("/", "%2F")
    request = urllib.request.Request(url, headers={"User-Agent": "ctfer-release-bot"})
    last: Exception | None = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                data = json.load(response)
            return data["dist-tags"][tag]
        except Exception as exc:  # noqa: BLE001 - retry then report
            last = exc
            time.sleep(2 ** attempt)
    raise PlanError(f"cannot query npm for {name}: {last}")


def detect_updates(versions: dict[str, str]) -> dict[str, tuple[str, str]]:
    """Return {name: (old, new)} and update `versions` for newer harnesses."""
    changes: dict[str, tuple[str, str]] = {}
    for name, package in HARNESSES.items():
        current = versions.get(name, "")
        if not current:
            raise PlanError(f"MANIFEST.yaml has no version for {name}")
        latest = npm_latest(package)
        if Version(latest) > Version(current):
            changes[name] = (current, latest)
            versions[name] = latest
            print(f"update {name}: {current} -> {latest}")
        elif Version(latest) < Version(current):
            print(f"note   {name}: registry latest {latest} < pinned {current}; keeping pinned")
        else:
            print(f"ok     {name} {current}")
    return changes


# ---------------------------------------------------------------------------
# git tags
# ---------------------------------------------------------------------------
def parse_tag(tag: str) -> tuple[int, int, int] | None:
    match = SEMVER.match(tag)
    if not match:
        return None
    return tuple(int(part) for part in match.groups())


def release_tags() -> list[tuple[tuple[int, int, int], str]]:
    output = subprocess.check_output(
        ["git", "tag", "--list", "v*"], text=True, cwd=ROOT
    )
    tags: list[tuple[tuple[int, int, int], str]] = []
    for line in output.splitlines():
        tag = line.strip()
        parsed = parse_tag(tag)
        if parsed:
            tags.append((parsed, tag))
    return sorted(tags)


def next_patch_tag() -> str:
    tags = release_tags()
    if not tags:
        raise PlanError("no vX.Y.Z tags found; cannot compute the next patch tag")
    major, minor, patch = tags[-1][0]
    return f"v{major}.{minor}.{patch + 1}"


def ensure_new_tag(tag: str) -> None:
    existing = {name for _, name in release_tags()}
    if tag in existing:
        raise PlanError(f"tag {tag} already exists")


# ---------------------------------------------------------------------------
# outputs
# ---------------------------------------------------------------------------
def set_output(key: str, value: str) -> None:
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(f"{key}={value}\n")
    else:
        print(f"{key}={value}")


def emit(
    mode: str,
    next_tag: str,
    versions: dict[str, str],
    changed: list[str],
    reason: str,
) -> None:
    args = build_args(versions) if mode == "release" else {}
    print("\n== release plan ==")
    print(f"mode      {mode}")
    print(f"next_tag  {next_tag or '-'}")
    for key, value in args.items():
        print(f"{key:<9} {value}")
    print(f"changed   {', '.join(changed) or '-'}")
    print(f"reason    {reason}")

    set_output("mode", mode)
    set_output("next_tag", next_tag)
    set_output("changed", ",".join(changed))
    set_output("reason", reason)
    for key, value in args.items():
        set_output(key, value)


# ---------------------------------------------------------------------------
# modes
# ---------------------------------------------------------------------------
def plan_tag_push(tag: str, versions: dict[str, str]) -> tuple[str, str, list[str], str]:
    parsed = parse_tag(tag)
    if not parsed:
        raise PlanError(f"tag {tag} is not vX.Y.Z")

    tags = release_tags()
    if tags and parsed < tags[-1][0]:
        raise PlanError(f"tag {tag} is older than the latest tag {tags[-1][1]}")

    # Nothing is rewritten: the tagged commit already records the pins.
    return "release", tag, [], "tag push: build the tagged manifest as-is"


def plan_schedule(versions: dict[str, str]) -> tuple[str, str, list[str], str]:
    changes = detect_updates(versions)
    if not changes:
        return "none", "", [], "no harness updates"

    next_tag = next_patch_tag()
    ensure_new_tag(next_tag)
    update_manifest({name: versions[name] for name in changes})
    changed = sorted(changes)
    return "release", next_tag, changed, "harness updates: " + ", ".join(changed)


def plan_dispatch(
    image_tag: str, versions: dict[str, str]
) -> tuple[str, str, list[str], str]:
    changes = detect_updates(versions)
    if not changes and not image_tag:
        return "none", "", [], "no harness updates (pass image_tag to force a release)"

    next_tag = image_tag or next_patch_tag()
    parsed = parse_tag(next_tag)
    if not parsed:
        raise PlanError(f"image_tag {next_tag} is not vX.Y.Z")
    ensure_new_tag(next_tag)

    if changes:
        update_manifest({name: versions[name] for name in changes})
    changed = sorted(changes)
    reason = "manual release"
    if changed:
        reason += ": " + ", ".join(changed)
    return "release", next_tag, changed, reason


def main() -> int:
    event = os.environ.get("EVENT_NAME", "")
    image_tag = (os.environ.get("INPUT_IMAGE_TAG", "") or "").strip()
    ref_name = os.environ.get("GITHUB_REF_NAME", "")
    versions = component_versions(load_manifest())

    if event == "push":
        mode, next_tag, changed, reason = plan_tag_push(ref_name, versions)
    elif event == "schedule":
        mode, next_tag, changed, reason = plan_schedule(versions)
    elif event == "workflow_dispatch":
        mode, next_tag, changed, reason = plan_dispatch(image_tag, versions)
    else:
        raise PlanError(f"unsupported event: {event}")

    emit(mode, next_tag, versions, changed, reason)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except PlanError as exc:
        print(f"::error::{exc}", file=sys.stderr)
        sys.exit(1)
