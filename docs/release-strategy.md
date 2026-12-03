# 两级发布策略：harness 日更（patch） + 定期全量（minor/major）

> **已废弃（v0.4.1 起）。** 本文描述的 `BASE_TAG` + `Dockerfile.patch` 增量方案
> 已被移除：`BASE_TAG` 需要人工/自动回写，一旦某次 `publish` 被跳过就会漂移，
> 进而让后续 patch 从错误的基线构建。现在只有一条路径——任何 `vX.Y.Z` tag 都按
> `docker/MANIFEST.yaml` 的钉版本从 `docker/Dockerfile` 全量构建并发布，日更也走
> 同一条路径。下面保留原始分析作为历史记录。

> 状态：已按最终决策实现（见 §0.1）；本文保留可行性分析过程，供后续调整参考。
> 目标：每天自动检查 `pi` / `codex` / `dsh` 三个 harness，有更新就基于已有镜像做
> **增量 patch 发布**；minor/major 时，从 `docker/Dockerfile` **全量重建**。

## 0. 结论

**可行，而且和当前仓库结构契合度很高。** 现有 Dockerfile 已经把三个 harness 的版本
集中在 `ARG`，镜像又是多阶段构建，增量构建只需要在已有镜像上追加一个 npm 层。

推荐把发布拆成两条路径：

| 路径 | 触发 | 构建方式 | 版本号 |
|---|---|---|---|
| **patch（日更）** | schedule 检测到 harness 新版本 | `FROM <最近一次全量 tag>` + 只重装 harness 层 | `vX.Y.(Z+1)` |
| **full（全量）** | 手动 minor/major tag、`workflow_dispatch mode=full` | `docker/Dockerfile` 从头构建 | `vX.(Y+1).0` / `v(X+1).0.0` |

### 0.1 最终决策（已落地）

1. **patch 的 base 用最近一次全量 tag**（`BASE_TAG`），不在上一个 patch 号上叠加。
2. **tag 与上游 semver 解耦**：上游 codex/pi/dsh 无论 patch/minor/major，对 ctfer
   都只是 patch+1；ctfer 自己的 minor/major 只由人工决定。
3. **不启用自动月度 full**：全量构建由人工推 minor/major tag（或
   `workflow_dispatch mode=full`）触发。
4. **main 允许 bot 直接 commit/tag**；tag 必须落在 main 上，workflow 会校验 tag
   是 `origin/main` 的祖先。
5. **patch 范围只有 pi/codex/dsh 三个 harness**；pnpm/rea/craft 等只在全量构建时刷新。

关键结论：

1. **增量构建本身没有技术障碍**：`FROM kingfs/ctfer:<tag>` 会按 `--platform` 自动解析
   多架构 manifest 的对应架构，再用 `imagetools create` 合并即可。
2. **最大的坑是层膨胀，而不是“能不能增量”**。Docker 层是只追加的：在旧镜像上装新
   harness，旧版本文件仍然留在下层。如果每次都 `FROM 上一个 patch`，镜像会随 patch
   数量线性增长。
3. **推荐 patch 的 base 用“最近一次全量 tag”，而不是“上一个 patch tag”**：
   每次 patch 只多一层（约 300 MB），镜像体积恒定，也不依赖中间 tag 是否还在。
   这仍然满足“只更新 harness 部分”，只是把“必要组件”的粒度从“本次变更的 harness”
   放宽到“三个 harness 整体一层”，换来体积稳定和可重建性。
4. **`GITHUB_TOKEN` 创建的 tag 不会触发新的 workflow**（GitHub 防递归）。所以日更
   必须在**同一个 workflow** 内完成“构建 → 推送 → 打 tag”，不能设计成
   “日更 workflow 打 tag → `release.yml` 再构建”，否则永远不会触发。
5. **资源上非常划算**：patch 约 10–15 分钟/架构、推送约 300 MB；full 约 40 分钟/
   架构、推送约 4.3 GB。日更 patch 的边际成本只有全量的约 1/14。

---

## 1. 现状盘点（改造前，v0.3.3）

### 1.1 现有流水线

`.github/workflows/docker.yml`（改造前）：

```
push tag v* / workflow_dispatch
  └─ lint（shellcheck + docker buildx --check + preflight）
      └─ build matrix（amd64: ubuntu-latest / arm64: ubuntu-24.04-arm，native）
          ├─ buildx build --push → kingfs/ctfer:build-<arch>
          └─ docker pull + ctf-selftest + 版本冒烟
              └─ release（imagetools create 合并多架构）
                  └─ vX.Y.Z / X.Y.Z / X.Y / X / latest / sha-<short>
```

- 缓存：`cache-from/to: type=gha, scope=<arch>, mode=max`。
- 临时 per-arch tag 固定为 `build-amd64` / `build-arm64`（每次覆盖）。
- 镜像大小（`docs/toolset-review.md` 附录 C）：amd64 **4.33 GB** / arm64 **3.72 GB**
  （registry 层大小）。
- 全量构建约 **40 分钟/架构**（AGENTS.md 与 preflight 注释）。

### 1.2 版本钉法（改造前）

改造前版本有两份重复来源：

| 位置 | 内容 |
|---|---|
| `docker/Dockerfile:150-152` | `ARG PI_VERSION=1.5.2`、`CODEX_VERSION=0.170.0`、`DSH_VERSION=0.2.2-rc.1` |
| `docker/install-runtime.sh:13-15` | 同样的 `${PI_VERSION:-1.5.2}` 等默认值 |

改造前安装发生在 `install-runtime.sh:242-246`，三个 harness 和 `pnpm` 在**同一条**
`npm install -g` 里。

### 1.3 当前版本 vs 上游最新（2026-12-01 查询 npm registry）

| harness | 当前钉住 | 上游 latest | 差距 |
|---|---|---|---|
| pi (`@earendil-works/pi-coding-agent`) | 1.5.2 | **1.7.0** | minor |
| codex (`@openai/codex`) | 0.170.0 | **0.172.0** | minor |
| dsh (`@deepseek-ai/dsh`) | 0.2.2-rc.1 | **0.2.2-rc.5** | prerelease |

> 三个都落后。也就是说，日更一旦启用，**第一次运行就会立即产生一个 patch 发布**。
> codex 的 `latest` 在 2026-12-01 当天还有更新，日更节奏是有现实依据的。

### 1.4 上游包形态（影响层大小）

| 包 | 自身 unpacked | 依赖形态 |
|---|---|---|
| pi | ~25 MB（1337 files） | 依赖较多（pi-ai/pi-mcp/pi-tui 等），全局安装后约 100–200 MB |
| codex | ~13 KB（3 files） | 通过 `optionalDependencies` 拉平台二进制（`@openai/codex-linux-x64` 等），约 100–200 MB |
| dsh | ~6 MB（536 files） | 大量 `@deepseek-ai/dsh-*` 子包，约 50–100 MB |

三个一起装，新增一层大约 **250–400 MB**。这决定了 patch 推送量的量级。

---

## 2. 需求拆解与可行性

| 需求 | 实现手段 | 可行性 |
|---|---|---|
| 每天检查三个 harness 是否有新版本 | npm registry `dist-tags.latest` + semver 比较 | ✅ 简单，3 个 HTTP 请求 |
| 有更新 → 小版本镜像更新 | patch tag + 增量 Dockerfile | ✅ 见 §3.3 |
| 打 tag 涉及 minor/major → 全量更新 | tag 事件按 patch 位分流到 full 构建 | ✅ 复用现有 Dockerfile |
| patch 基于上个 tag，只更新必要组件 | `FROM <base>` + 只跑 harness 安装层 | ✅ 但要注意层膨胀（§4.1） |
| minor/major 从头构建 | 现有 full 流水线 | ✅ 已具备 |
| 降低 GitHub / Docker Hub 消耗 | 只推新增层、复用 base、按需全量 | ✅ 见 §6 |

**结论：整体可行。** 真正需要设计的是版本状态、tag 语义、失败回滚和层膨胀控制，
不是构建能力本身。

---

## 3. 推荐架构

### 3.1 单一版本状态文件

新增 `docker/versions.env`，作为三个 harness（以及 pnpm/rea/craft）的唯一事实源：

```bash
# 最近一次“全量构建”的 tag；patch 构建的 FROM 基础
BASE_TAG=v0.3.3

# 三个核心 harness（日更范围）
PI_VERSION=1.5.2
CODEX_VERSION=0.170.0
DSH_VERSION=0.2.2-rc.1

# 其他组件：只在全量构建时刷新
PNPM_VERSION=12.21.0
REA_VERSION=6.9.0
CRAFT_VERSION=0.6.1
```

配套改动：

- `docker/Dockerfile` 的 `ARG PI_VERSION` 等**去掉默认值**，改为必填；
  `install-runtime.sh` 里的 `${PI_VERSION:-1.5.2}` 改为 `: "${PI_VERSION:?}"`。
  这样不存在两份默认值漂移，忘记传参时构建会立刻失败，而不是静默装成旧版本。
- `scripts/build.sh` source `versions.env`，把值转成 `--build-arg`。
- `docker/MANIFEST.yaml` 的 `version:` 字段由脚本同步（§4.4），preflight 校验
  `versions.env` 与 `MANIFEST.yaml` 一致。
- `BASE_TAG` 只在全量发布成功后更新；patch 构建永远从它出发。

> 为什么不直接解析 Dockerfile 的 `ARG` 默认值：当前已经有两份默认值，再加一份
> 解析逻辑会更脆弱。一个显式 lock 文件更容易审计和回滚。

### 3.2 全量构建（full）

沿用现有 `docker/Dockerfile`，触发条件：

- 人工 push `vX.Y.0`（minor）或 `vX.0.0`（major）tag；
- `workflow_dispatch` 选择 `mode=full`；
- 可选 guard 触发（patch 层数/体积超阈值，§4.1）；当前实现未启用自动 guard，
  由人工判断何时做全量。

成功后：

1. 把 `BASE_TAG` 更新为新 tag；
2. 提交 `versions.env` + `MANIFEST.yaml`（+ 需要时 `TOOLS.md`）；
3. 创建 git tag 与 GitHub Release。

全量构建会刷新所有**未钉住**的依赖（apt、pip、npm 里没有精确版本的包、基础镜像
`ubuntu:24.04` / `node:24-bookworm-slim` 的 patch 版本）。钉住的 `GO_VERSION`、
`PNPM_VERSION`、`REA_VERSION`、`CRAFT_VERSION` 不会自动变，需要定期人工/脚本 bump。

### 3.3 增量构建（patch）

新增 `docker/Dockerfile.patch`：

```dockerfile
# syntax=docker/dockerfile:1.7
ARG BASE_IMAGE
FROM ${BASE_IMAGE}

ARG PI_VERSION
ARG CODEX_VERSION
ARG DSH_VERSION

COPY install-harness.sh /usr/local/bin/install-harness.sh
COPY verify-harness.sh /opt/ctf/verify-harness.sh
COPY versions.env /opt/ctf/versions.env

# 一次装三个，保持 npm 全局依赖树一致（只装一个可能改动共享依赖，影响另外两个）。
# 版本没变的包也会被重装，但整张镜像只多这一层，体积恒定。
RUN chmod 0755 /usr/local/bin/install-harness.sh /opt/ctf/verify-harness.sh \
 && PI_VERSION="${PI_VERSION}" \
    CODEX_VERSION="${CODEX_VERSION}" \
    DSH_VERSION="${DSH_VERSION}" \
    /usr/local/bin/install-harness.sh \
 && rm -f /usr/local/bin/install-harness.sh

# 镜像内元数据必须同步，否则 ctf-manifest show pi 还是旧版本
COPY MANIFEST.yaml /opt/ctf/MANIFEST.yaml
COPY TOOLS.md /opt/ctf/TOOLS.md

RUN /opt/ctf/verify-harness.sh

# rea 的注册路径是 /usr/local/bin，版本更新后路径不变；重跑一次注册更稳
RUN if command -v rea >/dev/null 2>&1; then \
      timeout 180 rea setup --agent dsh --agent pi --agent codex --yes \
        </dev/null >/dev/null 2>&1 || true; \
    fi
```

> `verify-harness.sh` 从 `/opt/ctf/versions.env` 读取期望版本（也允许环境变量覆盖），
> 用 `node -p "require('/usr/local/lib/node_modules/<pkg>/package.json').version"`
> 断言实际安装版本。full 构建的 Dockerfile 也 COPY 同一个脚本和
> `versions.env`，保证两条路径的自检方式一致。

构建命令（每个架构）：

```bash
docker buildx build \
  --platform "linux/${arch}" \
  --build-arg BASE_IMAGE="kingfs/ctfer@${base_digest}" \
  --build-arg PI_VERSION=... \
  --build-arg CODEX_VERSION=... \
  --build-arg DSH_VERSION=... \
  --file docker/Dockerfile.patch \
  --tag "kingfs/ctfer:build-${run_id}-${arch}" \
  --push \
  docker
```

要点：

- `BASE_IMAGE` 建议按 **digest** 固定（`kingfs/ctfer@sha256:...`），而不是 tag。
  tag 理论上可被覆盖，digest 不会；release notes 里记录 base digest，便于审计。
- `FROM ${BASE_IMAGE}` 在 BuildKit 里会按 `--platform` 解析多架构 manifest，不需要
  QEMU。
- 临时 per-arch tag 用 `run_id` 唯一化（`build-<run_id>-amd64`），避免并发/重跑
  覆盖；最后用 `imagetools create` 合并。
- `Dockerfile.patch` 不重跑 `install-runtime.sh`，所以不会动 Python/Ruby/Playwright/
  Ghidra 等大层，构建时间主要花在拉 base 和 npm 安装上。

### 3.4 触发矩阵

| 事件 | 模式 | base | 版本号 | 构建文件 |
|---|---|---|---|---|
| 每日 schedule，有 harness 更新 | patch | `BASE_TAG`（最近全量） | patch+1 | `Dockerfile.patch` |
| 每日 schedule，无更新 | skip | — | — | — |
| 人工 push `vX.Y.0` / `vX.0.0` | full | 从头 | 用 tag | `Dockerfile` |
| 人工 push `vX.Y.Z`（Z>0） | patch | `BASE_TAG` | 用 tag | `Dockerfile.patch` |
| `workflow_dispatch mode=auto` | 检测，有更新才 patch | `BASE_TAG` | patch+1 | `Dockerfile.patch` |
| `workflow_dispatch mode=patch` | patch | `BASE_TAG` | 输入或 patch+1 | `Dockerfile.patch` |
| `workflow_dispatch mode=full` | full | 从头 | 输入或 minor+1 | `Dockerfile` |

> **tag 语义**：patch = 增量，minor/major = 全量。`workflow_dispatch mode=full`
> 只接受 `vX.Y.0` / `vX.0.0`（或自动计算下一个 minor），避免出现“patch 号但全量
> 构建”的歧义；`mode=patch` 只接受 `Z>0` 的 patch tag。

### 3.5 发布顺序（重要）

推荐顺序：

```
1. plan/detect       计算候选版本、base、next tag；schedule/dispatch 在工作区
                     更新 versions.env/MANIFEST（不提交）
2. preflight         patch 只跑 harness scope；full 跑完整 preflight
3. build (matrix)    构建 + 推送 per-arch 临时 tag
4. smoke (matrix)    两个架构分别 pull + ctf-selftest + 精确版本断言
5. merge manifest    imagetools create → 正式 tag
6. finalize          成功后才：commit 工作区变更 → git tag → Release
```

为什么把 commit/tag 放在构建成功之后：

- `versions.env` 只记录**已经成功发布**的版本；构建失败时它不变，下一次 schedule
  会自然重试，不会出现“版本号已 bump、但镜像没发出去，之后被跳过”的状态。
- 代价是镜像的 `org.opencontainers.image.revision` 标签指向的是 base commit，而不是
  最终的 release commit。可以额外加 `org.ctfer.harness.pi=...` 等 label 做追溯，
  这个代价可以接受。

main 已允许 bot 直接 commit/tag（见 §8），tag 必须落在 main 上。

---

## 4. 关键细节与坑

### 4.1 层膨胀：为什么 base 要用“最近全量 tag”

三种可选方案：

| 方案 | 每次 patch 装什么 | 镜像体积 | 每次推送 | 依赖中间 tag |
|---|---|---|---|---|
| A. `FROM 上一个 patch`，只装本次变更的 harness | 1 个包 | **线性增长**（+100–200 MB/patch） | 最小（~100 MB） | 是（删了中间 tag 就断链） |
| B. `FROM 最近全量 tag`，装三个 harness | 3 个包，一层 | **恒定**（base + 1 层） | ~300 MB | 否 |
| C. `FROM 最近全量 tag`，只装“相对 base 有变化”的 harness | 1–3 个包，各自独立层 | 恒定（base + ≤3 层） | 最小 | 否 |

- **A** 最贴近“基于上一个 tag”的字面要求，CI 推送最省；但一个月 30 个 patch 会让
  镜像从 4.3 GB 涨到 7–9 GB。对公开镜像来说，用户拉取成本和 Docker Hub 存储都会
  变差，得不偿失。
- **B（推荐）** 每次只多一层，镜像恒定在 4.6 GB 左右；推送约 300 MB，仍然只有
  全量的 ~1/14。npm 全局依赖树也保持一致（三个包一起解析）。
- **C** 是进一步优化：需要知道 base 里每个 harness 的版本（可以从
  `git show <BASE_TAG>:docker/versions.env` 读），只装有变化的。推送最小、体积恒定，
  但要处理“只装一个包可能改动共享依赖”的 npm 全局树问题；如果做，建议把三个
  harness 装到隔离 prefix（`/opt/harness/{pi,codex,dsh}`）再 symlink 到
  `/usr/local/bin`，避免共享依赖互相影响。

**推荐 B**。如果坚持 A，必须加 guard：

- patch 数（自 `BASE_TAG` 起）≥ 5，或镜像体积 > 5.5 GB → 下一次强制 full；
- 或人工 minor full 固定重置。

### 4.2 多架构 base 解析

- `FROM ${BASE_IMAGE}` + `--platform linux/arm64` 会解析 manifest list 的 arm64
  子 manifest；两个架构都有 native runner，不需要 QEMU。
- 取 per-arch digest：

  ```bash
  docker buildx imagetools inspect --raw kingfs/ctfer:"${BASE_TAG}" \
    | jq -r '.manifests[] | "\(.platform.architecture) \(.digest)"'
  ```

  当前实现用 tag（`kingfs/ctfer:${BASE_TAG}`）；后续可改为把对应 digest 传给
  `BASE_IMAGE`，进一步增强 patch 的可复现性。
- 如果 `BASE_TAG` 的镜像不存在（历史 tag 被删/构建失败），patch 构建会失败；
  plan 阶段会校验 `BASE_TAG` 非空且早于新 tag，人工修 `BASE_TAG` 或走 full。

### 4.3 `GITHUB_TOKEN` 与 tag 事件

这是最容易踩的流程坑：

- 用仓库的 `GITHUB_TOKEN` push 的 tag，**不会**触发新的 workflow run（GitHub 防递归）。
- 因此不能设计成“日更 workflow 只负责打 tag，由 `release.yml` 的 `push: tags` 去构建”。
  日更必须在同一个 workflow 内完成构建 + 推送 + 打 tag。
- 人工 push 的 tag 仍然走 `push: tags` 事件；两种入口共用同一套 plan/build/publish
  job。
- 如果一定要用 PAT/App token 打 tag 并触发第二个 workflow，必须加“镜像已存在则跳过”
  的 guard，否则会双构建。

### 4.4 镜像内元数据同步

`ctf-manifest` 读的是镜像里的 `/opt/ctf/MANIFEST.yaml`，不是仓库里的文件。patch 层
必须把更新后的文件 COPY 进去，否则：

```bash
docker run --rm kingfs/ctfer:v1.2.4 ctf-manifest show pi
# 仍然显示 1.5.2，而不是 1.7.0
```

需要同步的至少包括：

- `docker/MANIFEST.yaml` 的 `version:` 字段（pi/codex/dsh，以及顺带更新的 rea/craft）；
- `docker/TOOLS.md` 里与版本相关的说明（例如 dsh 的 `0.2.2 rejects 0.0.0.0` 注记，
  如果新版本行为变了要人工改）；
- `README.md` 的版本表（当前写的是“见 Dockerfile”，改成“见 `docker/versions.env`”）；
- `docker/runtime-AGENTS.md` 目前不含精确版本，通常不用改。

实现里由 `scripts/plan-release.py` 按组件块做**保留格式**的定向替换（不要用
PyYAML 全量 dump，会把整个文件的注释和排版冲掉），并在 preflight 里断言
`versions.env` 与 `MANIFEST.yaml` 一致。

### 4.5 磁盘 / 缓存 / 限流

GitHub 标准 runner 只有约 14 GB SSD，而这个镜像 4.3 GB，很容易在“build cache +
base pull + smoke pull”叠加时爆盘。建议：

- **build 和 smoke 拆成两个 job**：build job 只 build+push（不 `--load`），smoke
  job 在 fresh runner 上 pull 并跑测试。每个 job 各自有 14 GB，互不叠加。
- 或者加一个 free-disk-space 步骤（删除 runner 预装的 Android SDK、.NET、Haskell
  等，通常能释放 10–20 GB），并在 smoke 前 `docker builder prune -af`。
- **patch 构建不要用 `cache-to: type=gha,mode=max`**：base 就是最好的缓存，npm 安装
  三个包也很快；GHA cache 反而会下载/上传大量层。full 构建用 `mode=min` 或
  registry cache，避免 4.3 GB × 2 架构接近 10 GB/repo 的 cache 上限。
- Docker Hub 限流：每次 patch 约 2 次 base pull（每架构）+ 2 次 smoke pull = 4 次/天，
  远低于限额；记得登录后再拉。
- 临时 per-arch tag 用 `run_id` 唯一化，避免并发覆盖；正式 tag 合并前不要创建 git tag。

### 4.6 版本检测逻辑

用 npm registry 的 JSON API，而不是 `npm view`（慢、受 npm 配置/缓存影响）：

```python
# 伪代码
url = "https://registry.npmjs.org/" + name.replace("/", "%2F")
data = json.load(urlopen(url, timeout=30))
latest = data["dist-tags"]["latest"]
```

注意：

- **scoped 包要 URL 编码**：`@earendil-works/pi-coding-agent` →
  `@earendil-works%2Fpi-coding-agent`。
- **semver 比较要支持 prerelease**：dsh 的 `latest` 是 `0.2.2-rc.5`，用
  `packaging.version.Version` 或 `semver` 比较，不要用字符串比较。
- **策略建议**：
  - 上游 patch/minor → 自动 patch 镜像；
  - 上游 **major** → 也按 patch 发布（tag 与上游 semver 解耦）；release notes
    标注版本跨度，必要时回滚；
  - `engines.node` 不满足（dsh 要求 `>=24.9.0`）→ 不自动 patch，先升级 base Node
    再 full；
  - 上游版本回退（latest < pinned）→ 跳过，除非 `force`；
  - 多个包同日更新 → **一个** patch 发布，不要一个包一个 tag。
- 检测脚本输出 GitHub Actions outputs：`mode`、`changed`、`pi/codex/dsh` 版本、
  `base_tag`、`next_tag`、`reason`。

### 4.7 供应链安全

日更意味着每天自动把新代码装进镜像，风险高于人工发布。建议：

- 只信官方 npm registry，pin 精确版本（不要 `^`/`~`）；
- 在可用时校验 npm provenance/attestation（`npm audit signatures`）；
- 上游 major 也按 patch 发布（tag 与上游 semver 解耦）；release notes 标注版本
  跨度，必要时回滚；
- workflow 最小权限（build job `contents: read`，只有 finalize job `contents: write`）；
- 第三方 action 尽量按 SHA pin（现有用的是 tag，属于可改进项）；
- 运行时 API key 不落镜像（现有约定，保持）。

---

## 5. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| 层膨胀 | 镜像变大、用户拉取变慢、Docker Hub 存储增长 | base 用最近全量 tag（方案 B）；人工 minor full；可选 size/patch 数 guard |
| patch 链依赖 | 删掉中间 tag 后无法重建 | base 用全量 tag；保留最近 N 个 tag；release notes 记录 base digest |
| 上游 major 破坏 | 构建失败或运行时行为变化 | 上游 major 也走 patch；smoke test；回滚到上一个 tag |
| npm 全局依赖冲突 | 只装一个包可能影响另外两个 | patch 一次装三个；或隔离 prefix |
| runner 磁盘不足 | 构建/烟测失败 | build/smoke 拆 job；free-disk-space；prune |
| GHA cache 超 10 GB | 缓存频繁 evict，构建变慢 | patch 不用 GHA cache；full 用 `mode=min`/registry cache |
| `GITHUB_TOKEN` 不能推 tag | 发布卡在最后一步 | `contents: write`；PAT/App；release 分支 |
| 定时任务被禁用 | 日更停止 | 有更新时 bot 提交保持活跃；长期无更新需手动重新启用 |
| 供应链攻击 | 密钥泄露 | pin、review 版本跨度、最小权限、provenance |
| 并发/重复发布 | tag 冲突、重复构建 | `concurrency` 组；tag 存在检查；run_id 临时 tag |
| 镜像内元数据不同步 | `ctf-manifest` 版本错误 | patch 层 COPY + preflight 一致性检查 |
| 上游版本被撤回 | 构建失败 | 检测脚本检查版本存在；失败不 bump；回滚 pin |

---

## 6. 成本估算

假设：patch 10–15 分钟/架构、推送约 300 MB/架构；full 40 分钟/架构、推送约 4.3 GB/
架构；每天 1 次 patch，外加人工触发的 1 次 full。

| 项目 | patch（每次） | full（每次） | 按 30 patch + 1 次手动 full 估算 |
|---|---|---|---|
| Runner 分钟 | 20–30 | 80 | 600–900 + 80 |
| 拉取 base | ~8.6 GB | 资产下载若干 GB | ~260 GB |
| 推送 | ~0.6 GB | ~8.6 GB | ~18 GB + 8.6 GB |
| Docker Hub 新 tag | 1 个多架构 tag | 1 个 | 31 个 |

- 公共仓库的 standard runner 免费；私有仓库注意 2000 min/月的免费额度（arm64 可能
  有倍率）。
- Docker Hub 公共镜像主要受限流而非存储；但要关注每月新增 blob 的量（约 18 GB）。
- **结论**：日更 patch 的边际成本很低；真正贵的是 full，所以 full 只在
  人工 minor/major 时跑。

---

## 7. 落地步骤

### Phase 0：决策已确认（见 §8）

base 策略、上游 major 策略、全量触发方式、main 分支权限均已确认。

### Phase 1：版本状态重构（不改行为）

1. 新增 `docker/versions.env`。
2. `Dockerfile` / `install-runtime.sh` 去掉重复默认值，改为必填；`scripts/build.sh`
   source `versions.env`。
3. 抽出 `docker/install-harness.sh`（三个 harness 的 `npm install -g`），供 full 和
   patch 共用。注意 full 构建里它必须跑在 `install-runtime.sh` **之前**（或把
   `rea setup` 挪到它之后），否则 `rea setup` 找不到三个 harness。
4. 新增 `docker/verify-harness.sh`（精确版本断言）。
5. 更新 `scripts/preflight.py`：读 `versions.env`，增加 `--scope harness`（只查 npm +
   manifest 一致性，跳过 apt/python/assets，约 10 秒）。
6. 跑一次 full 构建，确认行为不变。

### Phase 2：patch 路径

7. 新增 `docker/Dockerfile.patch`。
8. 新增 `scripts/plan-release.py`（检测 + 下一个 tag + 同步
   `versions.env`/`MANIFEST.yaml`）。
9. 本地/CI 手动构建一个 patch，跑 `ctf-selftest` + 版本断言。

### Phase 3：workflow

10. 新增/重构 `.github/workflows/release.yml`：
    - `schedule`（每日）、`workflow_dispatch`、`push: tags: v*`；
    - jobs：`plan` → `preflight` → `build-patch` / `build-full` → `smoke` →
      `publish` → `finalize`；
    - `concurrency`、最小权限、release notes、失败 issue（可选）。
11. dry-run（不 push）→ test tag → 真 patch，逐级验证。

### Phase 4：运维

12. 启用日更，观察 1 周（构建时间、推送量、镜像大小）。
13. 可选 size guard、失败通知；不启用月度 full。
14. 更新 `README.md` / `AGENTS.md`：两级发布流程、如何强制 full、如何回滚。

---

## 8. 决策记录

| # | 决策 | 结论 |
|---|---|---|
| 1 | patch 的 base | 最近一次全量 tag（`BASE_TAG`），不在上一个 patch 上叠加 |
| 2 | 上游 major | tag 与上游 semver 解耦；任何更新对 ctfer 都只是 patch+1 |
| 3 | 月度全量 | 不启用自动；人工 minor/major tag 或 `workflow_dispatch mode=full` |
| 4 | tag 语义 | patch=增量；minor/major=全量；full dispatch 只接受 `vX.Y.0` |
| 5 | main 权限 | bot 可直接 commit/tag；tag 必须在 main 上 |
| 6 | patch 范围 | 只 `pi` / `codex` / `dsh` |

仍可后续调整（不影响当前实现）：

- 旧 tag 保留策略（全留 / 每个 minor 只留最新 patch / 保留最近 N 个）。
- `latest` 是否每个 patch 都移动；如需更稳定可加 `stable` tag 只指向全量版本。

---

## 附录 A：workflow 草图

> 实际实现以 `.github/workflows/release.yml` 为准；下面是结构草图，变量名和
> 步骤顺序以实际文件为准。

```yaml
name: release

on:
  schedule:
    - cron: "0 18 * * *"   # 02:00 Asia/Shanghai，每日 harness 检查
    - cron: "0 3 1 * *"    # 每月 1 日 03:00 UTC，全量刷新
  workflow_dispatch:
    inputs:
      mode:
        type: choice
        options: [auto, patch, full]
        default: auto
      dry_run:
        type: boolean
        default: true
      push_image:
        type: boolean
        default: false
  push:
    tags: ["v*"]

permissions:
  contents: read

concurrency:
  group: release
  cancel-in-progress: false

jobs:
  plan:
    runs-on: ubuntu-latest
    outputs:
      mode: ${{ steps.plan.outputs.mode }}
      base_tag: ${{ steps.plan.outputs.base_tag }}
      base_digest_amd64: ${{ steps.plan.outputs.base_digest_amd64 }}
      base_digest_arm64: ${{ steps.plan.outputs.base_digest_arm64 }}
      next_tag: ${{ steps.plan.outputs.next_tag }}
      pi: ${{ steps.plan.outputs.pi }}
      codex: ${{ steps.plan.outputs.codex }}
      dsh: ${{ steps.plan.outputs.dsh }}
    steps:
      - uses: actions/checkout@v7
        with: { fetch-depth: 0, fetch-tags: true }
      - uses: actions/setup-python@v5
        with: { python-version: "3.12" }
      - run: pip install packaging
      - id: plan
        env:
          GH_TOKEN: ${{ github.token }}
        run: ./scripts/plan-release.py

  preflight:
    needs: plan
    if: needs.plan.outputs.mode != 'none'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: actions/setup-python@v5
        with: { python-version: "3.12" }
      - run: pip install pyyaml packaging
      - run: ./scripts/preflight.py --scope harness
        if: needs.plan.outputs.mode == 'patch'
      - run: ./scripts/preflight.py --arch both
        if: needs.plan.outputs.mode == 'full'

  build-patch:
    needs: [plan, preflight]
    if: needs.plan.outputs.mode == 'patch'
    strategy:
      fail-fast: false
      matrix:
        include:
          - arch: amd64
            runner: ubuntu-latest
          - arch: arm64
            runner: ubuntu-24.04-arm
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: actions/checkout@v7
      - uses: docker/setup-buildx-action@v4
      - uses: docker/login-action@v4
        with:
          username: ${{ secrets.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
      - uses: docker/build-push-action@v7
        with:
          context: docker
          file: docker/Dockerfile.patch
          platforms: linux/${{ matrix.arch }}
          push: true
          tags: ${{ secrets.DOCKERHUB_USERNAME }}/ctfer:build-${{ github.run_id }}-${{ matrix.arch }}
          build-args: |
            BASE_IMAGE=kingfs/ctfer@${{ matrix.arch == 'amd64' && needs.plan.outputs.base_digest_amd64 || needs.plan.outputs.base_digest_arm64 }}
            PI_VERSION=${{ needs.plan.outputs.pi }}
            CODEX_VERSION=${{ needs.plan.outputs.codex }}
            DSH_VERSION=${{ needs.plan.outputs.dsh }}
          provenance: false
          sbom: false

  build-full:
    needs: [plan, preflight]
    if: needs.plan.outputs.mode == 'full'
    runs-on: ubuntu-latest
    steps:
      # 省略：复用 release.yml 的 amd64/arm64 matrix + build-push-action，
      # 输出同样的 build-<run_id>-<arch> 临时 tag。
      - run: echo "see release.yml build job"

  smoke:
    needs: [plan, build-patch, build-full]
    if: |
      always() && needs.plan.outputs.mode != 'none' &&
      (needs.build-patch.result == 'success' || needs.build-full.result == 'success')
    strategy:
      fail-fast: false
      matrix:
        include:
          - arch: amd64
            runner: ubuntu-latest
          - arch: arm64
            runner: ubuntu-24.04-arm
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: actions/checkout@v7
      - run: |
          set -euo pipefail
          image="kingfs/ctfer:build-${{ github.run_id }}-${{ matrix.arch }}"
          docker pull "$image"
          docker run --rm "$image" ctf-selftest
          docker run --rm "$image" /opt/ctf/verify-harness.sh

  publish:
    needs: [plan, build-patch, build-full, smoke]
    if: |
      always() && needs.plan.outputs.mode != 'none' &&
      needs.smoke.result == 'success'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: docker/setup-buildx-action@v4
      - uses: docker/login-action@v4
        with:
          username: ${{ secrets.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
      - run: |
          set -euo pipefail
          base="kingfs/ctfer"
          tag="${{ needs.plan.outputs.next_tag }}"
          docker buildx imagetools create \
            -t "${base}:${tag}" \
            "${base}:build-${{ github.run_id }}-amd64" \
            "${base}:build-${{ github.run_id }}-arm64"
          # 再打 X.Y.Z / X.Y / X / latest / sha-...（复用 metadata-action 或脚本）

  finalize:
    needs: [plan, publish]
    if: |
      needs.plan.outputs.mode != 'none' &&
      (github.event_name != 'workflow_dispatch' || inputs.push_image)
    runs-on: ubuntu-latest
    permissions:
      contents: write
    env:
      NEXT_TAG: ${{ needs.plan.outputs.next_tag }}
      GH_TOKEN: ${{ github.token }}
    steps:
      - uses: actions/checkout@v7
        with: { fetch-depth: 0, fetch-tags: true }
      - run: |
          set -euo pipefail
          git config user.name  "github-actions[bot]"
          git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
          # versions.env / MANIFEST.yaml 已由 plan 生成，通过 artifact 传到这里
          git add docker/versions.env docker/MANIFEST.yaml
          if ! git diff --cached --quiet; then
            git commit -m "chore(release): ${NEXT_TAG}"
          fi
          if ! git rev-parse -q --verify "refs/tags/${NEXT_TAG}" >/dev/null; then
            git tag -a "${NEXT_TAG}" -m "${NEXT_TAG}"
            git push origin HEAD "${NEXT_TAG}"
          fi
          gh release create "${NEXT_TAG}" --generate-notes || true
```

> 草图只表达结构；具体实现时把 `build-full` 抽成 reusable workflow，避免和现有
> `release.yml` 重复。`plan` 生成的文件通过 `actions/upload-artifact` /
> `download-artifact` 传给 build/finalize，避免在多个 job 里重复生成。
> `finalize` 的 commit/tag 只在 schedule 或 `push_image=true` 时执行；人工 push
> tag 的场景 tag 已存在，只需要创建 GitHub Release。

## 附录 B：检测脚本草图

```python
#!/usr/bin/env python3
"""检查三个 harness 的 npm latest，输出 GitHub Actions outputs。"""
import json
import os
import urllib.request
from packaging.version import Version

PKGS = {
    "pi":    ("@earendil-works/pi-coding-agent", "latest"),
    "codex": ("@openai/codex", "latest"),
    "dsh":   ("@deepseek-ai/dsh", "latest"),
}

def latest(name: str, tag: str) -> str:
    url = "https://registry.npmjs.org/" + name.replace("/", "%2F")
    req = urllib.request.Request(url, headers={"User-Agent": "ctfer-release-bot"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = json.load(resp)
    return data["dist-tags"][tag]

def main() -> int:
    current = {}
    for line in open("docker/versions.env", encoding="utf-8"):
        line = line.split("#", 1)[0].strip()
        if "=" in line:
            key, value = line.split("=", 1)
            current[key.strip()] = value.strip()

    changes = {}
    for key, (name, tag) in PKGS.items():
        new = latest(name, tag)
        if Version(new) > Version(current[key]):
            changes[key] = (current[key], new)

    mode = "patch" if changes else "none"
    # engines.node 检查、next_tag 计算等在这里补
    print(f"mode={mode}")
    for key, (old, new) in changes.items():
        print(f"{key}: {old} -> {new}")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
```

## 附录 C：`Dockerfile.patch` 的 base digest 解析

```bash
# 取多架构 manifest 里每个架构的 digest
docker buildx imagetools inspect --raw "kingfs/ctfer:${BASE_TAG}" \
  | jq -r '.manifests[] | "\(.platform.architecture)=\(.digest)"'
# 输出：
# amd64=sha256:...
# arm64=sha256:...
```

把对应 digest 作为 `BASE_IMAGE=kingfs/ctfer@sha256:...` 传给 buildx，即可固定 base。
