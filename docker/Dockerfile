# syntax=docker/dockerfile:1.7
#
# ctfer — a batteries-included CTF / AI-agent image.
#
# Multi-stage layout (only the last stage ends up in the image):
#   assets  -> static binaries, JARs, wordlists, nuclei templates, Ghidra
#   golang  -> official Go toolchain
#   python  -> Python 3.12 venv with the CTF Python stack
#   node    -> Node.js 24 runtime copied into the final image
#   runtime -> Ubuntu 24.04 + apt toolchain + the stages above + agent CLIs
#   final   -> sanity check + entrypoint
#
# Build with BuildKit (default in current Docker):
#   docker buildx build --platform linux/amd64 -t kingfs/ctfer:dev docker

ARG UBUNTU_IMAGE=ubuntu:24.04
ARG NODE_IMAGE=node:24-bookworm-slim
ARG GO_VERSION

# ===========================================================================
# 0) small shared base for network downloads
# ===========================================================================
FROM ${UBUNTU_IMAGE} AS download-base

ENV DEBIAN_FRONTEND=noninteractive

# Keep apt resilient. GitHub-hosted runners live in Azure and repeatedly timed
# out on archive.ubuntu.com:80, which fails the whole image; prefer the Azure
# mirror and fall back to the default host.
RUN printf 'Acquire::Retries "5";\nAcquire::http::Timeout "60";\nAcquire::https::Timeout "60";\n' \
      > /etc/apt/apt.conf.d/80-retries \
 && set -eux \
 && for host in azure.archive.ubuntu.com archive.ubuntu.com; do \
      sed -i -E "s#http://(archive|security)\\.ubuntu\\.com/ubuntu#http://${host}/ubuntu#g" \
        /etc/apt/sources.list.d/ubuntu.sources; \
      rm -rf /var/lib/apt/lists/*; \
      if apt-get update; then echo "apt mirror: ${host}"; break; fi; \
      echo "apt mirror ${host} unusable" >&2; \
    done

RUN apt-get update \
 && for attempt in 1 2 3; do \
      apt-get install -y --no-install-recommends \
        ca-certificates curl wget unzip zip tar xz-utils gzip bzip2 file jq git debconf \
      && break; \
      echo "apt install attempt ${attempt} failed" >&2; sleep 10; \
    done \
 && command -v curl >/dev/null \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
           /usr/share/doc/* /usr/share/man/* /usr/share/info/* /tmp/*

# ===========================================================================
# 1) assets: third-party release binaries and data files
# ===========================================================================
FROM download-base AS assets

ARG TARGETARCH
ARG GITHUB_MIRROR=""
ARG WITH_GHIDRA=1
ARG WITH_JAVA=1
ARG WITH_SECLISTS=1
ARG WITH_FULL_SECLISTS=0
ARG WITH_NUCLEI_TEMPLATES=1
ARG WITH_KNOWLEDGE=1
ARG WITH_CRAFT=1
ARG CRAFT_VERSION=0.6.1

COPY install-assets.sh /usr/local/bin/install-assets.sh
RUN chmod 0755 /usr/local/bin/install-assets.sh \
 && TARGETARCH="${TARGETARCH}" \
    GITHUB_MIRROR="${GITHUB_MIRROR}" \
    WITH_GHIDRA="${WITH_GHIDRA}" \
    WITH_JAVA="${WITH_JAVA}" \
    WITH_SECLISTS="${WITH_SECLISTS}" \
    WITH_FULL_SECLISTS="${WITH_FULL_SECLISTS}" \
    WITH_NUCLEI_TEMPLATES="${WITH_NUCLEI_TEMPLATES}" \
    WITH_KNOWLEDGE="${WITH_KNOWLEDGE}" \
    WITH_CRAFT="${WITH_CRAFT}" \
    CRAFT_VERSION="${CRAFT_VERSION}" \
    /usr/local/bin/install-assets.sh \
 && rm -f /usr/local/bin/install-assets.sh

# ===========================================================================
# 2) Go toolchain (official tarball, no distribution package lag)
# ===========================================================================
FROM download-base AS golang

ARG TARGETARCH
ARG GO_VERSION

RUN : "${GO_VERSION:?GO_VERSION is required (source docker/versions.env)}" \
 && case "${TARGETARCH}" in \
      amd64) goarch=amd64 ;; \
      arm64) goarch=arm64 ;; \
      *) echo "unsupported TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; \
    esac \
 && curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 --max-time 900 \
      "https://go.dev/dl/go${GO_VERSION}.linux-${goarch}.tar.gz" -o /tmp/go.tar.gz \
 && tar -xzf /tmp/go.tar.gz -C /usr/local \
 && rm -rf /tmp/go.tar.gz \
           /usr/local/go/test /usr/local/go/api /usr/local/go/doc /usr/local/go/misc

# ===========================================================================
# 3) Python CTF toolchain
# ===========================================================================
FROM download-base AS python

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      python3 python3-venv python3-dev build-essential pkg-config cmake \
      libffi-dev libssl-dev libgmp-dev libmpfr-dev libmpc-dev \
      libxml2-dev libxslt1-dev zlib1g-dev libmagic-dev libpcap-dev \
      liblzma-dev libyara-dev libjpeg-dev libpng-dev libfreetype6-dev \
      libtiff-dev libwebp-dev libgomp1 \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
           /usr/share/doc/* /usr/share/man/* /usr/share/info/* /tmp/*

COPY requirements-tools.txt /tmp/requirements-tools.txt
# The Python httpx console script is removed: /opt/venv/bin comes first on
# PATH and would otherwise shadow the ProjectDiscovery httpx binary from the
# assets stage. The httpx *library* remains importable.
RUN python3 -m venv /opt/venv \
 && /opt/venv/bin/pip install --upgrade pip setuptools wheel \
 && /opt/venv/bin/pip install --no-compile -r /tmp/requirements-tools.txt \
 && rm -f /opt/venv/bin/httpx \
 && find /opt/venv -type d -name '__pycache__' -prune -exec rm -rf '{}' + \
 && find /opt/venv -name '*.pyc' -delete \
 && rm -rf /tmp/requirements-tools.txt /root/.cache /root/.cache/pip

# ===========================================================================
# 4) Node.js 24 runtime (required by dsh: node >= 24.9)
# ===========================================================================
FROM ${NODE_IMAGE} AS node

# ===========================================================================
# 5) runtime: Ubuntu toolchain + everything above + agent CLIs
# ===========================================================================
FROM download-base AS runtime

ARG TARGETARCH
ARG WITH_JAVA=1
ARG WITH_RUBY=1
ARG WITH_PLAYWRIGHT=1
ARG WITH_GHIDRA=1
ARG WITH_REA=1
ARG WITH_CRAFT=1
ARG PI_VERSION
ARG CODEX_VERSION
ARG DSH_VERSION
ARG PNPM_VERSION
ARG REA_VERSION
ARG CRAFT_VERSION
ARG BASE_TAG
# Optional large toolchains: off by default so the default image stays focused.
ARG WITH_DOTNET=0
ARG WITH_SAGE=0
ARG WITH_MOBILE=0
ARG WITH_RUST=0

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=UTC \
    DEBIAN_FRONTEND=noninteractive \
    PATH=/opt/venv/bin:/opt/jdk-25/bin:/usr/local/go/bin:/root/go/bin:/root/.dotnet/tools:/usr/local/bin:/usr/bin:/usr/sbin:/bin:/sbin \
    GOROOT=/usr/local/go \
    GOPATH=/root/go \
    GOMODCACHE=/root/go/pkg/mod \
    GOTOOLCHAIN=local \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PLAYWRIGHT_BROWSERS_PATH=/opt/playwright \
    SECLISTS=/opt/seclists \
    WORDLISTS=/opt/seclists \
    NUCLEI_TEMPLATES=/opt/nuclei-templates \
    GHIDRA_HOME=/opt/ghidra \
    GHIDRA_INSTALL_DIR=/opt/ghidra \
    OMP_NUM_THREADS=4 \
    JAVA_HOME=/opt/jdk-25 \
    UV_TOOL_DIR=/opt/uv-tools \
    UV_TOOL_BIN_DIR=/usr/local/bin \
    SEMGREP_ENABLE_VERSION_CHECK=0 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1 \
    NPM_CONFIG_FUND=false \
    NPM_CONFIG_AUDIT=false \
    NPM_CONFIG_UPDATE_NOTIFIER=false \
    WITH_JAVA="${WITH_JAVA}" \
    WITH_RUBY="${WITH_RUBY}" \
    WITH_PLAYWRIGHT="${WITH_PLAYWRIGHT}" \
    WITH_GHIDRA="${WITH_GHIDRA}" \
    WITH_REA="${WITH_REA}" \
    WITH_CRAFT="${WITH_CRAFT}"

SHELL ["/bin/bash", "-c"]

# --- apt toolchain ---------------------------------------------------------
# Everything is installed and cleaned in one layer so apt lists/docs never
# survive into the image. i386 is enabled so wine can run 32-bit PE binaries
# (Windows reversing challenges).
RUN echo "wireshark-common wireshark-common/install-setuid boolean false" \
      | debconf-set-selections \
 && if [ "${TARGETARCH}" = "amd64" ]; then dpkg --add-architecture i386; fi \
 && apt-get update \
 && pkgs="ca-certificates curl wget git openssh-client sshpass rsync \
      bash less vim tmux tree procps psmisc lsof htop file debconf \
      jq ripgrep fd-find fzf shellcheck xxd bsdextrautils \
      unzip zip p7zip-full xz-utils zstd bzip2 gzip tar \
      netcat-openbsd ncat socat telnet net-tools dnsutils whois \
      traceroute iproute2 iputils-ping \
      build-essential make cmake pkg-config nasm \
      gdb gdb-multiarch gdbserver libc6-dbg strace ltrace rlwrap valgrind \
      binutils patchelf binwalk upx-ucl \
      libssl3t64 libffi8 libgmp10 libmpfr6 libmpc3 libxml2 libxslt1.1 \
      zlib1g libmagic1t64 libpcap0.8t64 libgomp1 libkrb5-dev libsasl2-dev \
      libffi-dev libseccomp-dev zlib1g-dev libyaml-dev libssl-dev \
      libreadline-dev libedit-dev \
      libimage-exiftool-perl \
      openssl sqlite3 redis-tools redis-server mariadb-client postgresql-client \
      nmap masscan tcpdump tshark \
      openvpn wireguard-tools proxychains4 \
      smbclient samba-common-bin ldap-utils snmp swaks sngrep mosquitto-clients \
      yara sleuthkit foremost testdisk ewf-tools hashdeep ssdeep \
      steghide pngcheck sox ffmpeg qpdf poppler-utils \
      imagemagick zbar-tools qrencode \
      radare2 qemu-user qemu-system-x86 \
      hashcat john pari-gp gmp-ecm singular bc \
      hydra pcapfix lftp sipvicious protobuf-compiler apache2-utils \
      afl++ clang llvm lld \
      python3 python3-venv python3-dev sqlmap nikto whatweb gobuster checksec php-cli" \
 && if [ "${WITH_RUBY}" = "1" ]; then pkgs="$pkgs ruby ruby-dev"; fi \
 && if [ "${TARGETARCH}" = "amd64" ]; then pkgs="$pkgs gcc-multilib g++-multilib libc6-dev-i386"; fi \
 && apt-get install -y --no-install-recommends $pkgs \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
           /usr/share/doc/* /usr/share/man/* /usr/share/info/* \
           /usr/share/locale/* /tmp/* /var/tmp/* \
 && mkdir -p /usr/share/man/man1 /usr/share/man/man8 /usr/share/doc

# --- best-effort apt extras ------------------------------------------------
# These either need i386, or are missing/renamed on some Ubuntu mirrors. A
# failure must not break the build: selftest reports them as optional.
#
# apksigner pulls a headless JRE whose post-install scripts update
# alternatives under /usr/share/man, so the directory must exist (we prune the
# man pages above). If anything still fails, repair dpkg state here: a broken
# dpkg would make the later `playwright install --with-deps` apt call fail.
RUN apt-get update \
 && (extras="wine wine64 apksigner zipalign ftp"; \
     if [ "${TARGETARCH}" = "amd64" ]; then extras="$extras wine32:i386"; fi; \
     apt-get install -y --no-install-recommends $extras \
     || { echo "WARN: optional apt tools unavailable; repairing dpkg state" >&2; \
          dpkg --configure -a || true; apt-get -f install -y || true; }) \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
           /usr/share/doc/* /usr/share/man/* /usr/share/info/* \
           /usr/share/locale/* /tmp/* /var/tmp/* \
 && mkdir -p /usr/share/man/man1 /usr/share/man/man8 /usr/share/doc

# --- optional large toolchains ---------------------------------------------
# Kept in one conditional layer: a default build does not pay for them, and a
# missing mirror package must not fail the core image.
RUN set -eu; \
    optional=0; \
    [ "$WITH_DOTNET" = "1" ] && optional=1; \
    [ "$WITH_MOBILE" = "1" ] && optional=1; \
    [ "$WITH_RUST" = "1" ] && optional=1; \
    if [ "$optional" = "1" ]; then \
      apt-get update; \
      if [ "$WITH_DOTNET" = "1" ]; then \
        apt-get install -y --no-install-recommends mono-devel mono-utils \
          || echo "WARN: mono packages unavailable" >&2; \
        apt-get install -y --no-install-recommends dotnet-sdk-8.0 \
          || echo "WARN: dotnet-sdk-8.0 unavailable; monodis/ikdasm only" >&2; \
      fi; \
      if [ "$WITH_MOBILE" = "1" ]; then \
        apt-get install -y --no-install-recommends adb \
          || echo "WARN: adb unavailable" >&2; \
      fi; \
      if [ "$WITH_RUST" = "1" ]; then \
        apt-get install -y --no-install-recommends rustc cargo \
          || echo "WARN: rustc/cargo unavailable" >&2; \
      fi; \
      dpkg --configure -a || true; \
      rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
             /usr/share/doc/* /usr/share/man/* /usr/share/info/* \
             /usr/share/locale/* /tmp/* /var/tmp/*; \
      mkdir -p /usr/share/man/man1 /usr/share/man/man8 /usr/share/doc; \
    fi

# --- copied runtimes and assets -------------------------------------------
COPY --from=python /opt/venv /opt/venv
COPY --from=golang /usr/local/go /usr/local/go
COPY --from=assets /out/bin/ /usr/local/bin/
COPY --from=assets /out/opt/ /opt/
COPY --from=assets /out/seclists/ /opt/seclists/
COPY --from=assets /out/nuclei-templates/ /opt/nuclei-templates/
COPY --from=assets /out/knowledge/ /opt/knowledge/

# Function-level Ghidra decompile/disassemble scripts (agent-friendly JSON).
COPY ghidra-scripts/ /opt/ghidra/customScripts/

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
COPY --from=node /usr/local/include/node /usr/local/include/node

# COPY dereferences the npm/npx symlinks from the Node image, which breaks
# their relative require('../lib/cli.js'). Recreate them explicitly.
RUN rm -f /usr/local/bin/npm /usr/local/bin/npx \
 && ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

# --- agent CLIs, wrappers, Playwright, final cleanup -----------------------
COPY TOOLS.md /opt/ctf/TOOLS.md
COPY MANIFEST.yaml /opt/ctf/MANIFEST.yaml
COPY versions.env /opt/ctf/versions.env
COPY fingerprints.md /opt/ctf/fingerprints.md
COPY playbooks/ /opt/ctf/playbooks/
COPY requirements-extra.txt /tmp/requirements-extra.txt
COPY ctf-manifest /usr/local/bin/ctf-manifest
COPY ctf-capabilities /usr/local/bin/ctf-capabilities
COPY runtime-AGENTS.md /opt/ctf/AGENTS.md
COPY selftest.sh /opt/ctf/selftest.sh
COPY entrypoint.sh /usr/local/bin/ctfer-entrypoint
COPY install-harness.sh /usr/local/bin/install-harness.sh
COPY install-runtime.sh /usr/local/bin/install-runtime.sh
COPY verify-harness.sh /opt/ctf/verify-harness.sh

RUN chmod 0755 /opt/ctf/selftest.sh /usr/local/bin/ctfer-entrypoint \
              /usr/local/bin/ctf-manifest /usr/local/bin/ctf-capabilities \
              /usr/local/bin/install-runtime.sh \
              /usr/local/bin/install-harness.sh /opt/ctf/verify-harness.sh \
 && : "${BASE_TAG:?BASE_TAG is required (source docker/versions.env)}" \
 && sed -i "s|^BASE_TAG=.*|BASE_TAG=${BASE_TAG}|" /opt/ctf/versions.env \
 && { cat /opt/ctf/playbooks/README.md; \
      for f in /opt/ctf/playbooks/*.md; do \
        case "$f" in */README.md) continue;; esac; \
        printf '\n\n## %s\n\n' "$(basename "$f" .md)"; cat "$f"; \
      done; } > /opt/ctf/playbooks.md \
 && PI_VERSION="${PI_VERSION}" \
    CODEX_VERSION="${CODEX_VERSION}" \
    DSH_VERSION="${DSH_VERSION}" \
    /usr/local/bin/install-harness.sh \
 && rm -f /usr/local/bin/install-harness.sh \
 && TARGETARCH="${TARGETARCH}" \
    WITH_JAVA="${WITH_JAVA}" \
    WITH_RUBY="${WITH_RUBY}" \
    WITH_PLAYWRIGHT="${WITH_PLAYWRIGHT}" \
    WITH_GHIDRA="${WITH_GHIDRA}" \
    WITH_REA="${WITH_REA}" \
    WITH_CRAFT="${WITH_CRAFT}" \
    WITH_DOTNET="${WITH_DOTNET}" \
    WITH_SAGE="${WITH_SAGE}" \
    WITH_MOBILE="${WITH_MOBILE}" \
    WITH_RUST="${WITH_RUST}" \
    PNPM_VERSION="${PNPM_VERSION}" \
    REA_VERSION="${REA_VERSION}" \
    CRAFT_VERSION="${CRAFT_VERSION}" \
    /usr/local/bin/install-runtime.sh \
 && rm -f /usr/local/bin/install-runtime.sh \
 && /opt/ctf/verify-harness.sh

WORKDIR /work
RUN mkdir -p /work/handouts /work/.spill /root/.config

# ===========================================================================
# 6) final
# ===========================================================================
FROM runtime AS final

# Never let a build-time proxy leak into the runtime environment.
RUN if env | grep -qiE '^(http|https|all|no)_proxy='; then \
      echo "ERROR: a proxy variable leaked into the image environment" >&2; \
      env | grep -iE '^(http|https|all|no)_proxy=' >&2; \
      exit 1; \
    fi

EXPOSE 3080

ENTRYPOINT ["/usr/local/bin/ctfer-entrypoint"]
CMD ["bash"]
