# Repository agent guide

This repository builds `kingfs/ctfer`, a CTF + AI-agent Docker image, and
publishes it to Docker Hub from GitHub Actions.

## Layout

| path | purpose |
|---|---|
| `docker/Dockerfile` | multi-stage image build |
| `docker/Dockerfile.patch` | incremental patch: `FROM` the last full tag, reinstall only the harnesses |
| `docker/versions.env` | single source of pinned versions + `BASE_TAG` |
| `docker/MANIFEST.yaml` | machine-readable component manifest (source of truth) |
| `docker/ctf-manifest` | manifest query CLI (installed as `ctf-manifest`) |
| `docker/ctf-capabilities` | runtime verification of the manifest (`ctf-capabilities`) |
| `docker/TOOLS.md` | human-readable catalog (`ctf-tools`) |
| `docker/runtime-AGENTS.md` | agent notes copied to `/opt/ctf/AGENTS.md` in the image |
| `docker/playbooks/` | one order-of-operations playbook per category (`ctf-playbooks`) |
| `docker/install-assets.sh` | GitHub Releases / Ghidra / JDK / wordlists |
| `docker/install-harness.sh` | pi / codex / dsh install (shared by full + patch) |
| `docker/install-runtime.sh` | gems, wrappers, Playwright, pnpm, rea |
| `docker/verify-harness.sh` | assert the installed harness versions |
| `docker/selftest.sh` | `ctf-selftest` |
| `.github/workflows/release.yml` | detect -> build -> smoke -> multi-arch push -> tag |
| `scripts/plan-release.py` | detect updates, compute the next tag, choose patch/full |

## Release

Two release levels, both handled by `.github/workflows/release.yml`:

1. **Daily harness patch (automatic).** The schedule checks npm for `pi`,
   `codex` and `dsh`. Any newer version bumps `docker/versions.env` and
   `docker/MANIFEST.yaml`, builds `docker/Dockerfile.patch` **from**
   `BASE_TAG` (the last full image), and publishes a `vX.Y.(Z+1)` tag. Only the
   harness layer is new, so the image size stays constant.
2. **Manual full rebuild (minor/major).** Push a `vX.Y.0` / `vX.0.0` tag (or
   run `workflow_dispatch` with `mode=full`). This rebuilds
   `docker/Dockerfile` from scratch and updates `BASE_TAG` on success.

```bash
git push origin main
git tag v0.4.0          # minor -> full rebuild
git push origin v0.4.0
```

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
2. `docker/versions.env` — pin the version if the tool is one of the three
   harnesses (the daily patch scope); other pins are refreshed on full builds.
3. `docker/MANIFEST.yaml` — category, name, kind, commands, path, package,
   Python modules, optional flag, short description.
4. `docker/TOOLS.md` — add it to the human-readable catalog if it is a
   user-facing tool; update the helpers/wrappers table if needed.
5. `docker/selftest.sh` — add a `need` check for core tools, or leave it
   optional for flaky/source-clone tools.
6. `README.md` — update the image contents/limitations only when the change is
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
- Run `./scripts/preflight.py --arch both` before a full tag, or
  `./scripts/preflight.py --scope harness` before a patch tag: it checks package
  names, Python/npm versions, release assets and manifest drift.
- Optional large toolchains are `WITH_DOTNET`, `WITH_SAGE`, `WITH_MOBILE` and
  `WITH_RUST`; keep them off by default and test them with a manual CI run.
- Prefer source-of-truth edits over duplicating package lists in docs.
