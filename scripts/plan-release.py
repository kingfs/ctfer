#!/usr/bin/env python3
"""Plan a ctfer release.

This is the only place that decides the next tag and the build mode:

  patch  daily harness update, or a patch-level tag push
         build FROM the last full image tag (BASE_TAG) and reinstall only
         pi/codex/dsh
  full   minor/major tag push, or workflow_dispatch mode=full
         rebuild from docker/Dockerfile
  none   no harness update; nothing to do

For schedule/dispatch runs it updates docker/versions.env and
docker/MANIFEST.yaml in the workspace. The build jobs consume those files and
the finalize job commits them only after a successful build, so a failed build
never consumes a version.

Inputs are environment variables (set by .github/workflows/release.yml):
  EVENT_NAME        schedule | workflow_dispatch | push
  INPUT_MODE        auto | patch | full          (workflow_dispatch)
  INPUT_IMAGE_TAG   optional vX.Y.Z override      (workflow_dispatch)
  GITHUB_REF_NAME   tag name                      (push)
  GITHUB_OUTPUT     GitHub Actions output file
"""

from __future__ import annotations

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

ROOT = Path(__file__).resolve().parent.parent
DOCKER = ROOT / "docker"
VERSIONS_ENV = DOCKER / "versions.env"
MANIFEST = DOCKER / "MANIFEST.yaml"

# name -> (npm package, versions.env key)
HARNESSES = {
    "pi": ("@earendil-works/pi-coding-agent", "PI_VERSION"),
    "codex": ("@openai/codex", "CODEX_VERSION"),
    "dsh": ("@deepseek-ai/dsh", "DSH_VERSION"),
}

SEMVER = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")


class PlanError(RuntimeError):
    pass


# ---------------------------------------------------------------------------
# versions.env / MANIFEST.yaml
# ---------------------------------------------------------------------------
def parse_env_text(text: str) -> dict[str, str]:
    data: dict[str, str] = {}
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip()
        if "=" in line:
            key, value = line.split("=", 1)
            data[key.strip()] = value.strip()
    return data


def read_versions() -> dict[str, str]:
    return parse_env_text(VERSIONS_ENV.read_text())


def update_versions(updates: dict[str, str]) -> None:
    """Update KEY=value lines in place, preserving comments and ordering."""
    lines = VERSIONS_ENV.read_text().splitlines()
    seen: set[str] = set()
    out: list[str] = []
    for line in lines:
        match = re.match(r"^([A-Z][A-Z0-9_]*)=", line)
        if match and match.group(1) in updates:
            out.append(f"{match.group(1)}={updates[match.group(1)]}")
            seen.add(match.group(1))
        else:
            out.append(line)
    for key, value in updates.items():
        if key not in seen:
            out.append(f"{key}={value}")
    VERSIONS_ENV.write_text("\n".join(out) + "\n")


def sync_manifest(versions: dict[str, str]) -> None:
    """Update component version fields without reformatting the file."""
    lines = MANIFEST.read_text().splitlines()
    current: str | None = None
    changed: set[str] = set()
    out: list[str] = []
    for line in lines:
        name_match = re.match(r"^(\s*)- name:\s*(\S+)\s*$", line)
        if name_match:
            current = name_match.group(2)
        if current in versions:
            version_match = re.match(r"^(\s*)version:\s*(\S+)\s*$", line)
            if version_match:
                line = f"{version_match.group(1)}version: {versions[current]}"
                changed.add(current)
        out.append(line)

    missing = set(versions) - changed
    if missing:
        raise PlanError(
            "MANIFEST.yaml has no version field for: " + ", ".join(sorted(missing))
        )
    MANIFEST.write_text("\n".join(out) + "\n")


def manifest_versions(versions: dict[str, str], full: bool = False) -> dict[str, str]:
    """Component name -> version for MANIFEST.yaml.

    Patch builds only touch the three harnesses. Full builds also refresh the
    other pinned agent tools (rea / craft-anything) if the human bumped them in
    versions.env.
    """
    data = {name: versions[key] for name, (_, key) in HARNESSES.items()}
    if full:
        data["rea"] = versions.get("REA_VERSION", "")
        data["craft-anything"] = versions.get("CRAFT_VERSION", "")
    return data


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
    """Return {name: (old, new)} for harnesses whose registry latest is newer."""
    changes: dict[str, tuple[str, str]] = {}
    for name, (package, key) in HARNESSES.items():
        current = versions.get(key, "")
        if not current:
            raise PlanError(f"versions.env has no {key}")
        latest = npm_latest(package)
        if Version(latest) > Version(current):
            changes[name] = (current, latest)
            versions[key] = latest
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


def next_minor_tag() -> str:
    tags = release_tags()
    if not tags:
        return "v0.1.0"
    major, minor, _ = tags[-1][0]
    return f"v{major}.{minor + 1}.0"


def env_at_tag(tag: str) -> dict[str, str]:
    try:
        text = subprocess.check_output(
            ["git", "show", f"{tag}:docker/versions.env"],
            text=True,
            cwd=ROOT,
            stderr=subprocess.DEVNULL,
        )
        return parse_env_text(text)
    except subprocess.CalledProcessError:
        # Tags that predate versions.env (e.g. v0.3.3) still pin the harnesses
        # in the Dockerfile; fall back to those ARG defaults.
        try:
            text = subprocess.check_output(
                ["git", "show", f"{tag}:docker/Dockerfile"],
                text=True,
                cwd=ROOT,
                stderr=subprocess.DEVNULL,
            )
        except subprocess.CalledProcessError as exc:
            raise PlanError(f"cannot read harness versions at {tag}") from exc
        data: dict[str, str] = {}
        for key in ("PI_VERSION", "CODEX_VERSION", "DSH_VERSION"):
            match = re.search(rf"^ARG {key}=(\S+)", text, re.M)
            if match:
                data[key] = match.group(1)
        if not data:
            raise PlanError(f"cannot read harness versions at {tag}")
        return data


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
    base_tag: str,
    versions: dict[str, str],
    changed: list[str],
    reason: str,
) -> None:
    print("\n== release plan ==")
    print(f"mode      {mode}")
    print(f"next_tag  {next_tag or '-'}")
    print(f"base_tag  {base_tag or '-'}")
    print(f"pi        {versions.get('PI_VERSION', '')}")
    print(f"codex     {versions.get('CODEX_VERSION', '')}")
    print(f"dsh       {versions.get('DSH_VERSION', '')}")
    print(f"changed   {', '.join(changed) or '-'}")
    print(f"reason    {reason}")

    set_output("mode", mode)
    set_output("next_tag", next_tag)
    set_output("base_tag", base_tag)
    set_output("pi", versions.get("PI_VERSION", ""))
    set_output("codex", versions.get("CODEX_VERSION", ""))
    set_output("dsh", versions.get("DSH_VERSION", ""))
    set_output("changed", ",".join(changed))
    set_output("reason", reason)
    for key in ("GO_VERSION", "PNPM_VERSION", "REA_VERSION", "CRAFT_VERSION"):
        set_output(key.lower(), versions.get(key, ""))


# ---------------------------------------------------------------------------
# modes
# ---------------------------------------------------------------------------
def plan_tag_push(tag: str, versions: dict[str, str]) -> tuple[str, str, str, list[str], str]:
    parsed = parse_tag(tag)
    if not parsed:
        raise PlanError(f"tag {tag} is not vX.Y.Z")

    tags = release_tags()
    if tags and parsed < tags[-1][0]:
        raise PlanError(f"tag {tag} is older than the latest tag {tags[-1][1]}")

    if parsed[2] == 0:
        return "full", tag, "", [], "minor/major tag: full rebuild"

    base_tag = versions.get("BASE_TAG", "")
    if not base_tag:
        raise PlanError("versions.env has no BASE_TAG")
    base_parsed = parse_tag(base_tag)
    if not base_parsed:
        raise PlanError(f"BASE_TAG {base_tag} is not vX.Y.Z")
    if base_parsed >= parsed:
        raise PlanError(f"BASE_TAG {base_tag} must be older than {tag}")

    base_versions = env_at_tag(base_tag)
    changed = [
        name
        for name, (_, key) in HARNESSES.items()
        if versions.get(key, "") != base_versions.get(key, "")
    ]
    if not changed:
        raise PlanError(
            f"{tag} has no harness changes relative to {base_tag}; "
            "push a minor tag for a full rebuild"
        )
    return "patch", tag, base_tag, changed, "patch tag: incremental harness update"


def plan_schedule(versions: dict[str, str]) -> tuple[str, str, str, list[str], str]:
    changes = detect_updates(versions)
    if not changes:
        return "none", "", "", [], "no harness updates"

    base_tag = versions.get("BASE_TAG", "")
    if not base_tag:
        raise PlanError("versions.env has no BASE_TAG")
    next_tag = next_patch_tag()
    ensure_new_tag(next_tag)

    update_versions({key: versions[key] for _, key in HARNESSES.values()})
    sync_manifest(manifest_versions(versions))
    changed = sorted(changes)
    return "patch", next_tag, base_tag, changed, "harness updates: " + ", ".join(changed)


def plan_dispatch(
    mode_input: str, image_tag: str, versions: dict[str, str]
) -> tuple[str, str, str, list[str], str]:
    if mode_input == "full":
        changes = detect_updates(versions)
        next_tag = image_tag or next_minor_tag()
        parsed = parse_tag(next_tag)
        if not parsed:
            raise PlanError(f"image_tag {next_tag} is not vX.Y.Z")
        if parsed[2] != 0:
            raise PlanError(
                f"full rebuilds require a minor/major tag (vX.Y.0), got {next_tag}"
            )
        ensure_new_tag(next_tag)
        update_versions({key: versions[key] for _, key in HARNESSES.values()})
        sync_manifest(manifest_versions(versions, full=True))
        changed = sorted(changes)
        reason = "manual full rebuild"
        if changed:
            reason += ": " + ", ".join(changed)
        return "full", next_tag, "", changed, reason

    changes = detect_updates(versions)
    if not changes:
        return "none", "", "", [], "no harness updates"

    base_tag = versions.get("BASE_TAG", "")
    if not base_tag:
        raise PlanError("versions.env has no BASE_TAG")
    next_tag = image_tag or next_patch_tag()
    parsed = parse_tag(next_tag)
    if not parsed:
        raise PlanError(f"image_tag {next_tag} is not vX.Y.Z")
    if parsed[2] == 0:
        raise PlanError(
            f"patch mode requires a patch tag (vX.Y.Z with Z>0), got {next_tag}"
        )
    base_parsed = parse_tag(base_tag)
    if not base_parsed or base_parsed >= parsed:
        raise PlanError(f"BASE_TAG {base_tag} must be older than {next_tag}")
    ensure_new_tag(next_tag)

    update_versions({key: versions[key] for _, key in HARNESSES.values()})
    sync_manifest(manifest_versions(versions))
    changed = sorted(changes)
    return "patch", next_tag, base_tag, changed, "manual patch: " + ", ".join(changed)


def main() -> int:
    event = os.environ.get("EVENT_NAME", "")
    mode_input = os.environ.get("INPUT_MODE", "auto") or "auto"
    image_tag = (os.environ.get("INPUT_IMAGE_TAG", "") or "").strip()
    ref_name = os.environ.get("GITHUB_REF_NAME", "")
    versions = read_versions()

    if event == "push":
        mode, next_tag, base_tag, changed, reason = plan_tag_push(ref_name, versions)
    elif event == "schedule":
        mode, next_tag, base_tag, changed, reason = plan_schedule(versions)
    elif event == "workflow_dispatch":
        mode, next_tag, base_tag, changed, reason = plan_dispatch(
            mode_input, image_tag, versions
        )
    else:
        raise PlanError(f"unsupported event: {event}")

    emit(mode, next_tag, base_tag, versions, changed, reason)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except PlanError as exc:
        print(f"::error::{exc}", file=sys.stderr)
        sys.exit(1)
