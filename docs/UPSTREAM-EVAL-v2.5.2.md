# 上游跟进评估：v2.4.5 基线 → v2.5.2

> 状态：**评估稿，待核验**。本轮不写实现代码。
> 时间：2026-12-06 · 对话：上游功能跟进
> 结论先看第一节，实现方案看第四节，风险看第六节。

---

## 一、结论摘要

| 项 | 值 |
|---|---|
| 我们的基线 | 上游提交 `e17aed07`（2.4.5 + #2543） |
| 上游最新 | **v2.5.2**（2026-12-02，`c9c0e6f3`） |
| 落后 | **26 个提交 / 300 个文件**（+12538 / −2731） |
| 需要我们手工合并 | **12 个**非 locale 文件 + 26 个语言文件 |
| 上游新增、我们没有 | 92 个文件，其中 3 个是新功能模块群 |
| 依赖变动 | **无新增依赖**，16 个版本升级 |
| 引擎 | `motrix.25` → `motrix.27`（仍是静态单文件，可换） |

**总判断：可以跟，但不要一次性全跟。**

上游 2.5.x 的核心是一个**体积很大的新功能**（yt-dlp 网页视频解析，约 4000 行新代码）
外加一批**外围平台的修复**（Windows NTFS、macOS SMB、Synology DSM）。

按对鸿蒙端的影响排序，真正值得跟的只有 **P0 那一批（约 8 项）**，
其余要么与鸿蒙无关，要么依赖鸿蒙拿不到的东西。

---

## 二、上游 26 个提交的完整清单

按类别分组。「鸿蒙影响」列是本次评估的核心结论。

### 2.1 下载正确性（P0 —— 强烈建议跟）

| 提交 | 内容 | 鸿蒙影响 |
|---|---|---|
| `67eb868d` #2554 | 全局关闭 `http-accept-gzip`，元数据探测对齐 identity 编码，恢复大文件 Content-Length / 进度百分比 / 分片并发 / 断点续传 | **高**。我们现在是 `--http-accept-gzip=true`，CDN 返回压缩流时大文件会丢 Content-Length ⇒ 无总大小、无法续传、进度卡住。鸿蒙用户直接踩 |
| `0d15e258` #2553 | 直连磁力任务保留在目标下载目录，不再额外嵌套 `info_hash` 子文件夹；收敛 `followedBy` 状态 | **高**。新增 `direct-magnet-identity.ts` + `magnet-follow-reconciler.ts`。磁力是主力功能 |
| `d488364d` #2571 | 直连磁力 `followedBy` 接力后立即解析真实种子名与落盘路径 | **高**。修"任务标题停在 infoHash"和完成时报错 |
| `1a9a5894` #2572 | `auto` DNS 模式下遇到不可达路由（POSIX `Network is unreachable` / `No route to host`）自动回退系统 DNS，并细化为 `NetworkError` | **高**。鸿蒙 PC 双栈 + TUN 代理环境极易命中"零速度" |
| `025ee47d` #2560 | 跨源签名重定向续传校验忽略短期签名参数（GitHub Releases / S3 / OSS / COS 等），仍严格拒绝源站/路径/内容变更 | **中高**。国内镜像站、网盘直链常用签名 URL |

### 2.2 引擎（P0/P1）

| 提交 | 内容 | 鸿蒙影响 |
|---|---|---|
| `e7e9c69f` #2556 + `51040f96` #2575 | 引擎 `motrix.26` → **`motrix.27`**：动态 CDN/镜像重定向并发续传；切 `async-dns` 时清空内存 DNSCache；`checkAddrconfig()` 跳过未启用网卡与不可路由 IPv6 | **高**。直接换 `linux-arm64` 资产即可（已核验：静态 PIE、无 `DT_NEEDED`，与现有 `aria2c.bin` 同形态） |
| `eee05f1c` #2558 | BT/DHT 默认监听端口 `6881` → `21301` / `26701`，绑定失败显示 `BtPortBindFailed`；附带设置迁移 v13→v14 | **中**。**必须带迁移**，否则老用户升级后设置丢失/端口冲突 |
| `667799ac` #2559 + `aaee4479` #2595 | aria2 启动探针针对 `EBUSY/EACCES/EPERM/ETIMEDOUT` 有界退避重试；保留加载器状态码 | **中**。我们已有类似的 `execForOutput` 3s 超时，可吸收"重试"部分 |
| `aaee4479` #2595 | 网络接口/解析器/路由变化（含 TUN）后刷新运行中 aria2 的 DNS 缓存；心跳也会检查 | **中高**。新增 `aria2-network-dns.ts`（75 行）。鸿蒙侧要用 `@kit.NetworkKit` 的 `connection.on('netAvailable'/'netLost')` 由 ArkTS 通知宿主，**这条要改造，不能照抄** |

### 2.3 落盘/文件系统（多数与鸿蒙无关）

| 提交 | 内容 | 鸿蒙影响 |
|---|---|---|
| `fe32117e` #2555 | macOS `smbfs` 下 `F_FULLFSYNC` 降级 `fsync`；容忍保留文件跨 `renameat` 的合成 `st_ino` 变化 | **低**。macOS 专属 |
| `a9ddb64d` #2570 | 落盘前对含符号链接的 `saveDir` 做规范化 | **中**。新增 `canonicalize-save-dir.ts`；**注意上游只接在 Electron main**，端侧跑 server，需自己接线 |
| `a726902e` #2586 | Windows NTFS 文件隧道（file tunneling）+ 隔离目标校验 | **低**。Windows 专属 |
| `863ed7cb` #2568 | Synology DSM 7 不支持真实 `birthtimeNs` 时不再回退 `ctime` | **中**。我们 `RUNTIME.md` 已记录"目录 birthtimeNs 语义"踩过坑，可吸收 |
| `4fec575a` #2580 | Synology 未完成任务残留与 aria2 sidecar 的授权/归属校验 | **低**。NAS 专属 |
| `22563fb1` #2573 | 媒体任务失败默认清理临时目录（`MOTRIX_KEEP_FAILED_MEDIA_TMP=1` 可保留） | **中**。我们已有媒体链路，防止系统盘堆积 |

### 2.4 yt-dlp 网页视频（P2 —— 鸿蒙侧不建议跟）

| 提交 | 内容 |
|---|---|
| `98ca91a5` #2365 | 网页视频预览与下载（新功能主体，约 4000 行） |
| `aa43c87a` #2594 | 预览前先检查 yt-dlp 是否就绪；画质/字幕选项归入 yt-dlp 高级选项 |

**这是 2.5.x 的主要卖点**：粘贴视频页链接 → 读出标题/时长/画质/字幕 → 选画质 →
并行下载音视频轨 → FFmpeg 合并。

新增模块群：

```
src/core/media/ytdlp/{managed-ytdlp,media-resolver,page-options,quality-hint,
                       ytdlp-execution,ytdlp-formats,ytdlp-locator,ytdlp-release,ytdlp-resolver}.ts
src/core/media/{media-draft-previews,media-selection-queue,media-selection-records,
                media-tool-fetch,page-resolver,page-transfers,subtitle-files}.ts
src/core/bridge/handlers/media-formats-handler.ts
src/main/media/{ytdlp-installation,ytdlp-media-resolver}.ts
```

**鸿蒙侧的硬障碍**（详细分析见第六节）：

1. 需要 `yt-dlp` 可执行文件。上游的应用内安装从 GitHub Release 下载**平台资产**
   （`ytdlp-locator.ts` 按 `process.platform` 选 win32/darwin/linux）⇒ 鸿蒙恒 `unsupported`。
2. yt-dlp 是 **Python** 程序（macOS 装 zipapp 需 CPython 3.11+，Windows/Linux 装独立可执行文件）。
   鸿蒙没有对应发行资产。
3. 完整 YouTube 支持还要 **Deno** 等 JS 运行时执行播放器脚本。
4. 走 `spawn` 外部进程 —— 我们 r62 拿到 `CUSTOM_SANDBOX` 后**能** exec 用户二进制，
   理论上可以"用户自己装 yt-dlp"，但 yt-dlp 依赖 Python 生态，鸿蒙上不现实。

**建议**：**不跟功能本体**，但可以做**入口收敛** —— 在鸿蒙壳里隐藏媒体工具卡片里
yt-dlp 相关区域，避免"点了没反应"。

### 2.5 依赖与杂项

| 提交 | 内容 | 鸿蒙影响 |
|---|---|---|
| `1e3fcf29` #2566 / `5a07c6c5` #2590 / `eb9f2744` #2591 | 依赖升级（Electron 45.5、pnpm 12.23→12.25、Vite 8.4、undici 8.14、i18next 27.2.10、`@fastify/static` 10→**11**） | **中**。`@fastify/static` 大版本要验证；Electron 与我们无关 |
| `eb9f2744` #2591 | optimatch 11.0.8 安全修复（3 个 CVE） | **中**。建议单独吸收，纯安全 |
| `86a84bdc` #2561 | 运行期日志 5 MiB 自动轮转 + 清理孤儿媒体临时目录 | **低**。我们自己的 `motrix.log` 走宿主管，另议 |
| `4b64d029`/`0ad4223f`/`cb8b96e7`/`c9c0e6f3` | 发布准备（版本号、release notes） | 无 |

### 2.6 已经核实清的两个"疑问"（原 6.2 的第 1、2 项）

**① `@fastify/static` 10→11 对我们没有影响。**

上游 2.5.x 的 300 个改动文件里**没有 `src/server/http/app.ts`**（patch 为空），
说明静态托管代码一行没动，只是依赖版本号变了。
我们的同源加载 `dist/renderer-web` 走的是同一段代码 ⇒ 升级依赖后需实跑验证，但不涉及改代码。

**② 会话库迁移 v10/v11 是 yt-dlp 专用表，与下载数据无关。**

```sql
-- v10
CREATE TABLE media_selections (
  id TEXT PRIMARY KEY,
  task_id TEXT NOT NULL REFERENCES tasks(motrix_id) ON DELETE CASCADE,
  selection_json TEXT NOT NULL
)
-- v11
CREATE TABLE media_subtitle_files (
  task_id TEXT NOT NULL REFERENCES tasks(motrix_id) ON DELETE CASCADE,
  path TEXT NOT NULL, file_id TEXT NOT NULL,
  size INTEGER NOT NULL, sha256 TEXT NOT NULL,
  PRIMARY KEY(task_id, path)
)
```

两张都是**纯新增表**（`CREATE TABLE`，无 `ALTER`、无数据迁移），
且只服务于媒体选择的私有数据。

**结论**：如果我们不跟 yt-dlp，这两个迁移**可以不跟**，已有 `motrix.db` 零风险。
反之若跟，也只是多两张空表，仍无风险。原 6.2 的第 2 项可以从"不确定"降级为"已澄清"。

---

## 三、我们与上游的真实差距（逐项核对过）

用文件哈希 + 代码 grep 实测，**2.4.6~2.5.2 的修复我们一条都没有**：

| 检查点 | 我们当前 | 上游 v2.5.2 |
|---|---|---|
| `aria2-config-builder.ts` 的 gzip | `'--http-accept-gzip=true'` | `'--http-accept-gzip=false'` |
| `engine-settings.ts` BT 端口默认 | `catch(6881)` | `catch(21301)` / `catch(26701)` |
| `canonicalize-save-dir.ts` | **不存在** | 111 行，新增 |
| `dns-fallback.ts` 不可达路由 | 无 `isUnreachableRouteFailure` | 有 |
| `engine.lock.json` | `v1.37.0-motrix.25` | `v1.37.0-motrix.27` |
| `CURRENT_SETTINGS_VERSION` | 13 | 14 |
| 会话库迁移 | 到 v9 | 到 v11 |

---

## 四、建议的实现方案

### 4.1 分批策略（关键决定）

**不要一次性把 vendor 整体换成 v2.5.2。** 理由：

- 一次性换 = 12 个冲突文件 + 26 个语言文件 + 92 个新文件一起进，
  出问题无法定位是哪一项导致的；
- 项目纪律是「一轮一包、真机验证通过再叠下一轮」；
- 鸿蒙特有的改造（ArgTS 注入值、引擎状态单例 store、通知桥、`main.mjs` 宿主）都在
  vendor 补丁里，大爆炸式合并极易丢失。

**建议分三批：**

| 批次 | 内容 | 预估 | 风险 |
|---|---|---|---|
| **B1（P0 下载正确性）** | gzip、直连磁力两模块、不可达路由 DNS、签名重定向、引擎 `.27` | 1–2 轮 | 低-中 |
| **B2（P1 引擎与设置）** | BT 端口迁移 v14、探针重试、DNS 缓存刷新（鸿蒙改造）、符号链接 saveDir | 1–2 轮 | 中 |
| **B3（可选）** | 依赖升级 + minimatch 安全修复 + 日志轮转 | 1 轮 | 中 |
| **不跟** | yt-dlp 全群（只做入口隐藏）、Windows NTFS、macOS SMB、Synology | — | — |

### 4.2 B1 逐项实现方案

#### (1) 关闭 HTTP gzip —— 最简，效果最大

**改动**：`vendor/motrix/src/core/engine/aria2/aria2-config-builder.ts`

```ts
// 现在
'--http-accept-gzip=true',
// 改为
'--http-accept-gzip=false',
```

同时 `aria2-adapter.ts` 有两处：

```ts
// directResourceMetadataProfileFromGlobalOptions 里（判断"是否纯净基线"）
options['http-accept-gzip'] !== 'false'     // 原为 !== 'true'
// applyTaskOptions 里
options['http-accept-gzip'] = 'false'       // 原为 'true'
```

还有 `extra/aria2.conf` 的注释与值要同步（我们在 `resfile/app/extra/aria2.conf` 用得上）。

**验证**：找一个带 `Content-Encoding: gzip` 的大文件（>100MB），
确认进度条有总大小、暂停后续传字节数连续。

#### (2) 引擎换成 `motrix.27`

**已核验**：`aria2c-1.37.0-motrix.27-linux-arm64.tar.gz`，4,872,506 B，
解包后 `aria2c` 10,966,792 B，`ELF shared object, 64-bit LSB arm64, stripped`，
`readelf -d` 显示**无 `DT_NEEDED`**（静态），与现有 `.25`（10,978,944 B）同形态。

**做法**：

1. 下载并核验 sha256 `9e2879365d554127177ac179a3ff7bc2b04efc0218da4ab76637f28ce6dafaea`；
2. 放 `build/bin/aria2c`；
3. 跑 `sh scripts/sign-elf-appcert.sh build/bin/aria2c`（应用证书签名，必做）；
4. `sh scripts/build-hap.sh` 会自动铺成 `entry/libs/arm64-v8a/aria2c.bin`；
5. 同步把 `vendor/motrix/scripts/engine.lock.json` 换成 `.27` 的版本（仅存档一致性）。

**验证**：`spawn-probe.json` 的 `libs-aria2c` 为 ok；引擎 ready；下载正常。

#### (3) 直连磁力两个新模块

**改动**：整块新增（无冲突，上游是 added）

```
src/core/task/direct-magnet-identity.ts       188 行
src/core/torrent/magnet-follow-reconciler.ts  188 行
```

改动点（需要手工合并到我们的 `server/index.ts`，因为那是冲突文件）：

- `session-manager.ts`：预处理 `followedMetadataGids`，把父任务归属接力到子 GID；
- `server/index.ts` 的 `handlePolledTasks`：在循环前调
  `reconcileFollowedMagnetTasks()`，循环里 `if (followedResult.skippedGids.has(raw.gid)) continue`；
- `create-task-handler.ts`：未解析磁力不再以 `infoHash` 建子目录，
  `finalPath = effectiveSaveDir`、`diskPath = ''`、`name = desiredName`；
- `magnet-tracker.ts`：同步上游改动。

**注意**：我们的 `server/index.ts` 有移植补丁（原生通知桥），合并时**不能整文件覆盖**，
要按 hunk 打。

#### (4) 不可达路由 DNS 回退

**改动**：`src/core/engine/aria2/dns-fallback.ts` 新增 `isUnreachableRouteFailure()` 与
`shouldTriggerDnsFallback()`，`createDnsFallbackConsumer` 改用它；
`translate.ts` 把 exit code 1 + 不可达路由文案细化为 `NetworkError`。

**鸿蒙特有考虑**：`UNREACHABLE_ROUTE_FAILURE_TEXTS` 里已有 POSIX 的
`Network is unreachable` / `No route to host`，鸿蒙内核报错文案与 Linux 一致，**可直接用**。

#### (5) 签名重定向续传

**改动**：`src/core/task/direct-resource-validator.ts` 忽略短期签名参数
（`X-Amz-*`、`Signature`、`Expires`、Azure SAS、OSS/COS 签名参数），
仍严格校验源站/路径/内容参数。纯逻辑改动，无冲突。

### 4.3 B2 逐项实现方案

#### (6) BT 端口迁移 + 设置迁移

**改动**：

- `src/shared/schemas/engine-settings.ts`：`catch(6881)` → `catch(21301)` / `catch(26701)`；
- `src/core/settings/migrations.ts`：`CURRENT_SETTINGS_VERSION` 13 → **14**，
  新增 `migrateV13ToV14`（只在旧值等于 6881 时替换，保留用户自定义端口）；
- `src/shared/errors.ts`：新增 `BtPortBindFailed = 'DL_BT_PORT_BIND_FAILED'`；
- `src/shared/task-error/descriptor.ts`：补 `DL_BT_PORT_BIND_FAILED: 'btPortBindFailed'`；
- `src/core/engine/aria2/translate.ts`：识别 `Errors occurred while binding port.`。

**鸿蒙特有考虑**：迁移必须**幂等**且**只跑一次**；我们端侧 `settings.json` 已存在，
升级时要确认迁移正常执行。**建议先在本地用真实 settings 文件跑一遍迁移单测**。

#### (7) DNS 缓存刷新（需要鸿蒙改造，不能照抄）

**上游做法**：新增 `src/core/engine/aria2/aria2-network-dns.ts`（75 行），
由 Electron main 监听系统网络变化后调用 `aria2.changeGlobalOption` 切 `async-dns` 清缓存。

**鸿蒙做法**：Electron 没有，改为**宿主 `main.mjs` 监听 + RPC 下发**：

1. ArkTS 侧用 `connection.createNetConnection()` + `on('netAvailable'/'netLost'/'netCapabilitiesChange')`
   监听网络变化（已核实 API 可用）；
2. 变化时写一个通知文件（复用现有文件桥模式，如 `net-changed.jsonl`）；
3. `main.mjs` 轮询到后用 operator cookie 发 RPC 触发清 DNS。

**风险**：中。

> **⚠️ 2026-12-07 更正**：本节早先写"这是唯一需要写新 ArkTS 代码的项"，**这是错的**。
> 后来的核查发现 `aria2-network-dns.ts` 是**纯 Node 实现**（`node:os` 的
> `networkInterfaces()` + `node:dns` 的 `getServers()`），**不需要 ArkTS**。
> 详细实现与接线见 [HANDOVER-UPSTREAM-v2.5.2.md](HANDOVER-UPSTREAM-v2.5.2.md) §3.3。
> 唯一遗留的待验点：鸿蒙的 `networkInterfaces()` 能否枚举到 TUN 接口。

#### (8) 符号链接 saveDir 规范化

**改动**：新增 `src/core/fs/canonicalize-save-dir.ts`（111 行，无冲突）。

**鸿蒙必须补的接线**（上游只接 Electron main）：

- `src/server/index.ts`：`initialize()` 时传 `prepareSaveDir: canonicalizeSaveDir`；
- `src/server/ipc/commands.ts`：磁力提交前 `canonicalizeSaveDir(req.saveDir || default)`。

**鸿蒙相关性**：我们下载目录是 `Download/com.lyldeer.motrix`，
理论上不是符号链接，但 `CUSTOM_SANDBOX` 换域后路径视图可能变化 ——
**建议做，但优先级低于其它 P0**。

### 4.4 不跟的部分及理由

| 上游内容 | 理由 | 我们的替代做法 |
|---|---|---|
| yt-dlp 全群（约 4000 行） | 需要 yt-dlp 可执行文件（Python）+ 可选 Deno；平台资产无鸿蒙版本 | **隐藏入口**，在鸿蒙壳里不渲染媒体工具卡片中的 yt-dlp 区域 |
| Windows NTFS 隧道 | Windows 专属 | 不适用 |
| macOS smbfs | macOS 专属 | 不适用 |
| Synology DSM / NAS 残留校验 | 端侧不启用 NAS 模式 | 不适用（`nas.ts` 已恒不启用） |
| Electron 45.5 升级 | 端侧不用 Electron | 不适用 |
| 应用内 yt-dlp 安装（`ytdlp-installation.ts`） | 从 GitHub 下平台资产，鸿蒙恒 unsupported | 不适用 |

---

## 五、版本号与发布口径

若 B1+B2 全部落地，建议：

- `versionName` 跟到 **`2.5.2.<轮次>`**（如 `2.5.2.68`）；
- `versionCode` = `2505` + `00` + 轮次三位 = `250500068`；
- 同步改 `README.md`、`docs/RELEASE.md` 里"上游 2405"的口径与 `AppScope/app.json5` 注释；
- `docs/UPSTREAM-PATCHES.md` 补充本轮新增的移植改造点。

> ⚠️ `versionCode` 从 `2405xxxxx` 跳到 `2505xxxxx` 是**增大**，覆盖安装没问题。

---

## 六、风险与未知（请核验方重点看这里）

### 6.1 我认为风险可控的

| 项 | 依据 |
|---|---|
| 引擎换 `.27` | 已核验静态 ELF、无 `DT_NEEDED`，与现有 `.25` 同形态；签名流程不变 |
| gzip 关闭 | 单个布尔值，回退容易 |
| 磁力两模块 | 上游新增文件无冲突，接线点明确 |
| DNS 回退 | 报错文案与 Linux 一致，可直接用 |
| 依赖无新增 | 只有版本升级，不引入新的原生模块 |

### 6.2 我不确定、需要核验的

| # | 疑问 | 为什么重要 | 状态 |
|---|---|---|---|
| 1 | ~~`@fastify/static` 10→11 是否兼容~~ | 静态服务挂了整个 UI 打不开 | ✅ **已澄清**：上游没改 `app.ts`，只需升级依赖后实跑 |
| 2 | ~~会话库迁移 v10/v11 对已有 db 的影响~~ | 迁移不可逆 | ✅ **已澄清**：纯新增媒体表，不跟 yt-dlp 就无需跟，零风险 |
| 3 | **设置迁移 13→14 在老用户 settings.json 上的实测行为** | 只在值等于 6881 时替换，需确认幂等 | ❓ 待核验 |
| 4 | **BT 端口改 21301/26701 后，鸿蒙系统策略是否放行** | 我们没验证过这两个端口能否 bind；6881 已跑通 | ❓ 待核验（建议写探针包） |
| 5 | **`canonicalize-save-dir` 在鸿蒙下载目录上是否真需要** | 可能是不必要的复杂度 | ❓ 待核验 |
| 6 | **yt-dlp 能否用「用户自装 + 显式路径」跑起来** | 若可行是白捡的功能；但依赖 Python 生态，我判断不现实 | ❓ 待核验 |
| 7 | **三个冲突文件的合并点** | 同文件多处改动，容易互相踩 | ❓ 待核验 |

### 6.3 明确不做的

- **不做** 一次性整体替换 vendor 快照；
- **不做** yt-dlp 功能本体；
- **不做** 任何需要重新申请 ACL 权限的改动（本轮全部改动都不需要）。

---

## 七、给核验方的检查清单

请按顺序核验，重点是我标 ❓ 的 5 项（第 1、2 项我已核实澄清）：

1. ~~依赖兼容性~~ ✅ **已澄清**：上游未改 `src/server/http/app.ts`，
   `@fastify/static` 只是版本号从 10 升到 11；升级后实跑一次 UI 加载即可确认。
2. ~~数据库迁移~~ ✅ **已澄清**：v10/v11 都是 `CREATE TABLE` 新增媒体专用表，
   无 `ALTER`、无数据迁移。不跟 yt-dlp 则无需跟；跟了也只是多两张空表。
3. **设置迁移**：`migrateV13ToV14` 的幂等性；我们 `settings.json` 里 engine 段的实际值。
4. **端口策略**：鸿蒙上 `21301` / `26701` 能否 bind（可以写个探针包验）。
5. **符号链接**：我们下载目录是否真需要 `canonicalize-save-dir`。
6. **yt-dlp**：是否有鸿蒙可用的 yt-dlp 方案（哪怕"用户自装 Python + pip"）。
7. **合并点**：`server/index.ts`、`engine-supervisor.ts`、`aria2-process-manager.ts`
   这三个冲突文件的具体 hunk 是否与我们的补丁冲突。

核验通过后再确定最终实施批次。

---

## 八、参考

- 上游仓库：<https://github.com/agalwood/Motrix>
- 对比视图：<https://github.com/agalwood/Motrix/compare/e17aed07...v2.5.2>
- yt-dlp 指南：<https://github.com/agalwood/Motrix/blob/v2.5.2/docs/ytdlp-media-downloads.zh-CN.md>
- 上游支持的平台资产：`scripts/engine.lock.json` 只有 darwin/win32/linux 三类
