# Repository agent guide

This repository builds `kingfs/ctfer`, a CTF + AI-agent Docker image, and
publishes it to Docker Hub from GitHub Actions.

## Layout

| path | purpose |
|---|---|
| `docker/Dockerfile` | multi-stage image build |
| `docker/MANIFEST.yaml` | machine-readable component manifest; **the only source of pinned versions** |
| `docker/ctf-manifest` | manifest query CLI (installed as `ctf-manifest`) |
| `docker/ctf-capabilities` | runtime verification of the manifest (`ctf-capabilities`) |
| `docker/TOOLS.md` | human-readable catalog (`ctf-tools`) |
| `docker/runtime-AGENTS.md` | agent notes copied to `/opt/ctf/AGENTS.md` in the image |
| `docker/playbooks/` | one order-of-operations playbook per category (`ctf-playbooks`) |
| `docker/install-assets.sh` | GitHub Releases / Ghidra / JDK / wordlists |
| `docker/install-harness.sh` | pi / codex / dsh install |
| `docker/install-runtime.sh` | gems, wrappers, Playwright, pnpm, rea |
| `docker/verify-harness.sh` | assert the installed harness versions |
| `docker/selftest.sh` | `ctf-selftest` |
| `.github/workflows/release.yml` | detect -> build -> smoke -> multi-arch push -> tag |
| `scripts/plan-release.py` | read the manifest pins, detect harness updates, compute the next tag |

## Release

One path, handled by `.github/workflows/release.yml`. Every release builds
`docker/Dockerfile` from scratch with the versions pinned in
`docker/MANIFEST.yaml`; there is no incremental base image, no `BASE_TAG`, and
no second version file to keep in sync.

1. **Tag push (manual).** Pushing any `vX.Y.Z` tag builds, smoke-tests both
   architectures and publishes the image. Nothing else has to be prepared.
2. **Daily harness update (automatic).** The schedule checks npm for `pi`,
   `codex` and `dsh`. Any newer version bumps `docker/MANIFEST.yaml`, mints
   `vX.Y.(Z+1)` and builds it in the same run (a tag created with
   `GITHUB_TOKEN` does not trigger a second workflow).

```bash
git push origin main
git tag v0.4.1
git push origin v0.4.1
```

`workflow_dispatch` can force a release with `image_tag`; it defaults to a safe
plan-only run (`dry_run=true`, `push_image=false`).

Do **not** build the amd64 image on an arm64 host (it goes through QEMU and is
far slower than CI). An **arm64 build is native** there and is the fast way to
validate a change.

Required repository secrets: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`.
Tag builds push `vX.Y.Z`, `X.Y.Z`, `X.Y`, `X`, `latest`, and `sha-<short>`.
Tags must live on `main`; the workflow checks that the tag is an ancestor of
`origin/main`. The workflow can be run manually with `dry_run=false` and
`push_image=true` to test a push.

## Adding or removing a component

Keep these files consistent:

1. `docker/Dockerfile` / `docker/install-*.sh` — actually install the tool.
2. `docker/MANIFEST.yaml` — category, name, kind, **version**, commands, path,
   package, Python modules, optional flag, short description. The `version`
   field is the pin: `scripts/plan-release.py` turns it into build args, so
   bumping it is the only way to change a released version.
3. `docker/TOOLS.md` — add it to the human-readable catalog if it is a
   user-facing tool; update the helpers/wrappers table if needed.
4. `docker/selftest.sh` — add a `need` check for core tools, or leave it
   optional for flaky/source-clone tools.
5. `README.md` — update the image contents/limitations only when the change is
   user-visible.

Manifest categories are fixed: `base`, `harness`, `web`, `pwn`, `reverse`,
`crypto`, `forensics`, `stego`, `network`, `ad`, `cloud`, `data`, `helpers`.
Prefer one primary category; use `also_in` for cross-category tools.

Validate and try the query CLI locally:

```bash
python3 -c 'import yaml; yaml.safe_load(open("docker/MANIFEST.yaml"))'
CTF_MANIFEST=docker/MANIFEST.yaml ./docker/ctf-manifest
CTF_MANIFEST=docker/MANIFEST.yaml ./docker/ctf-manifest search python
CTF_MANIFEST=docker/MANIFEST.yaml ./docker/ctf-manifest show gdb
```

There is no image rebuild required for a manifest/documentation-only change,
but those files only reach the published image on the next tag.

## Rules

- Never commit `.env`, API keys, Docker Hub tokens, flags, or private challenge
  data.
- Only run the shipped tools against authorized targets.
- The image is multi-arch (`linux/amd64`, `linux/arm64`). amd64 is the full
  target; the 32-bit x86 chain (`gcc-multilib`, `libc6-dev-i386`, `wine32`) and
  `pwninit`/`kerbrute`/`craft-anything`/`stegseek` are amd64-only. Gate new
  architecture-specific pieces on `${TARGETARCH}`.
- Run `./scripts/preflight.py --arch both` before pushing a tag: it checks
  package names, Python/npm versions, release assets and the manifest pins.
- Optional large toolchains are `WITH_DOTNET`, `WITH_SAGE`, `WITH_MOBILE` and
  `WITH_RUST`; keep them off by default and test them with a manual CI run.
- Prefer source-of-truth edits over duplicating package lists in docs.
