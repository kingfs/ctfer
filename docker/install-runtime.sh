#!/usr/bin/env bash
# Final runtime wiring: Ruby gems, GDB plugins, Java/Python wrappers,
# Playwright, agent CLIs, and cache cleanup.
set -euo pipefail

TARGETARCH="${TARGETARCH:-amd64}"
WITH_JAVA="${WITH_JAVA:-1}"
WITH_RUBY="${WITH_RUBY:-1}"
WITH_PLAYWRIGHT="${WITH_PLAYWRIGHT:-1}"
WITH_GHIDRA="${WITH_GHIDRA:-1}"
WITH_REA="${WITH_REA:-1}"
WITH_CRAFT="${WITH_CRAFT:-1}"
WITH_DOTNET="${WITH_DOTNET:-0}"
WITH_SAGE="${WITH_SAGE:-0}"
WITH_MOBILE="${WITH_MOBILE:-0}"
WITH_RUST="${WITH_RUST:-0}"
PI_VERSION="${PI_VERSION:-1.5.2}"
CODEX_VERSION="${CODEX_VERSION:-0.170.0}"
DSH_VERSION="${DSH_VERSION:-0.2.2-rc.1}"
PNPM_VERSION="${PNPM_VERSION:-12.21.0}"
REA_VERSION="${REA_VERSION:-6.9.0}"
CRAFT_VERSION="${CRAFT_VERSION:-0.6.1}"

warn() { printf 'WARN: %s\n' "$*" >&2; }
log() { printf '\n==> %s\n' "$*"; }

# Debian/Ubuntu rename these binaries.
ln -sf /usr/bin/fdfind /usr/local/bin/fd 2>/dev/null || true
if ! command -v upx >/dev/null 2>&1 && [ -x /usr/bin/upx-ucl ]; then
  ln -sf /usr/bin/upx-ucl /usr/local/bin/upx
fi
# Ubuntu ships Singular with a capital S; provide the conventional lowercase
# command as well.
if [ -x /usr/bin/Singular ]; then
  ln -sf /usr/bin/Singular /usr/local/bin/singular
fi

# ---------------------------------------------------------------------------
# Optional large toolchains (selective builds)
# ---------------------------------------------------------------------------
if [ "$WITH_DOTNET" = "1" ]; then
  log ".NET tooling"
  if command -v dotnet >/dev/null 2>&1; then
    export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
    timeout 900 dotnet tool install --global ilspycmd \
      || warn "ilspycmd install failed; monodis/ikdasm from mono-utils remain available"
    if [ -x /root/.dotnet/tools/ilspycmd ]; then
      ln -sf /root/.dotnet/tools/ilspycmd /usr/local/bin/ilspycmd
    fi
  else
    warn "dotnet not found; .NET decompilation limited to mono-utils"
  fi
fi

if [ "$WITH_MOBILE" = "1" ]; then
  log "Mobile tooling (frida-tools + objection)"
  # Keep these out of /opt/venv: frida-tools/objection can pin a frida version
  # that would fight the core pwntools/angr stack.
  uv tool install --python /usr/bin/python3 frida-tools \
    || warn "frida-tools install failed"
  uv tool install --python /usr/bin/python3 objection \
    || warn "objection install failed; adb and jadx/apktool remain available"
fi

if [ "$WITH_SAGE" = "1" ]; then
  log "SageMath (micromamba, best effort)"
  case "$TARGETARCH" in
    amd64) mamba_arch=linux-64 ;;
    arm64) mamba_arch=linux-aarch64 ;;
    *) mamba_arch="" ;;
  esac
  if [ -n "$mamba_arch" ]; then
    sage_tmp="$(mktemp -d)"
    if curl -fsSL --retry 5 --retry-all-errors --connect-timeout 30 --max-time 300 \
        "https://micro.mamba.pm/api/micromamba/${mamba_arch}/latest" \
        | tar -xj -C "$sage_tmp" bin/micromamba 2>/dev/null; then
      MAMBA_ROOT_PREFIX=/opt/mamba "$sage_tmp/bin/micromamba" create -y -p /opt/sage -c conda-forge sage \
        || warn "SageMath environment creation failed"
      if [ -x /opt/sage/bin/sage ]; then
        ln -sf /opt/sage/bin/sage /usr/local/bin/sage
      fi
    else
      warn "micromamba download failed; SageMath skipped"
    fi
    rm -rf "$sage_tmp" /opt/mamba/pkgs 2>/dev/null || true
  else
    warn "SageMath skipped on TARGETARCH=${TARGETARCH}"
  fi
fi

# ---------------------------------------------------------------------------
# Ruby tools (pwn / forensics / AD)
# ---------------------------------------------------------------------------
if [ "$WITH_RUBY" = "1" ]; then
  log "Ruby gems"
  gem install --no-document one_gadget seccomp-tools zsteg evil-winrm \
    || warn "some Ruby gems failed to install"
  gem cleanup >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------------------
# GDB + GEF
# ---------------------------------------------------------------------------
if [ -f /opt/gef.py ]; then
  cat >/usr/local/bin/gdb-gef <<'EOF'
#!/bin/sh
exec gdb -q -ex 'source /opt/gef.py' "$@"
EOF
  chmod 0755 /usr/local/bin/gdb-gef
fi

# ---------------------------------------------------------------------------
# Java tool wrappers
# ---------------------------------------------------------------------------
if [ "$WITH_JAVA" = "1" ]; then
  log "Java wrappers"
  if [ -x /opt/jadx/bin/jadx ]; then
    cat >/usr/local/bin/jadx <<'EOF'
#!/bin/sh
exec /opt/jadx/bin/jadx "$@"
EOF
    chmod 0755 /usr/local/bin/jadx
  fi
  if [ -f /opt/apktool.jar ]; then
    cat >/usr/local/bin/apktool <<'EOF'
#!/bin/sh
exec java -jar /opt/apktool.jar "$@"
EOF
    chmod 0755 /usr/local/bin/apktool
  fi
  if [ -f /opt/ysoserial-all.jar ]; then
    cat >/usr/local/bin/ysoserial <<'EOF'
#!/bin/sh
exec java -jar /opt/ysoserial-all.jar "$@"
EOF
    chmod 0755 /usr/local/bin/ysoserial
  fi
  if [ -x /opt/dex2jar/d2j-dex2jar.sh ]; then
    cat >/usr/local/bin/dex2jar <<'EOF'
#!/bin/sh
exec /opt/dex2jar/d2j-dex2jar.sh "$@"
EOF
    chmod 0755 /usr/local/bin/dex2jar
  fi
fi

# ---------------------------------------------------------------------------
# Python CLI wrappers (source clones)
# ---------------------------------------------------------------------------
if [ -d /opt/RsaCtfTool ]; then
  cat >/usr/local/bin/RsaCtfTool <<'EOF'
#!/bin/sh
if [ -f /opt/RsaCtfTool/src/RsaCtfTool/__main__.py ]; then
  PYTHONPATH=/opt/RsaCtfTool/src${PYTHONPATH:+:$PYTHONPATH} exec python3 -m RsaCtfTool "$@"
fi
exec python3 /opt/RsaCtfTool/RsaCtfTool.py "$@"
EOF
  chmod 0755 /usr/local/bin/RsaCtfTool
fi

wrap_py() {
  local name="$1" script="$2"
  [ -f "$script" ] || return 0
  cat >"/usr/local/bin/${name}" <<EOF
#!/bin/sh
exec python3 "${script}" "\$@"
EOF
  chmod 0755 "/usr/local/bin/${name}"
}

wrap_py xsstrike /opt/XSStrike/xsstrike.py
wrap_py ssrfmap /opt/SSRFmap/ssrfmap.py
wrap_py sstimap /opt/SSTImap/sstimap.py
wrap_py jwt_tool /opt/jwt_tool/jwt_tool.py
wrap_py commix /opt/commix/commix.py
wrap_py enum4linux-ng /opt/enum4linux-ng/enum4linux-ng.py
wrap_py graphw00f /opt/graphw00f/graphw00f.py

if [ -f /opt/phpggc/phpggc ]; then
  chmod 0755 /opt/phpggc/phpggc
  ln -sf /opt/phpggc/phpggc /usr/local/bin/phpggc
fi

# impacket 0.13.x installs its example CLIs as standalone .py files in
# /opt/venv/bin instead of importable impacket.examples.<name> modules. Prefer
# those scripts and fall back to nothing if an example is not shipped.
if python3 -c 'import impacket' >/dev/null 2>&1; then
  while read -r script bin; do
    [ -n "$script" ] || continue
    if [ ! -f "/opt/venv/bin/${script}" ]; then
      warn "impacket example ${script} not found; skipping ${bin}"
      continue
    fi
    cat >"/usr/local/bin/${bin}" <<EOF
#!/bin/sh
exec /opt/venv/bin/python3 "/opt/venv/bin/${script}" "\$@"
EOF
    chmod 0755 "/usr/local/bin/${bin}"
  done <<'IMPACKET'
smbserver.py impacket-smbserver
secretsdump.py impacket-secretsdump
psexec.py impacket-psexec
wmiexec.py impacket-wmiexec
smbexec.py impacket-smbexec
atexec.py impacket-atexec
dcomexec.py impacket-dcomexec
smbclient.py impacket-smbclient
rpcdump.py impacket-rpcdump
samrdump.py impacket-samrdump
lookupsid.py impacket-lookupsid
GetNPUsers.py impacket-GetNPUsers
GetUserSPNs.py impacket-GetUserSPNs
ntlmrelayx.py impacket-ntlmrelayx
ticketer.py impacket-ticketer
goldenPac.py impacket-goldenPac
raiseChild.py impacket-raiseChild
mssqlclient.py impacket-mssqlclient
mssqlinstance.py impacket-mssqlinstance
dpapi.py impacket-dpapi
netview.py impacket-netview
regsecrets.py impacket-regsecrets
services.py impacket-services
ping.py impacket-ping
karmaSMB.py impacket-karmaSMB
ntfs-read.py impacket-ntfsread
IMPACKET
fi

# dirsearch normally ships a console script; fall back to the module entry.
if ! command -v dirsearch >/dev/null 2>&1; then
  cat >/usr/local/bin/dirsearch <<'EOF'
#!/bin/sh
exec python3 -m dirsearch "$@"
EOF
  chmod 0755 /usr/local/bin/dirsearch
fi

# ---------------------------------------------------------------------------
# Ghidra headless
# ---------------------------------------------------------------------------
if [ "$WITH_GHIDRA" = "1" ] && [ -x /opt/ghidra/support/analyzeHeadless ]; then
  cat >/usr/local/bin/ghidra-headless <<'EOF'
#!/bin/sh
JAVA_HOME="${JAVA_HOME:-/opt/jdk-25}"
export JAVA_HOME
exec /opt/ghidra/support/analyzeHeadless "$@"
EOF
  chmod 0755 /usr/local/bin/ghidra-headless

  # Function-level decompile/disassemble → JSON (vendored NYU CTF scripts).
  for tool in decompile disassemble; do
    if [ -f "/opt/ghidra/customScripts/${tool}.sh" ]; then
      install -m 0755 "/opt/ghidra/customScripts/${tool}.sh" "/usr/local/bin/${tool}"
    fi
  done
fi

# ---------------------------------------------------------------------------
# Playwright headless Chromium (SPA / DOM XSS / screenshots)
# ---------------------------------------------------------------------------
if [ "$WITH_PLAYWRIGHT" = "1" ]; then
  log "Playwright"
  mkdir -p /opt/playwright
  # A half-configured dpkg (e.g. from a best-effort apt step) makes
  # `playwright install --with-deps` fail immediately with exit 100.
  dpkg --configure -a >/dev/null 2>&1 || true

  playwright_ok=0
  browser_present() {
    find /opt/playwright -type f \
      \( -name headless_shell -o -name chrome-headless-shell -o -name chrome \) \
      2>/dev/null | grep -q .
  }
  for variant in "--with-deps --only-shell chromium" \
                 "--only-shell chromium" \
                 "--with-deps chromium"; do
    # shellcheck disable=SC2086 # the variant is a deliberately split arg list
    if PLAYWRIGHT_BROWSERS_PATH=/opt/playwright \
        PLAYWRIGHT_DOWNLOAD_CONNECTION_TIMEOUT=180000 \
        /opt/venv/bin/playwright install ${variant}; then
      if browser_present; then
        playwright_ok=1
        break
      fi
    fi
    warn "playwright install '${variant}' failed"
  done
  if [ "$playwright_ok" != "1" ]; then
    warn "playwright browser install failed; ctf-selftest will report it"
  fi
  rm -rf /var/lib/apt/lists/* /var/cache/apt/* 2>/dev/null || true
  mkdir -p /usr/share/man/man1 /usr/share/man/man8 /usr/share/doc
fi

# ---------------------------------------------------------------------------
# Agent harnesses: pi, Codex CLI, DeepSeek Harness, plus pnpm
# ---------------------------------------------------------------------------
log "Agent harnesses"
npm install -g --no-fund --no-audit --loglevel=error \
  "@earendil-works/pi-coding-agent@${PI_VERSION}" \
  "@openai/codex@${CODEX_VERSION}" \
  "@deepseek-ai/dsh@${DSH_VERSION}" \
  "pnpm@${PNPM_VERSION}"

# ---------------------------------------------------------------------------
# Agent-native RE: REA (MCP server, dsh/pi/codex aware) + craft-anything CLI
# ---------------------------------------------------------------------------
if [ "$WITH_REA" = "1" ]; then
  log "REA ${REA_VERSION}"
  if timeout 1200 npm install -g --no-fund --no-audit --loglevel=error \
      "rea-agents@${REA_VERSION}"; then
    # Register with the harnesses this image ships. Bounded + stdin closed:
    # an unexpected interactive prompt must not hang the build.
    if command -v rea >/dev/null 2>&1; then
      timeout 180 rea setup --agent dsh --agent pi --agent codex --yes \
        </dev/null >/dev/null 2>&1 \
        || warn "rea installed but harness registration failed (run 'rea setup' manually)"
    fi
  else
    warn "rea install failed"
  fi
fi

if [ "$WITH_CRAFT" = "1" ] && [ -x /opt/craft-anything/craft-anything-cli ]; then
  ln -sf /opt/craft-anything/craft-anything-cli /usr/local/bin/craft-anything-cli
fi

# JS/TS tooling that only ships as npm packages.
log "ast-grep"
npm install -g --no-fund --no-audit --loglevel=error @ast-grep/cli \
  || warn "ast-grep install failed"

npm cache clean --force >/dev/null 2>&1 || true

# AWS CLI and semgrep are installed in isolated uv tool environments: their
# pinned protobuf/urllib3 versions would otherwise break angr and the main venv.
# netexec/bloodyad/coercer get the same treatment for the same reason.
if command -v uv >/dev/null 2>&1; then
  uv tool install --python /usr/bin/python3 awscli || warn "awscli install failed"
  uv tool install --python /usr/bin/python3 semgrep || warn "semgrep install failed"
  # NetExec is not published on PyPI; upstream ships it via git.
  uv tool install --python /usr/bin/python3 \
    --from "git+https://github.com/Pennyw0rth/NetExec" netexec \
    || warn "netexec install failed"
  uv tool install --python /usr/bin/python3 bloodyad || warn "bloodyad install failed"
  uv tool install --python /usr/bin/python3 coercer || warn "coercer install failed"
  # chepy pins pyOpenSSL/pyjwt versions that would downgrade the main venv's
  # cryptography, so it gets its own environment (CLI only, no `import chepy`).
  uv tool install --python /usr/bin/python3 chepy || warn "chepy install failed"
fi

# Extra Python CTF libraries (kept out of requirements-tools.txt so a resolver
# hiccup cannot break the core pwn/crypto stack). Installed one package at a
# time: a single bad pin must not prevent the others from being installed.
if [ -f /tmp/requirements-extra.txt ]; then
  log "Extra Python tools"
  # Constrain against what the core image already resolved, so an extra can
  # never silently downgrade crypto/HTTP primitives the rest of the image needs.
  /opt/venv/bin/pip freeze 2>/dev/null \
    | grep -iE '^(cryptography|pyjwt|pyopenssl|urllib3|requests|protobuf|numpy|pillow)==' \
    > /tmp/core-constraints.txt || true
  while IFS= read -r spec; do
    case "$spec" in
      ''|'#'*) continue ;;
    esac
    /opt/venv/bin/pip install --no-compile -c /tmp/core-constraints.txt "$spec" \
      || warn "pip install failed: $spec"
  done < <(sed 's/[[:space:]]*#.*$//' /tmp/requirements-extra.txt)
  rm -f /tmp/requirements-extra.txt
fi

# Captcha / screenshot OCR: heavy (onnxruntime) and frequently unavailable on
# some mirrors, so it must not fail the build.
if [ "${WITH_OCR:-1}" = "1" ]; then
  /opt/venv/bin/pip install --no-compile ddddocr onnxruntime \
    || warn "ddddocr/onnxruntime unavailable; OCR checks will be skipped"
fi

# ---------------------------------------------------------------------------
# Discovery helpers
# ---------------------------------------------------------------------------
cat >/usr/local/bin/ctf-tools <<'EOF'
#!/bin/sh
exec cat /opt/ctf/TOOLS.md
EOF
chmod 0755 /usr/local/bin/ctf-tools

cat >/usr/local/bin/ctf-fingerprints <<'EOF'
#!/bin/sh
exec cat /opt/ctf/fingerprints.md
EOF
chmod 0755 /usr/local/bin/ctf-fingerprints

cat >/usr/local/bin/ctf-playbooks <<'EOF'
#!/bin/sh
# ctf-playbooks [category|list|all]
base=/opt/ctf/playbooks
categories() {
  ls -1 "$base" 2>/dev/null | grep -v '^README\.md$' | sed 's/\.md$//'
}
case "${1:-}" in
  ""|all) exec cat /opt/ctf/playbooks.md ;;
  list)
    categories
    ;;
  -h|--help)
    echo "usage: ctf-playbooks [category|list|all]"
    echo "categories:"
    categories | sed 's/^/  /'
    ;;
  *)
    file="$base/$1.md"
    if [ ! -f "$file" ]; then
      echo "ctf-playbooks: unknown category '$1'" >&2
      echo "available: $(categories | tr '\n' ' ')" >&2
      exit 2
    fi
    exec cat "$file"
    ;;
esac
EOF
chmod 0755 /usr/local/bin/ctf-playbooks

cat >/usr/local/bin/ctf-selftest <<'EOF'
#!/bin/sh
exec bash /opt/ctf/selftest.sh "$@"
EOF
chmod 0755 /usr/local/bin/ctf-selftest

# ---------------------------------------------------------------------------
# Cleanup: caches must be removed in the same layer that created them.
# ---------------------------------------------------------------------------
log "Cleanup"
rm -rf /tmp/* /var/tmp/* \
       /root/.cache /root/.npm /root/.gem /root/.config/pip \
       /var/lib/gems/*/cache /usr/lib/ruby/gems/*/cache 2>/dev/null || true
rm -rf /var/lib/apt/lists/* /var/cache/apt/* 2>/dev/null || true
find /opt/venv -type d -name '__pycache__' -prune -exec rm -rf '{}' + 2>/dev/null || true
find /opt/venv -name '*.pyc' -delete 2>/dev/null || true

log "Runtime toolchain ready"
python3 -V
node -v
go version
