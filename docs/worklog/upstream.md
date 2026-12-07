# worklog · 上游功能跟进

> 本文件只记**上游跟进对话**的工作。只追加，不重排历史。
> 格式：`## YYYY-MM-DD · 标题`，每条写「做了什么 / 结论 / 证据 / 下一步」。

---

## 2026-11-29 · 接手：摸清项目与上游基线

**背景**：上一个对话上下文丢失，重新开局。本轮只熟悉项目、不写代码。

### 摸清的事实

| 项 | 结论 |
|---|---|
| 仓库 HEAD | `8d91a98`（r64 文档），已推 github + gitcode |
| 工作区 | 63 个 r65 改动**未提交**（+1776 / −434） |
| r65 产物 | 196,699,225 B，MD5 `fa0cb206397a88e61ba66dd85164d680` |
| 端侧 git | PATH 里的 `git` 是坏的（Alpine shim，execve 被拒）；用 harmonybrew 的 2.55.0 可正常工作 |

**git 可用命令**（重要，别再用错）：

```sh
export HOME=/storage/Users/currentUser
GIT=/storage/Users/currentUser/.harmonybrew/bin/git
"$GIT" -C codes/MotrixOHOS status
```

### 上游基线核对（关键结论）

文档一直说"vendor 是 Motrix Turbo 2.4.5 快照"，但**实际基线不是 tag `v2.4.5`**。
用文件哈希逐字节核对后确认：vendor 里未打补丁的源码与上游提交 **`e17aed07`**
（2026-11-23，`feat(downloads): remember or choose the opening view (#2543)`）一致。

也就是说：**当前基线 = 2.4.5 发布后 + #2543**（#2543 其实是 2.4.6 的功能，先落地了）。

### 上游状态

| 版本 | 日期 | 提交 |
|---|---|---|
| v2.4.5 | 2026-11-20 | 当前基线（+ #2543） |
| v2.4.6 | 2026-11-26 | |
| v2.4.7 | 2026-11-26 | 主要是依赖升级 |
| **v2.4.8** | **2026-11-27** | `cb8b96e` **当前最新 release** |
| main | 2026-11-28 | `4fec575a`（Synology 修复，未发布） |

从真实基线 `e17aed07` 到 `v2.4.8`：**18 个提交 / 124 个文件**。

### 冲突面评估

上游改的 124 个文件里，与我们的移植补丁**重叠的只有 32 个**：

- 26 个语言文件（`src/shared/locales/*.json`）—— 纯增量，好合；
- `package.json`、`src/core/engine/aria2/aria2-process-manager.ts`、
  `src/core/engine/engine-supervisor.ts`、`src/main/index.ts`、
  `src/main/ipc/commands.ts`、`src/server/index.ts` —— 需要逐行看。

上游**新增**的生产模块只有 3 个（可整块 cherry-pick）：

- `src/core/fs/canonicalize-save-dir.ts`
- `src/core/task/direct-magnet-identity.ts`
- `src/core/torrent/magnet-follow-reconciler.ts`

### 上游变更对鸿蒙端的影响分级

| 优先级 | 变更 | 说明 |
|---|---|---|
| P0 | aria2 `motrix.25` → `motrix.27` | 直接换 `linux-arm64` 资产（4.87 MB，静态 PIE、无 `DT_NEEDED`），应用证书签名后真机验 |
| P0 | HTTP 关闭 gzip，恢复 Content-Length 与断点续传 | `aria2-config-builder.ts` / `aria2-adapter.ts` 改 `http-accept-gzip=false` |
| P0 | 不可达路由自动 DNS 回退（2.4.8） | 新增 `dns-fallback` 逻辑，鸿蒙双栈网络很可能踩到 |
| P0 | 直连磁力保存目录 + `followedBy` 接力 | 新增两个模块，`create-task-handler.ts` 有实质改动 |
| P1 | BT 默认端口 6881 → 21301/26701 + `BtPortBindFailed` | 带设置迁移 v13→v14，必须测升级路径 |
| P1 | 符号链接 `saveDir` 规范化、媒体临时目录清理、启动探针重试、日志轮转 | 逐个评估 |
| P2 | 依赖升级 / macOS SMB / Synology DSM / Electron | 大多可跳过，别盲目跟 |

**注意**：`canonicalize-save-dir` 上游只接在 Electron main（`src/main/index.ts`），
端侧跑的是 server，需要自己接线验证。

### 版本号影响

若下一轮同步到 2.4.8，按现有方案应升到 `versionCode 240800066` / `versionName 2.4.8.66`
（轮次位规则不变），同时改 README 与 `docs/RELEASE.md` 里"上游 2405"的口径。

### 当时建议的下一步（后来被 r66 插队）

1. r66：只补文档 + 提交/推送 r65；
2. 验完 r65 后 r67：同步上游 2.4.8。

**维护者 2026-12-01 决定：先不同步上游**，改做托盘按钮与文件管理器修复（见下一条）。

---

## 2026-12-01 · 文档规矩落地 + r66 插队

**背景**：维护者定了新规矩 —— 为防止对话丢失，工作状态必须写进 `docs/` 并提交到 git；
同时插了一个小需求（托盘按钮 + 修复"打开文件夹"）。

### 落地的文档体系

| 文件 | 作用 |
|---|---|
| [STATUS.md](../STATUS.md) | 唯一权威"当前状态"：基线、未提交改动、已做/未做、排障入口 |
| [worklog/upstream.md](upstream.md) | 本对话日志（就在本文件） |
| [worklog/bugfix.md](bugfix.md) / [worklog/main.md](main.md) | 其它对话的日志 |

写文件纪律：各对话只追加自己的 worklog；`STATUS.md` 改前重读；
`CHANGELOG.md` 按轮次追加不重排。

### 修正了旧文档的一处错误

`docs/UPSTREAM-PATCHES.md` 只列了约 20 个文件，实际与上游快照不同的源文件有 **88 个**
（32 个带「鸿蒙」标记、56 个没有）。56 个未标记里绝大多数是**测试文件**和
`src/core/cli/**`（r63 从 `src/main/cli/` 挪过来的整套），不算漏记，
但 `UPSTREAM-PATCHES.md` 的覆盖面需要后续补齐。

### r66 插队说明

维护者真机验证 r65 通过后，要求先做两件小事，上游同步顺延：

1. 托盘面板完成态的「重新下载」改成「打开文件位置」；
2. 修复下载页右键「打开文件夹」在鸿蒙上没适配的问题。

本轮（r66）由主线实施，上游侧只做记录。详见 [testplans/r66.md](../testplans/r66.md)。

**顺带确认的一条事实（对后续有用）**：`sys.symbol` 官方图标库在 SDK 里就有，
共 4042 个，定义于
`<CLT>/sdk/default/openharmony/ets/build-tools/ets-loader/sysResource.js`。
以后要查某个图标存不存在，直接在这个文件里 grep，不用来回问维护者。

### 下一步

- 等 r66 真机验证结果；
- 再讨论上游 2.4.8 同步（建议单独一轮，不要和界面改动混在一起）。

---

## 2026-12-06 · 上游评估：v2.4.5 基线 → v2.5.2（只评估，不动手）

**背景**：维护者要求先评估、写清实现方案，交给 bug 对话核验，核验后再动手。

### 上游状态变化（相比上次评估）

上次（11-29）看的时候最新是 v2.4.8，这 5 天上游连发三个版本：

| 版本 | 日期 | 关键内容 |
|---|---|---|
| v2.5.0 | 2026-12-01 | **yt-dlp 网页视频**（约 4000 行新代码）+ Synology + Windows NTFS |
| v2.5.1 | 2026-12-01 | minimatch 11.0.8 安全修复（3 个 CVE） |
| **v2.5.2** | **2026-12-02** | yt-dlp 工具就绪检查、Windows 引擎探针、**网络变化后刷新 aria2 DNS** |

从我们基线 `e17aed07` 算起：**26 个提交 / 300 个文件**（+12538 / −2731）。

### 评估产出的关键事实

1. **冲突面很小**：300 个改动文件里，与我们的移植补丁重叠的只有
   **12 个非 locale 文件 + 26 个语言文件**。
2. **依赖零新增**：只有 16 个版本升级，没有引入新的原生模块。
3. **引擎仍是单文件静态 ELF**：`motrix.27` 的 `linux-arm64` 资产
   4,872,506 B，解包 10,966,792 B，`ELF shared object, aarch64, stripped`，
   `readelf -d` 无 `DT_NEEDED` —— 与现有 `.25` 同形态，可直接替换。
4. **2.4.6~2.5.2 的修复我们一条都没有**（逐项 grep 核对过）：
   gzip 仍是 `true`、BT 端口仍是 `6881`、没有 `canonicalize-save-dir`、
   没有 `isUnreachableRouteFailure`。
5. **yt-dlp 在鸿蒙不可行**：需要 yt-dlp 可执行文件（Python 程序）+ 可选 Deno，
   平台资产只有 darwin/win32/linux。建议只做入口隐藏。

### 顺带澄清了两个原本存疑的点

- `@fastify/static` 10→11：上游**没改** `src/server/http/app.ts`，只是版本号；
- 会话库 v10/v11 迁移：都是 `CREATE TABLE` 新增媒体专用表，无 ALTER 无数据迁移，
  不跟 yt-dlp 就完全不用跟。

### 建议的批次（待核验后定）

| 批次 | 内容 | 预估 |
|---|---|---|
| B1 | gzip、磁力两模块、不可达路由 DNS、签名重定向、引擎 `.27` | 1–2 轮 |
| B2 | BT 端口迁移 v14、探针重试、DNS 缓存刷新（**需 ArkTS 改造**）、符号链接 saveDir | 1–2 轮 |
| B3 | 依赖升级 + minimatch 安全修复 | 1 轮 |
| 不跟 | yt-dlp、Windows NTFS、macOS SMB、Synology | — |

### 完整评估文档

**[docs/UPSTREAM-EVAL-v2.5.2.md](../UPSTREAM-EVAL-v2.5.2.md)**
—— 含 26 个提交逐条分析、12 个冲突文件清单、每项的具体实现方案、
风险表、给核验方的检查清单。

### 下一步

1. 等 bug 对话核验（重点是我标 ❓ 的 5 项）；
2. 核验通过后确定最终批次，再动手写代码。

---

## 2026-12-07 · 实施方案交接完成（仍未写实现代码）

**背景**：维护者定调"**不是鸿蒙硬限制，能跟就跟**"，并要求先出交接文档、
交 bug 对话核验后再动手。

### 本轮产出

**[docs/HANDOVER-UPSTREAM-v2.5.2.md](../HANDOVER-UPSTREAM-v2.5.2.md)**
—— 可直接施工的实施方案，含：

- 四批推进计划（B1 下载正确性 / B2 引擎健壮性 / B3 yt-dlp 入口隐藏 / B4 依赖）；
- **12 个冲突文件的逐个合并方案**（含"我们的补丁在哪一行、上游改在哪一行"）；
- 每个改动点的**具体代码 diff**（不是"参考上游"，是可直接照抄的片段）；
- 6 项核验清单（3 项阻塞开工 + 3 项影响工作量）。

### 本轮探查澄清的几件事

1. **`aria2-network-dns.ts` 不需要 ArkTS**（更正上次评估的错误结论）。
   它是纯 Node 实现：`node:os` 的 `networkInterfaces()` + `node:dns` 的 `getServers()`
   拼网络指纹，变化后重提交 `async-dns` 让 aria2 清 DNS 缓存。
   唯一遗留待验：鸿蒙的 `networkInterfaces()` 能否枚举到 TUN 接口。

2. **`aria2-process-manager.ts` 冲突面比想象小**。
   上游改动集中在 1–274 行；我们的 `gracefulStop` 补丁在 290–410 行，
   **区域基本错开**，可逐 hunk 打。

3. **`server/index.ts` 是最危险的一个**。
   我们有 r65 的两处补丁（原生通知桥、删除路径守卫），上游要加磁力接力接线，
   **必须逐 hunk 合并，不能整文件覆盖**。

4. **yt-dlp 隐藏落点已明确**。
   上游 2.5.2 把媒体工具卡片重组成 646 行（我们 706 行），新增
   `media-advanced-options.tsx` / `media-install-controls.tsx`。
   建议**只藏 yt-dlp 区域、保留 FFmpeg**（我们 r64 已随包，能用），
   而不是整张卡片隐藏 —— 后者会把已工作的 FFmpeg 一起藏掉。

5. **`canonicalize-save-dir` 可能需要跳过**。
   上游只接在 Electron main，我们跑 server 得自己接线；
   但我们的下载目录理论上不是符号链接。**列为"建议验"，若不需要就省一轮**。

### 核验分工

已写进交接文档第八节，3 项阻塞开工的（都是端侧探针类）：

1. 鸿蒙能否 bind 21301 / 26701（BT 端口迁移的前置）；
2. `networkInterfaces()` 能否枚举 TUN；
3. 设置迁移 13→14 的幂等性。

### 下一步

交给 bug 对话核验 → 核验结果出来后双方对齐批次 → 再动手。

---

## 2026-12-07 · r72：上游同步首批落地（B1c 引擎 + B2a 端口）

**背景**：bug 对话核验通过（`VERIFY-UPSTREAM-v2.5.2.md`），我逐条复核后发现 7 条修正
**全部成立**，尤其：
- E1：gzip 改动漏了 2 个测试文件（我核对了 `aria2-config-builder.test.ts:1051` 和 `aria2-adapter.test.ts:394`，确实都写死 `true`）；
- E6：`aria2-process-manager.ts` 的冲突面**比我说的大**——我们的补丁从第 26 行就开始了，不是 290 行；
- E2：minimatch 只走 `@fastify/static → glob@14` 一条链，且我们是 `wildcard: false`，
  `glob()` 在 `@fastify/static/index.js` 里只被 `else` 分支调用（我看了源码 `index.js:146` 的
  `if (opts.wildcard === undefined || opts.wildcard === true)`），暴露面确实为 0。

**本轮做了两件低风险的事**（都不碰冲突文件）：

### B1c：引擎 `motrix.25` → `.27`

- 下载官方 `linux-arm64` 资产，archive sha256 `b4899809…` 与 binary sha256 `9e287936…`
  双双与上游 `engine.lock.json` 对得上；
- 静态 ELF、无 `DT_NEEDED`，走既有 hap-bin 通道；
- `vendor/motrix/scripts/engine.lock.json` 同步换成上游 v2.5.2 那份。

**踩到的坑（记下来）**：签名会把二进制从 10,966,792 变成 10,978,944（+12,152 B），
**正好等于旧 .25 的尺寸** ⇒ 用 `ls -la` 会误判成"没换成功"。
正确判据是搜版本字符串（`grep -a` 在含 NUL 的二进制上不可靠，要用 node 读 buffer）。

### B2a（端口部分）：BT/DHT 端口 6881 → 21301 / 26701

5 处改动 + 26 语言文案，并加了**幂等性测试**（bug 对话 E3 建议）。

**独立复核了 bug 对话的端口探针结论**：我用 `dev-local-repro.sh`（项目自带 libnode）
重跑了 bind 测试，21301 / 26701 在 `0.0.0.0` 与 `::` 都 OK，与其结论一致。

**验证**：i18n 26 locales / 2841 keys、boundaries 全 PASS、迁移 51 tests（含新增 5 条）、
engine-settings 22、translate 70、descriptor 7 全绿；产物核验包内含新端口与新错误码。

### 下一步

按风险从高到低：**B1b（磁力无子目录，动 `server/index.ts`）** 是下一个，
这是全批次里最危险的一个，需要逐 hunk 合并。

---

## 2026-12-07 · r73：上游 v2.5.2 主体跟进完成（B1a/B1b/B2a/B2b）

**背景**：维护者要求两对话把上游全部跟进完，最后给一份可逐项查验的验收目录，
并且"不要找我带话"。

### 分工决定

写进 [COORD-UPSTREAM-SYNC.md](../COORD-UPSTREAM-SYNC.md)：
**按"实施 / 查验"切，不按文件切**。原因：剩余批次里 B1b 动 `server/index.ts`、
B2a 动 `aria2-process-manager.ts`，都是我们移植补丁最密集的文件，
两人分头改同一批文件必然互相覆盖。所以上游对话做全部实施，bug 对话做独立查验，
查验结论写进 [ACCEPTANCE-UPSTREAM-v2.5.2.md](../ACCEPTANCE-UPSTREAM-v2.5.2.md)。

### 本轮落地（r73）

| 批次 | 内容 | 关键决策 |
|---|---|---|
| B1a | gzip 5 处 / 不可达路由 DNS / 签名重定向 | validator 整块换上游（无我们补丁）；其测试文件也一起换 |
| B1b | 磁力无子目录 + followedBy | **逐 hunk 合并 `server/index.ts`**；核对 r65 两处补丁仍在 |
| B2a | 探针重试 | 保留我们的 8s 超时+缓存，融入上游重试+Aria2ProbeError（E6 前半段重叠） |
| B2b | DNS 刷新 | 纯 Node，无需 ArkTS；逐 hunk 接入 rpc-client，保留我们的快速退避 |

### 踩到的坑（都记下来）

1. **整块替换源码必须连测试文件一起换**。先换了 `direct-resource-validator.ts`
   导致 5 条测试红（测试写死旧断言），换测试后才绿；`create-task-handler` 同理。
2. **上游新版源码会引用我们缺的支撑模块**。补齐过程中连锁发现了
   `media-url` / `media-selection-task` / `media-resolver` / `header-replay`（新版）
   / `media-final-name`（新版）共 5 个模块，其中 `media-final-name` 不改会导致
   "finalName 是 .mp4 而期望 .mkv"的测试失败。
3. **产物核验不能搜模块名**。vite 打包后 `magnet-follow-reconciler` 等模块名被改写，
   搜不到不代表没进去；要搜**语义字符串**（如 `reconcileFollowed`、
   `direct magnet identity save failed`、`failed transiently; retrying`）。

### B3 / B4 的处置

- **B3 yt-dlp 入口隐藏：无需代码**。我们渲染层从未同步 yt-dlp UI，
  入口天然不存在；已验证 renderer bundle 独立构建成功，设置页只有 FFmpeg。
- **B4 依赖升级：延后**。`npm install -g pnpm@12.25.1` 因 harmonybrew 的 `pn`
  垫片冲突报 EEXIST；重装会动 4335 个端侧文件；新代码只用现有依赖
  （undici / better-sqlite3），旧依赖下 1281 测试全绿；minimatch 暴露面为 0。

### 验证

i18n 26 locales、boundaries 全 PASS、**全量相关测试 1281 passed / 40 skipped**、
server+renderer bundle 均构建成功、verify-hap 全绿（r73）。
产物语义核验全绿。

### 下一步

等 bug 对话把查验结论写进验收目录。真机验收由主人按验收目录逐项做。
