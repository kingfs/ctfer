# ctfer

一个用于 CTF 比赛与 AI agent 实战的「开箱即用」Docker 镜像：

- **开发运行时**：Python 3.12、Node.js 24（npm / pnpm / bun）、Go 1.27、JDK 25（Temurin）、Ruby 3.2、Clang/LLVM
- **Agent harness**：[Pi](https://pi.dev)、[OpenAI Codex CLI](https://github.com/openai/codex)、[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（`pi` / `codex` / `dsh`）
- **Agent 原生逆向**：[REA](https://github.com/morluto/rea)（`rea`，MCP 服务器 + CLI）、[Craft Anything](https://github.com/storytold/craft-anything)（`craft-anything-cli`，早期 alpha）
- **CTF 工具链**：Web、Pwn/Fuzz、Reverse（含 Ghidra 函数级 JSON 反编译、wine 跑 PE）、Crypto、Forensics/Stego、Network/AD、云原生
- **知识资产**：HackTricks / PayloadsAllTheThings / InternalAllTheThings（`/opt/knowledge`，可用 `rg` 检索）、`ctf-fingerprints`、`ctf-playbooks`
- **数据**：精选 SecLists、rockyou（gzip）、nuclei-templates、Ghidra、Playwright Chromium

镜像发布在 Docker Hub：[`kingfs/ctfer`](https://hub.docker.com/r/kingfs/ctfer)。
打 `v*` tag 后由 GitHub Actions 自动构建 `linux/amd64` + `linux/arm64` 多架构镜像、跑烟测并推送。

## 快速使用

```bash
# 交互式 shell，当前目录挂载到 /work
docker run --rm -it -v "$PWD:/work" kingfs/ctfer:latest

# 工具目录 / 自检
docker run --rm kingfs/ctfer:latest ctf-tools
docker run --rm kingfs/ctfer:latest ctf-selftest
# 机器可读组件清单（v0.1.2+）
docker run --rm kingfs/ctfer:latest ctf-manifest pwn

# 三个 agent harness（API key 运行时注入，不打进镜像）
docker run --rm -it -v "$PWD:/work" -e OPENAI_API_KEY kingfs/ctfer:latest pi
docker run --rm -it -v "$PWD:/work" -e OPENAI_API_KEY kingfs/ctfer:latest codex
docker run --rm -it -v "$PWD:/work" -e DEEPSEEK_API_KEY kingfs/ctfer:latest dsh

# DSH Web UI（DSH 0.2.2 拒绝 0.0.0.0，需绑定容器 eth0 地址后再用 -p 发布）
docker run --rm -p 3080:3080 -e DEEPSEEK_API_KEY \
  kingfs/ctfer:latest \
  bash -lc 'exec dsh web --host "$(hostname -i | cut -d" " -f1)" --port 3080 --no-open --public-url http://127.0.0.1:3080'
# 然后打开日志中打印的 http://127.0.0.1:3080/?token=... 链接
```

镜像以 `root` 运行，`/work` 是默认工作目录；它只是工具集合，不是安全边界。
请只在获得授权的目标上使用。

## 组件清单（manifest）

镜像内维护一份按功能分类的机器可读清单 `/opt/ctf/MANIFEST.yaml`，并提供
`ctf-manifest` 查询命令：

```bash
ctf-manifest                         # 分类与数量
ctf-manifest pwn                     # 某一类的组件、命令、路径
ctf-manifest search jwt              # 按名称/命令/描述搜索
ctf-manifest show gdb                # 查看完整条目
ctf-manifest commands ad             # 只列命令名（TSV）
ctf-manifest json | jq               # 机器可读 JSON
```

| 分类 | 内容 |
|---|---|
| `base` | OS、Python/Node/Go/JDK/Ruby/Clang、编译链、常用 CLI |
| `harness` | `pi`、`codex`、`dsh`、`rea`（MCP 逆向） |
| `web` | 目录/参数发现、注入、JWT、GraphQL、OOB、浏览器、源码审计、OCR |
| `pwn` | 调试、ELF/ROP、符号执行、**AFL++ fuzz**、qemu、32 位编译 |
| `reverse` | Ghidra（含 `decompile`/`disassemble` JSON）、rea、craft-anything、**wine**、jadx、apktool；`.NET`（`WITH_DOTNET=1`） |
| `crypto` | z3/sympy/gmpy2/fpylll、PARI/GP、RsaCtfTool、chepy、web3、hashcat/john；SageMath（`WITH_SAGE=1`） |
| `forensics` | 流量（含 pcapfix 修复）、内存、磁盘、文档、固件 |
| `stego` | 图片/音频/二维码隐写 |
| `network` | 扫描、连接、hydra、FTP、SIP、VPN、代理、隧道 |
| `ad` | impacket、nxc、bloodyAD、coercer、kerbrute、certipy、bloodhound、evil-winrm、PEASS |
| `cloud` | kubectl、aws、mc（S3/MinIO） |
| `data` | SecLists、rockyou、nuclei 模板、Playwright、**知识库、fingerprints、分类 playbooks** |
| `helpers` | `ctf-manifest`、`ctf-capabilities`、`ctf-tools`、`ctf-selftest`、`ctf-fingerprints`、`ctf-playbooks` |

> 说明：manifest 与 `ctf-manifest` 自 `v0.1.2` 起随镜像发布；更早的 `v0.1.1`
> 只有 `ctf-tools` / `ctf-selftest`。不重建镜像时，也可以直接阅读仓库里的
> [`docker/MANIFEST.yaml`](docker/MANIFEST.yaml)。

## 发布流程

发布分两级，由 `.github/workflows/release.yml` **一个 workflow** 完成
“检测 → 构建 → 推送 → 打 tag”。这样 `GITHUB_TOKEN` 创建的 tag 不会再次触发
workflow，也不会出现“tag 打了但镜像没发”的半成品。

### 1. 每日 harness patch（自动）

每天 02:00（Asia/Shanghai）检查 npm registry 上 `pi` / `codex` / `dsh` 的
`latest`。任意一个比 `docker/versions.env` 里的版本新，就：

1. 把有更新的 harness 版本写入 `docker/versions.env` 和 `docker/MANIFEST.yaml`；
2. 从 `BASE_TAG`（最近一次全量构建的 tag）出发，用 `docker/Dockerfile.patch`
   只重装三个 harness；
3. 在两个 native runner 上烟测；
4. 推送 `vX.Y.(Z+1)` 多架构 manifest；
5. 提交版本变更并打 tag。

patch 镜像只多一个 harness 层，体积恒定，不会在旧 patch 上继续叠加。

### 2. 手动全量（minor/major）

需要刷新 apt/pip/npm/基础镜像等全部组件时，手动打一个 **minor/major** tag：

```bash
git tag v0.4.0
git push origin v0.4.0
```

`vX.Y.0` / `vX.0.0` 会走 `docker/Dockerfile` 从头构建（约 40 分钟/架构），
成功后把 `BASE_TAG` 更新为该 tag。也可以从 Actions 页面
`workflow_dispatch`：

| 输入 | 说明 |
|---|---|
| `mode=full` | 从头构建；`image_tag` 留空则自动取下一个 minor tag |
| `mode=patch` | 强制走增量；`image_tag` 可指定 patch tag |
| `mode=auto` | 只检测，有更新才 patch |
| `dry_run` | 默认 `true`，只 plan + preflight，不构建/推送 |
| `push_image` | 勾选后才发布最终多架构 tag |
| `with_ghidra` | 全量构建是否包含 Ghidra |
| `with_dotnet` / `with_sage` / `with_mobile` / `with_rust` | 全量构建的可选大工具链（默认 `0`） |

> tag 必须打在 `main` 上；workflow 会校验 tag 是 `origin/main` 的祖先。
> `BASE_TAG` 由全量发布成功后自动更新，patch 构建永远从它出发。

推送的 tag 别名：`vX.Y.Z`、`X.Y.Z`、`X.Y`、`X`、`latest`、`sha-<短 commit>`。

### 仓库 Secrets

在 GitHub 仓库 `Settings → Secrets and variables → Actions` 配置：

| Secret | 说明 |
|---|---|
| `DOCKERHUB_USERNAME` | Docker Hub 用户名（`kingfs`） |
| `DOCKERHUB_TOKEN` | Docker Hub Access Token（Read & Write 即可） |

## 构建

CI 构建 `linux/amd64` + `linux/arm64` 多架构 manifest。本地构建：

```bash
# 推荐：在 amd64 机器上构建
docker buildx build --platform linux/amd64 --load -t kingfs/ctfer:dev docker

# 或者直接用仓库里的封装（默认 linux/amd64）
./scripts/build.sh
```

> 在 arm64 主机上构建 `linux/arm64` 是原生速度；构建 `linux/amd64` 会走 QEMU，
> 可能耗时数小时。日常请交给 GitHub Actions，或先跑 `./scripts/preflight.py`。

### 构建参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `GO_VERSION` | 见 `docker/versions.env` | Go 官方 tarball 版本 |
| `WITH_GHIDRA` | `1` | Ghidra headless（约 1 GB 级） |
| `WITH_PLAYWRIGHT` | `1` | Playwright headless Chromium |
| `WITH_JAVA` | `1` | Temurin JDK 25 + jadx/apktool/ysoserial/dex2jar |
| `WITH_RUBY` | `1` | one_gadget/seccomp-tools/zsteg/evil-winrm |
| `WITH_SECLISTS` | `1` | 精选 SecLists + gzip rockyou |
| `WITH_FULL_SECLISTS` | `0` | 完整 SecLists（很大，不建议） |
| `WITH_NUCLEI_TEMPLATES` | `1` | nuclei 模板 |
| `WITH_KNOWLEDGE` | `1` | HackTricks / PayloadsAllTheThings / InternalAllTheThings |
| `WITH_DOTNET` | `0` | Mono/.NET：`monodis`/`ikdasm`，并尝试 `ilspycmd`（约 +300–600 MB） |
| `WITH_SAGE` | `0` | SageMath（micromamba/conda-forge，约 +2 GB，构建很慢） |
| `WITH_MOBILE` | `0` | Android 动态：`adb` + `frida` CLI + `objection` |
| `WITH_RUST` | `0` | `rustc`/`cargo`（只影响编译 Rust，不影响分析） |
| `WITH_REA` | `1` | REA 逆向 MCP 服务器（`rea-agents`，约 +180 MiB） |
| `WITH_CRAFT` | `1` | Craft Anything CLI（约 +150–250 MB，早期 alpha） |
| `WITH_OCR` | `1` | ddddocr + onnxruntime（验证码 OCR，失败不阻塞） |
| `REA_VERSION` / `CRAFT_VERSION` | 见 `docker/versions.env` | 两个 agent 逆向工具的钉版本 |
| `PI_VERSION` / `CODEX_VERSION` / `DSH_VERSION` / `PNPM_VERSION` | 见 `docker/versions.env` | agent harness / pnpm 版本 |

示例：不要 Ghidra，缩小体积：

```bash
# 精简：不要 Ghidra
docker buildx build --platform linux/amd64 \
  --build-arg WITH_GHIDRA=0 -t kingfs/ctfer:slim docker

# 大依赖全开（体积会显著增加）
docker buildx build --platform linux/amd64 \
  --build-arg WITH_DOTNET=1 --build-arg WITH_SAGE=1 \
  --build-arg WITH_MOBILE=1 --build-arg WITH_RUST=1 \
  -t kingfs/ctfer:full docker
```

默认镜像保留多数 CTF 比赛需要的工具；`WITH_DOTNET`/`WITH_SAGE`/`WITH_MOBILE`/
`WITH_RUST` 都不进默认档。构建后用 `ctf-capabilities --json` 查看本次构建实际
具备的能力（含 `ok`/`path`/`blocker`）。

## 体积与缓存

镜像刻意做了这些清理：

- 多阶段构建：下载/编译产物只在最终镜像保留必要文件；
- apt：`--no-install-recommends`，删除 `/var/lib/apt/lists`、`/var/cache/apt`、文档、man、locale；
- Python：`PIP_NO_CACHE_DIR=1 --no-compile`，删除 `__pycache__`/`*.pyc`；
- Node：`npm cache clean --force`，删除 `~/.npm`；
- Ruby：`gem cleanup`，删除 gem cache；
- Go：删除 `test/`、`api/`、`doc/`、`misc/`；
- Ghidra：删除 docs 与 Features 下的 `src`；
- 所有临时文件在同一层内删除，避免“删了但还在下层”的体积浪费。

CI 会打印镜像未压缩大小；Docker Hub 拉取时传输的是压缩层。

## 目录

```text
.
├── .github/workflows/release.yml  # 检测 -> 构建 -> 烟测 -> 推送 -> 打 tag
├── AGENTS.md                      # 仓库维护 agent 指南
├── docker/
│   ├── Dockerfile                 # 多阶段构建
│   ├── Dockerfile.patch           # patch：FROM 全量 tag，只重装 harness
│   ├── versions.env               # 钉版本唯一事实源（含 BASE_TAG）
│   ├── MANIFEST.yaml              # 机器可读组件清单（source of truth）
│   ├── ctf-manifest               # 清单查询 CLI（ctf-manifest）
│   ├── ctf-capabilities           # 运行时能力验证（ctf-capabilities）
│   ├── install-assets.sh          # GitHub Releases / 数据文件 / 知识库
│   ├── install-harness.sh         # pi / codex / dsh 安装（full + patch 共用）
│   ├── install-runtime.sh         # gem、wrapper、Playwright、pnpm、rea
│   ├── verify-harness.sh          # 断言镜像内 harness 版本
│   ├── requirements-tools.txt     # Python CTF 工具链（核心）
│   ├── requirements-extra.txt     # Python 扩展（chepy/fickling/web3/…，失败不阻塞）
│   ├── ghidra-scripts/            # Ghidra 函数级 JSON 反编译脚本
│   ├── fingerprints.md            # 产品指纹/默认凭据（ctf-fingerprints）
│   ├── playbooks/                 # 分题型作战手册（ctf-playbooks <category>）
│   ├── TOOLS.md                   # 镜像内工具目录（ctf-tools）
│   ├── runtime-AGENTS.md          # 镜像内 agent 约定（/opt/ctf/AGENTS.md）
│   ├── selftest.sh                # ctf-selftest
│   └── entrypoint.sh
├── docs/
│   └── release-strategy.md        # 两级发布策略的可行性分析与设计
├── scripts/
│   ├── build.sh                   # 本地构建封装
│   ├── plan-release.py            # 版本检测 / 下一个 tag / 构建模式
│   ├── preflight.py               # 构建前预检（full / harness scope）
│   └── smoke-test.sh              # 本地烟测
└── README.md
```

## 已知限制

- **多架构差异**：`linux/amd64` 是完整目标。`linux/arm64` 缺 32 位 x86 工具链
  （`gcc-multilib`、`g++-multilib`、`libc6-dev-i386`、`wine32:i386`）以及上游仅发
  amd64 的 `pwninit`、`kerbrute`、`craft-anything`、`stegseek`；其余工具在 arm64
  上原生可用（Ghidra/JDK/jadx 是纯 Java，Go/Rust 工具上游有 arm64 资产）。
- 默认不包含 SageMath、.NET 工具链、移动端动态和 Rust；分别由
  `WITH_SAGE=1` / `WITH_DOTNET=1` / `WITH_MOBILE=1` / `WITH_RUST=1` 选择性构建。
  Metasploit、GPU hashcat、Windows RE 套件仍不包含（体积/许可/驱动原因）。
- `wine`/`wine32` 依赖 i386 架构；若上游源缺少某个包，会在构建日志里 `WARN`，
  `ctf-selftest` 只把它列为 optional，不影响镜像可用性。
- `rea`、`craft-anything-cli`、`nuclei-templates`、知识库、PEASS 等来自 GitHub Releases
  或仓库克隆的工具属于 optional：上游网络失败时缺失，不阻塞构建。
- `craft-anything` 上游自标 **early alpha**，行为可能随版本变化，已钉版本。
- `decompile` / `disassemble` 依赖 Ghidra 能加载 Gson；若某版 Ghidra 不兼容，
  自检会显示 optional 缺失，`ghidra-headless` 仍可用。
- `john` 使用 Ubuntu 自带的 1.9.0（非 jumbo），仅支持 crypt(3) 类哈希；更多哈希格式
  请用 `hashcat`，或在容器内自行安装 jumbo 版。
- 工具版本来自各项目 **latest release**（agent CLI 与 Go 固定版本），
  因此不同时间构建的镜像不是逐字节可复现；如需固定，给 `install-assets.sh`
  增加版本变量即可。
- Ghidra 12 需要 JDK 25；镜像从 Adoptium 下载 Temurin 25（Ubuntu 24.04 只有 21）。
- 镜像不内置任何 API key、flag 或私有 token；所有密钥运行时注入。
- 少数 source-clone 工具（如 `graphw00f`）属于 optional，缺失不影响核心自检。

## 安全与合规

- 只在授权的 CTF 环境/目标中使用；
- 不要用镜像内的工具扫描或攻击非授权基础设施；
- 平台/比赛若要求提交 flag，请遵循比赛规则；
- 发现镜像构建问题请开 issue 或直接改 `docker/` 后打新 tag。
