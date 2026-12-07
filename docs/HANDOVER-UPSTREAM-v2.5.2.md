# 交接：上游 v2.5.2 同步实施方案（给 bug 修复对话）

> **状态**：方案稿，**尚未写任何实现代码**。本轮只探查。
> 维护者 2026-12-07 决定：**能跟就跟**（除鸿蒙硬限制外全部同步），并且 yt-dlp 要做入口隐藏。
> 写完这份交接后，由 bug 对话核验 → 双方对齐 → 再动手。

**时间**：2026-12-07 · 上游跟进对话

---

## 〇、给接手者的三分钟速览

| 项 | 值 |
|---|---|
| 我们的基线 | 上游提交 `e17aed07`（2.4.5 + #2543） |
| 目标 | **v2.5.2**（`c9c0e6f3`，2026-12-02） |
| 差距 | 26 个提交 / 300 个文件（+12538 / −2731） |
| 需要手工合并 | **12 个**非 locale 文件 |
| 依赖 | 零新增，16 个版本升级 |
| 引擎 | `motrix.25` → `motrix.27`（可换，已核验） |
| yt-dlp | **不做功能**，只做入口隐藏 |

**四批推进，每批一轮一包、真机验证后再叠下一批。**

| 批次 | 内容 | 工作量 | 风险 |
|---|---|---|---|
| **B1** | 下载正确性 5 项 + 引擎 `.27` | 1–2 轮 | 低 |
| **B2** | 引擎健壮性 3 项 + 落盘 2 项 | 1–2 轮 | 中 |
| **B3** | yt-dlp 入口隐藏 + 设置迁移 | 1 轮 | 低 |
| **B4** | 依赖升级 + 安全修复 | 1 轮 | 中 |

---

## 一、合并策略（关键决定）

### 1.1 为什么不用"整体替换 vendor"

**不要**把 `vendor/motrix/` 直接换成 v2.5.2 快照。理由：

1. 我们在 vendor 里有 **32 处带「鸿蒙」标记的补丁**（平台值注入、引擎状态单例 store、
   通知桥、动作桥、入口可见性等），整体替换会全部丢失；
2. 项目纪律是「一轮一包、真机验证通过再叠下一轮」，大爆炸式合并没有验证节奏；
3. 出问题时无法定位是哪一项导致的。

### 1.2 采用"按提交 cherry-pick + 手工接线"

对每个上游提交：

```sh
# 1) 取该提交的 diff，人工判断哪些文件可整块应用
# 2) 与我们补丁重叠的文件，按 hunk 手工打
# 3) 编译 + 单测通过后再进包
```

### 1.3 12 个冲突文件清单（这是全部的手工合并面）

| 文件 | 我们的补丁内容 | 上游改动 | 合并难度 |
|---|---|---|---|
| `package.json` | pnpm 版本、cssMinify | 依赖升级 | 低（只改版本号） |
| `src/core/engine/aria2/aria2-process-manager.ts` | gracefulStop 永不挂死（约 290–410 行） | 探针重试（1–274 行） | **中**：区域基本错开，见 §3.3 |
| `src/core/engine/aria2/aria2-rpc-client.ts` | 端口顺延记录 | 小幅 | 低 |
| `src/core/engine/engine-supervisor.ts` | `activePort` 记录（118 行附近） | probeCode 透传（697、1062 行） | 低 |
| `src/core/engine/engine-supervisor.test.ts` | 测试已按新设计重写 | 上游同步改测试 | **中**：需逐条对 |
| `src/main/index.ts` | 未使用（我们跑 server） | canonicalize 接线 | **跳过**（见 §4.2） |
| `src/main/ipc/commands.ts` | 未使用 | 同上 | **跳过** |
| `src/renderer/routes/downloads/task-actions-menu.tsx` | `finalPath \|\| diskPath`（r66） | 同处改动 | **中**：见 §5.2 |
| `src/server/http/app.ts` | 绑定 127.0.0.1（r65） | **上游未改** | 无冲突 ✅ |
| `src/server/index.ts` | 通知桥安装、删除路径守卫（r65） | 磁力接力接线 | **高**：见 §3.2 |
| `src/server/ipc/commands.ts` | 小幅 | 小幅 | 低 |
| `src/server/ipc/queries.ts` | CLI 真实探测 | 小幅 | 低 |
| `src/shared/locales/*.json`（26 个） | 移植专属文案 | 新增 26 语言条目 | 低（纯增量） |

> 已澄清：`src/server/http/app.ts` 上游**一行没改**，只是 `@fastify/static` 版本号变了。

---

## 二、B1：下载正确性（最高价值，先做）

### 2.1 关闭 HTTP gzip —— 改动最小、收益最大

**问题**：CDN 对大文件返回 `Content-Encoding: gzip` 时，aria2 拿不到真实 `Content-Length`
⇒ 进度条没有总大小、无法分片并发、断点续传失效。

**上游提交**：`67eb868d` #2554

**改动点**（3 处，全部是布尔值）：

```ts
// vendor/motrix/src/core/engine/aria2/aria2-config-builder.ts:321
-  '--http-accept-gzip=true',
+  '--http-accept-gzip=false',

// vendor/motrix/src/core/engine/aria2/aria2-adapter.ts:116
-    options['http-accept-gzip'] !== 'true' ||
+    options['http-accept-gzip'] !== 'false' ||

// vendor/motrix/src/core/engine/aria2/aria2-adapter.ts:553
-      options['http-accept-gzip'] = 'true'
+      options['http-accept-gzip'] = 'false'
```

另外同步 `vendor/motrix/extra/aria2.conf` 的值与注释（会被打进 `resfile/app/extra/`）。

**验证**：找一个 >100MB 且走 CDN 的直链，确认进度条有总大小、暂停后续传字节数连续。

**风险**：低。回退只需把 3 个布尔值改回去。

---

### 2.2 直连磁力不再嵌套 info_hash 子目录

**问题**：直连磁力任务会被 aria2 写进 `Downloads/<info_hash>/file`，多一层无意义目录；
且任务标题停在 `infoHash`，完成时报错。

**上游提交**：`0d15e258` #2553、`d488364d` #2571

**新增文件**（无冲突，整块拷入）：

```
src/core/task/direct-magnet-identity.ts        188 行
src/core/torrent/magnet-follow-reconciler.ts   188 行
```

**需要手工接线的地方**（3 处）：

**① `src/core/task/create-task-handler.ts`**（上游改动明确，可整块对照）

```ts
// 判定未解析磁力
const isUnresolvedMagnet = req.type === 'bt' && req.payload.kind === 'magnet'

// finalName：未解析磁力不预生成
let finalName = isUnresolvedMagnet ? '' : (...)

// finalPath / diskPath：指向 saveDir 而不是 hash 子目录
let finalPath = isUnresolvedMagnet ? effectiveSaveDir : path.join(effectiveSaveDir, finalName)
let diskPath  = isUnresolvedMagnet ? '' : (...)

// addUri 的 saveDir 用 effectiveSaveDir
const params: CreateDownloadParams = { ..., saveDir: effectiveSaveDir, ... }

// 任务展示名用 desiredName
const taskDisplayName = isUnresolvedMagnet ? desiredName : finalName
```

**② `src/core/session/session-manager.ts`**

新增 `cleanupOrphanMediaTempDirs()` + 已有任务恢复时预处理 `followedMetadataGids`
（把父任务归属接力到子 GID）。

**③ `src/server/index.ts`**（⚠️ **冲突文件，最需要小心**）

在 `handlePolledTasks` 里：

```ts
const followedResult = await reconcileFollowedMagnetTasks(rawTasks, {
  taskManager, persistTask,
  lookupFollowedTask: (gid) => rpcClient.tellStatus(gid, TASK_STATUS_FIELDS),
  retireMetadataGid: (gid) => { void adapter.removeDownloadResult(gid).catch(...) },
  log,
})
if (followedResult.dirty) dirty = true
for (const raw of rawTasks) {
  if (followedResult.skippedGids.has(raw.gid)) continue   // ← 新增
  ...
}
```

同时在任务字段变化时补一次 `sessionManager.requestSave()`。

> **⚠️ 我们的 `server/index.ts` 有 r65 的两处补丁**：
> ① `installNativeNotificationBridge()`（1330 行附近）；
> ② 删除路径守卫 `isWithinAllowedSaveDirs()`（1259 行附近）。
> **这两个必须保留**，合并时按 hunk 打，不要整文件覆盖。

**验证**：磁力任务落盘后直接在下载目录，无 hash 子目录；任务标题是真实种子名。

---

### 2.3 不可达路由自动 DNS 回退

**问题**：鸿蒙 PC 双栈 + TUN 代理环境里，aria2 内置 c-ares 优先返回 AAAA 记录，
本机无 IPv6 路由 ⇒ 连接立即失败、下载零速度。

**上游提交**：`1a9a5894` #2572

**改动**：

- `src/core/engine/aria2/dns-fallback.ts`：新增
  `isUnreachableRouteFailure()` / `shouldTriggerDnsFallback()`，
  `createDnsFallbackConsumer` 改用后者；
- `src/core/engine/aria2/translate.ts`：exit code 1 + 不可达路由文案 ⇒ `NetworkError`。

**鸿蒙相关性**：`UNREACHABLE_ROUTE_FAILURE_TEXTS` 里已有 POSIX 的
`Network is unreachable` / `No route to host`，鸿蒙内核报错文案与 Linux 一致，**可直接用**。

**验证**：在开 TUN 代理的环境下下载，确认不再零速度。

**风险**：低。纯逻辑，无平台依赖。

---

### 2.4 跨源签名重定向续传校验

**问题**：网盘/镜像站用带签名与过期时间的 URL，续传时参数变化被误判为"资源变了" ⇒ 续传被拒。

**上游提交**：`025ee47d` #2560

**改动**：`src/core/task/direct-resource-validator.ts` —— 校验跨源重定向身份时忽略
短期签名参数（GitHub Releases / Azure SAS / AWS S3 / R2 / GCS / 阿里云 OSS / 腾讯云 COS），
但**仍严格拒绝**源站、路径、内容参数变更。

**验证**：找一个签名 URL（如 GitHub Release 资产）续传测试。

**风险**：低。纯逻辑。

---

### 2.5 引擎换 `motrix.27`

**已核验事实**：

```
资产：aria2c-1.37.0-motrix.27-linux-arm64.tar.gz
      4,872,506 B
      archive sha256 b48998094d8366283d3ac94124cd1178b322eac5288cd3cf61bc474976c30219
      解包后 aria2c 10,966,792 B
      binary sha256 9e2879365d554127177ac179a3ff7bc2b04efc0218da4ab76637f28ce6dafaea
      类型：ELF shared object, 64-bit LSB arm64, stripped
      readelf -d：无 DT_NEEDED（静态）
```

与现有 `.25`（10,978,944 B）**同形态**，走同一条 hap-bin 通道即可。

**步骤**：

```sh
# 1) 下载并核验
cd /tmp && curl -L -O https://github.com/motrixapp/aria2/releases/download/v1.37.0-motrix.27/aria2c-1.37.0-motrix.27-linux-arm64.tar.gz
sha256sum aria2c-1.37.0-motrix.27-linux-arm64.tar.gz
# 应为 b48998094d8366283d3ac94124cd1178b322eac5288cd3cf61bc474976c30219
tar xzf aria2c-1.37.0-motrix.27-linux-arm64.tar.gz

# 2) 放到构建位置（先删后铺，避免封存态 EPERM）
cd codes/MotrixOHOS
rm -f build/bin/aria2c
cp /tmp/aria2c build/bin/aria2c.new && mv build/bin/aria2c.new build/bin/aria2c
chmod 755 build/bin/aria2c

# 3) 应用证书签名（**必做**，否则 execve 被拒）
sh scripts/sign-elf-appcert.sh build/bin/aria2c

# 4) 同步 engine.lock.json（存档一致性）
#    把 vendor/motrix/scripts/engine.lock.json 换成 v2.5.2 那份

# 5) 出包（脚本会自动铺成 entry/libs/arm64-v8a/aria2c.bin）
sh scripts/build-hap.sh
```

**验证**：
- `spawn-probe.json` 的 `libs-aria2c` 为 `ok`；
- 引擎 ready；
- 一次真实下载完成。

**风险**：低。同形态替换，签名流程不变。

---

## 三、B2：引擎健壮性 + 落盘

### 3.1 aria2 启动探针有界退避重试

**上游提交**：`667799ac` #2559、`aaee4479` #2595

**改动**：`src/core/engine/aria2/aria2-process-manager.ts`（⚠️ 冲突文件）

新增：

- `probeTimeoutMs`（默认 10s）、`probeRetryDelaysMs`（默认 `[200, 500, 1000]`）；
- `Aria2ProbeError` 携带 `probeCode`；
- 瞬态错误码集合 `EBUSY/EACCES/EPERM/ETXTBSY/EAGAIN/EMFILE/ENFILE/ETIMEDOUT`。

**鸿蒙相关性**：这是一组**通用 POSIX** 错误码，鸿蒙同样适用
（我们 r65 就给 `execForOutput` 加过 3s 超时，本质是同一类问题）。

**合并注意**：上游改动集中在文件 **1–274 行**；我们的 `gracefulStop` 补丁在
**290–410 行**，**区域基本错开**，可以按 hunk 打，冲突面很小。

**验证**：故意让 aria2 二进制短暂不可读（`chmod 000`），确认有重试而不是直接失败。

---

### 3.2 BT/DHT 默认端口迁移 6881 → 21301 / 26701

**上游提交**：`eee05f1c` #2558

**改动**（5 处）：

```ts
// 1) 默认值
src/shared/schemas/engine-settings.ts
-  listenPort: z.number().int().min(1024).max(65535).catch(6881),
-  dhtListenPort: z.number().int().min(1024).max(65535).catch(6881),
+  listenPort: z.number().int().min(1024).max(65535).catch(21301),
+  dhtListenPort: z.number().int().min(1024).max(65535).catch(26701),

// 2) 设置迁移 v13 → v14
src/core/settings/migrations.ts
+  export const CURRENT_SETTINGS_VERSION = 14   // 13 → 14
+  migrateV13ToV14：仅当旧值 === 6881 时替换，保留用户自定义端口

// 3) 新错误码
src/shared/errors.ts
+  BtPortBindFailed = 'DL_BT_PORT_BIND_FAILED',

// 4) 错误文案映射
src/shared/task-error/descriptor.ts
+  DL_BT_PORT_BIND_FAILED: 'btPortBindFailed',

// 5) 识别绑定失败
src/core/engine/aria2/translate.ts
+  rawErrorCode === '1' && rawErrorMessage === 'Errors occurred while binding port.'
+    ⇒ BtPortBindFailed
```

**⚠️ 必须核验（交给 bug 对话）**：

1. **鸿蒙上 21301 / 26701 能否 bind**？
   6881 已跑通，但这两个端口没有验证过。
   **建议先写一个探针包**：在端侧 `net.createServer().listen(21301/26701)`，
   结果写进 `cli-probe.json` 同级文件。
2. **设置迁移的幂等性**：我们端侧已有真实 `settings.json`，
   需在本地用真实文件跑一遍迁移单测（重复执行两次结果应一致）。

**风险**：中。端口策略未验证；迁移有数据风险（但逻辑上是安全的）。

---

### 3.3 网络变化后刷新 aria2 DNS 缓存

**上游提交**：`aaee4479` #2595

**好消息**：**这一项不需要写 ArkTS，纯 Node 实现**（我之前的评估说需要 ArkTS，
那是错的，已更正）。

**新增文件**（无冲突，整块拷入）：

```
src/core/engine/aria2/aria2-network-dns.ts   75 行
```

实现要点：

- `dnsNetworkSignature()` 用 `node:os` 的 `networkInterfaces()` + `node:dns` 的
  `getServers()` 拼出"网络指纹"，**包含 TUN 接口、排除 loopback**；
- `Aria2NetworkDns` 类：指纹变化时，重新提交 `async-dns` 让 aria2 fork
  清空进程级 DNS 缓存（即使值没变也会清）；
- 失败只记 warn —— 可选维护，不能阻断下载。

**接线点**：上游在 `engine-supervisor.ts` / RPC 客户端构造处，
需要在「添加、恢复、重试下载」前调 `refresh()`，心跳也检查。

**鸿蒙相关性**：`node:os` / `node:dns` 在 libnode 上可用（同 libuv）。
**但需验证**：鸿蒙的 `networkInterfaces()` 能否正确枚举到 TUN 接口。

**验证**：切换代理（开/关 TUN）后下载，确认不会持续命中旧 DNS。

**风险**：中。需确认 `networkInterfaces()` 在端侧的返回值。

---

### 3.4 符号链接 saveDir 规范化

**上游提交**：`a9ddb64d` #2570

**新增文件**（无冲突）：

```
src/core/fs/canonicalize-save-dir.ts   111 行
```

实现：只对**已存在的祖先目录**做 `realpath`，再把尚未创建的子目录片段拼回去；
不对 saveDir 内部做 realpath，以保证 finalize-fs 的 `O_NOFOLLOW` 仍能拦截符号链接逃逸。

**⚠️ 必须补的接线（上游只接在 Electron main，我们跑 server）**：

上游在 `src/main/index.ts` 和 `src/main/ipc/commands.ts` 接线 —— **这两个文件我们不用**。
端侧对应位置是：

- `src/server/index.ts`：初始化时把 `prepareSaveDir: canonicalizeSaveDir` 传进去；
- `src/server/ipc/commands.ts`：磁力提交前 `canonicalizeSaveDir(req.saveDir || default)`。

**⚠️ 必须核验（交给 bug 对话）**：
我们的下载目录是 `Download/com.lyldeer.motrix`，**理论上不是符号链接**。
`CUSTOM_SANDBOX` 换域后路径视图可能变化，但未验证。
**如果确认不需要，这一项可以跳过**（省一轮工作量）。

---

## 四、B3：yt-dlp 入口隐藏

### 4.1 为什么不跟功能本体

| 硬障碍 | 说明 |
|---|---|
| 需要 yt-dlp 可执行文件 | yt-dlp 是 Python 程序 |
| 平台资产不含鸿蒙 | `ytdlp-locator.ts` 按 `process.platform` 选 win32/darwin/linux |
| 完整 YouTube 需 Deno | 额外 JS 运行时 |
| 上游安装器从 GitHub 下平台资产 | 鸿蒙恒 `unsupported` |

> 结论：**不移植约 4000 行代码**，只做入口隐藏，避免"点了没反应"。

### 4.2 隐藏落点

上游 2.5.2 把媒体工具卡片重组过：

| 文件 | 我们当前 | 上游 v2.5.2 |
|---|---|---|
| `media-tools-section.tsx` | 706 行 | 646 行 |
| `media-advanced-options.tsx` | 不存在 | 新增 |
| `media-install-controls.tsx` | 不存在 | 新增 |
| `use-video-tool-status.ts` | 不存在 | 新增 |

**做法**（两选一，建议 A）：

**A. 只隐藏 yt-dlp 相关区域，保留 FFmpeg**
- 在 `media-tools-section.tsx` 里按 `isHarmonyShell()` 判断，
  yt-dlp 卡片/安装按钮区块不渲染；
- FFmpeg 区域保持现状（我们 r64 已随包，能用）。
- 新增两个组件的 import 也要一并门控。

**B. 整个媒体工具卡片隐藏**
- 实现简单（一行条件），但会把**已工作的 FFmpeg 也一起藏掉**，损失功能。

**建议 A**，并在 `docs/UPSTREAM-PATCHES.md` 记一条补丁。

> 注意：新增的 `media-tools-section` 相关 i18n 条目（26 语言）照常合入，
> 只是鸿蒙壳不渲染 —— 这样上游升级时冲突最小。

### 4.3 顺带要做的

`add-task` 表单里有 yt-dlp 媒体预览面板（`media-draft-panel.tsx` 等 6 个新文件），
鸿蒙壳下也要门控，否则粘贴视频链接会出现"解析失败"。

---

## 五、B4：依赖升级

### 5.1 依赖变动清单（零新增）

| 包 | 我们 | 上游 v2.5.2 |
|---|---|---|
| `@fastify/static` | ^10.1.11 | **^11.0.0** ← 大版本，重点验 |
| `@fastify/websocket` | ^11.3.7 | ^11.3.8 |
| `@hookform/resolvers` | ^7.0.6 | ^7.0.10 |
| `@tanstack/react-virtual` | ^3.14.26 | ^3.14.31 |
| `@trimjs/web-app` | ^0.6.0 | ^0.7.0 |
| `@xyflow/react` | ^13.0.1 | ^13.0.3 |
| `elkjs` | ^0.12.1 | ^0.12.2 |
| `i18next` | ^27.1.3 | ^27.2.10 |
| `lucide-react` | ^1.73.0 | ^1.85.0 |
| `react-i18next` | ^18.0.2 | ^18.0.3 |
| `react-router` | ^8.5.1 | ^8.5.3 |
| `recharts` | ^3.10.1 | ^3.11.3 |
| `shadcn` | ^4.23.0 | ^4.23.1 |
| `tailwind-merge` | ^3.7.0 | ^3.7.2 |
| `undici` | ^8.12.4 | ^8.14.0 |
| `ws` | ^8.23.0 | ^8.23.1 |

**零新增依赖** —— 不引入新的原生模块，这点很关键。

### 5.2 安全修复

`minimatch` 11.0.8（3 个 CVE），纯依赖层，建议随 B4 一起。

### 5.3 已澄清

`@fastify/static` 10→11：上游**没有改** `src/server/http/app.ts`，
只是版本号。升级后实跑一次 UI 加载确认即可。

**风险**：中。大版本升级后需重跑 vite 构建 + 全量相关单测。

---

## 六、明确不跟的部分

| 上游内容 | 理由 |
|---|---|
| yt-dlp 功能本体（约 4000 行） | 鸿蒙硬限制（§4.1） |
| 应用内 yt-dlp 安装器 | 同上 |
| Windows NTFS 文件隧道（#2586） | Windows 专属 |
| macOS smbfs 目录同步（#2555） | macOS 专属 |
| Synology DSM 相关（#2568、#2580） | 端侧 `nas.ts` 恒不启用 NAS 模式 |
| Electron 45.5 升级 | 端侧不用 Electron |
| 会话库迁移 v10/v11 | 纯 yt-dlp 专用表，不跟功能就不用跟 |

---

## 七、版本号与文档

若 B1–B4 全部落地：

- `versionName`：`2.5.2.<轮次>`（如 `2.5.2.70`）
- `versionCode`：`2505` + `00` + 轮次三位 = `250500070`
- 同步改：`AppScope/app.json5` 注释、`README.md`、`docs/RELEASE.md`
- `docs/UPSTREAM-PATCHES.md` 补本轮新增的移植改造点
- `docs/worklog/upstream.md` 记录每批的合并结论

> `versionCode` 从 `2405xxxxx` → `2505xxxxx` 是**增大**，覆盖安装没问题。

---

## 八、给 bug 对话的核验清单（按优先级）

### 必须验（阻塞开工）

| # | 事项 | 建议做法 |
|---|---|---|
| 1 | **鸿蒙能否 bind 21301 / 26701** | 写探针包，`net.createServer().listen()` 探两个端口，结果写文件 |
| 2 | **`networkInterfaces()` 在端侧能否枚举到 TUN 接口** | 探针包输出 `os.networkInterfaces()` 全文 |
| 3 | **设置迁移 13→14 的幂等性** | 用真实 `settings.json` 副本跑两遍迁移，比对结果 |

### 建议验（影响工作量）

| # | 事项 | 说明 |
|---|---|---|
| 4 | `canonicalize-save-dir` 是否真需要 | 我们的下载目录是否符号链接 |
| 5 | `@fastify/static` 11 升级后 UI 是否正常 | 实跑一次 |
| 6 | 三个冲突文件的 hunk 是否真的不重叠 | 重点 `server/index.ts`、`aria2-process-manager.ts` |

### 已知不需要验（我已核实）

- `src/server/http/app.ts` 上游未改（版本号而已）
- 会话库 v10/v11 只是新增媒体表，无数据迁移
- 引擎 `.27` 是静态 ELF、无 `DT_NEEDED`，同形态替换

---

## 九、协作方式建议

1. **核验阶段**（bug 对话）：按第八节跑，结论写回 `docs/worklog/bugfix.md`；
2. **对齐**：核验结果出来后，我们两个对话确认批次调整（比如 §3.4 若不需要就省一轮）；
3. **实施阶段**：建议按批次分派 ——
   - B1 的 2.1/2.3/2.4（纯逻辑）可以任一方做；
   - B1 的 2.2/2.5 与 B2 涉及 vendor 冲突合并，建议由一方主做、另一方复核；
   - yt-dlp 入口隐藏（B3）是纯渲染层，适合单独一轮；
4. **每批结束**：出包 → 写 testplan → 真机验证 → 更新 STATUS/CHANGELOG → 推 git。

---

## 十、参考

- 完整评估：[UPSTREAM-EVAL-v2.5.2.md](UPSTREAM-EVAL-v2.5.2.md)
- 上游仓库：<https://github.com/agalwood/Motrix>
- 对比视图：<https://github.com/agalwood/Motrix/compare/e17aed07...v2.5.2>
- 我们的移植补丁清单：[UPSTREAM-PATCHES.md](UPSTREAM-PATCHES.md)
- 协作规矩：[LOGGING.md](LOGGING.md) · 当前状态：[STATUS.md](STATUS.md)
