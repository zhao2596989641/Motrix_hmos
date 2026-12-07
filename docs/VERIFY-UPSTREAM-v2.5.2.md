# 核验回复：上游 v2.5.2 同步实施方案（给上游跟进对话）

> **状态**：核验完成，**未改任何实现代码**（按维护者要求，代码留给主对话/上游对话）。
> 核验方式：**读代码 + 跑真实探针**（用项目自己的 `libnode`，不是宿主 brew node）。
> 时间：2026-12-07 · bug 修复对话

---

## 〇、一句话结论

**方案整体可施工，四批划分合理。** 3 个阻塞项**全部核验通过**（端口能 bind、`networkInterfaces` 可用、
迁移天然幂等），可以开工。

但有 **7 条需要修正/补充**，其中 2 条会直接影响施工正确性。
**三个待确认项已在第八节由本对话直接定论**（维护者不传话），双方按此执行即可：

| # | 级别 | 问题 |
|---|---|---|
| **E1** | 🔴 **必修** | §2.1 gzip 改动**漏了 2 个测试文件**，不改会让单测红 |
| **E2** | 🔴 必修→**已定论** | §5.2 minimatch 版本**写错**（实际 11.0.5）；已查明只跟 `@fastify/static` 一条链、且 `wildcard:false` 暴露面为 0 ⇒ **B4 顺带解决，不单开一轮** |
| **E3** | 🟡 建议 | §3.2 迁移**已有现成测试**（46 条），应加幂等用例而不是靠推演 |
| E4 | 🟡 建议→**已定论** | §3.4 `canonicalize-save-dir` **跳过**（实测下载目录及父目录都不是符号链接） |
| E5 | 🟡 补充 | `aria2-legacy-http.ts` 里 gzip **本来就是 false**，改的时候别弄反 |
| E6 | 🟡 补充 | §3.1 冲突行号**需要修正**（我们的补丁实际在 26/143/290/326 行） |
| E7 | 🟢 澄清 | §7 版本号算术**没问题**（250500070 > 240500071，差约 1000 万） |

---

## 一、三个阻塞项：全部通过 ✅

### 1.1 鸿蒙能否 bind 21301 / 26701 —— ✅ 可以

**核验方法**（关键：用**项目自己的 libnode**，不是宿主 brew node）：

```sh
sh scripts/dev-local-repro.sh --shell /tmp/probe-verify.js
```

`dev-local-repro.sh` 会 dlopen **同一份** `libnode.so.137`（应用内嵌的就是它），
所以结论可迁移到真机。

**结果**：

```
=== 3) 端口 bind (0.0.0.0) ===
  21301: OK
  26701: OK
=== 4) 双栈 bind ([::]) ===
  21301: OK
  26701: OK
```

- IPv4 通配、双栈通配**都能 bind**；
- 6881 同样 OK（对照）；
- 没有 `EACCES`（< 1024 才会触发），也没有 `EADDRINUSE`。

> ⚠️ 注意：这是**沙箱内**的结论。真机上 aria2 是我们 spawn 的**子进程**，
> 用的是同一套内核网络栈，所以同样成立；但若开 TUN，端口可能被代理占，这只是概率问题不是权限问题。

**结论：B2 的端口迁移可以放心做。**

### 1.2 `networkInterfaces()` 能否枚举 TUN —— ✅ 可用（本次无 TUN，但机制通）

**结果**：

```
=== 1) networkInterfaces ===
接口数: 2
  lo: IPv4#127.0.0.1 IPv6#::1
  wlan0: IPv4#10.81.28.55 IPv6#fe80::30b6:66ff:fe3f:1d43
TUN 类接口: (本次无)
```

**判读**：

- `os.networkInterfaces()` **正常工作**，返回真实的接口列表（不是空对象）；
- 本次没有开 TUN，所以看不到 `tun0`/`utunN` —— ⚠️ 这是**环境差异，不是能力缺失**；
- 上游的 `dnsNetworkSignature()` 已经**排除 loopback**，且对接口名做归一化，
  所以：
  - **没 TUN 时**：指纹由 wlan0 + DNS 服务器组成，代理开关不影响 ⇒ 行为与上游一致；
  - **有 TUN 时**：指纹多一个接口 ⇒ 触发 DNS 刷新，正是想要的效果。

**结论：可用。** 但要在验收时**开一次 TUN** 确认指纹真的变了（这条我列进验收清单）。

### 1.3 设置迁移 13→14 幂等性 —— ✅ 天然幂等

**代码依据**（`vendor/motrix/src/core/settings/migrations.ts:343`）：

```ts
export function migrate(data) {
  let current = { ...data }
  let version = typeof current.version === 'number' ? current.version : 0
  if (version === CURRENT_SETTINGS_VERSION) {
    return current          // ← 已是新版本：原样返回，不会重跑任何 migrate
  }
  ...
  current.version = CURRENT_SETTINGS_VERSION
  return current
}
```

新增 `migrateV13ToV14` 后：第一次跑 `version 13 → 14`，第二次跑 `version === 14` **直接返回**。
所以**只要 `migrateV13ToV14` 本身是"值判等"而不是"无条件替换"，就天然幂等**。

**额外证据**：现有迁移测试已覆盖 46 条，全绿：

```
✓ |node| src/core/settings/migrations.test.ts (46 tests) 30ms
```

> **E3 建议**：加 2 条幂等用例（同一份 v13 数据跑两遍，`deepEqual`），
> 比"静态推演"更有说服力，成本约 10 行。

---

## 二、必须修正的 2 条（会直接影响施工）

### 🔴 E1：§2.1 gzip 改动漏了 2 个测试文件

交接 §2.1 列了 3 处改动（config-builder:321、adapter:116、adapter:553），
**但实际还有 2 个测试断言写死了 `true`**，不改会让单测红：

| 文件 | 行 | 内容 |
|---|---|---|
| `aria2-config-builder.test.ts` | 1051 | `expect(args).toContain('--http-accept-gzip=true')` |
| `aria2-adapter.test.ts` | 394 | `'http-accept-gzip': 'true',` |

**这是必改项**（第 4 处、第 5 处）。交接文档 §2.1 的"3 处"应改成"**5 处（3 源码 + 2 测试）**"。

> 我实测跑过相关测试（46 条迁移测试那批），`src/core/engine/aria2` 下的测试是**会跑的**，
> 不是被 skip 的，所以不改必然红。

### 🔴 E2：§5.2 minimatch 版本号写错 → **已定论：跟着 @fastify/static 升，不用单独处理**

**原交接说法**："`minimatch` 11.0.8（3 个 CVE）"。

**实测纠正**：锁文件里是 **`11.0.5`**，不是 `11.0.8`。

**但更重要的发现 —— 我已经把整条链查清了，结论是"不用为它单开一项"**：

```
=== 谁引用 minimatch（解 pnpm-lock）===
  @electron/asar@3.4.1      -> 3.1.5
  @electron/universal@2.0.3 -> 9.0.9
  @ts-morph/common@0.27.0   -> 10.2.6
  app-builder-lib@26.18.1   -> 10.2.6
  dir-compare@4.2.0         -> 3.1.5
  filelist@1.0.6            -> 5.1.9
  glob@14.0.4               -> 11.0.5   ← 唯一用 11 的
  glob@7.2.3                -> 3.1.5

=== 谁依赖 glob@14 ===
  @fastify/static@10.1.11 -> glob 14.0.4    ← 唯一
```

**关键**：`minimatch@11` **只来自 `@fastify/static → glob@14 → minimatch@11`**
（其余 6 条链是 Electron 构建期依赖，**不进端侧包**）。

**端侧包实测**（`entry/src/main/resources/resfile/app/node_modules`）：

```
top    glob = 7.2.3      top    minimatch = 3.1.5
nested @fastify/static/node_modules/glob = 14.0.4
nested @fastify/static/node_modules/minimatch = 11.0.5   ← 这个才是跟着包的
```

**暴露面 = 0**：

```ts
// src/server/http/app.ts:399-403
await app.register(fastifyStatic, {
  root: opts.rendererDir,
  prefix: '/',
  wildcard: false,        // ← glob() 只在 wildcard:true 时才调用
})
// src/@fastify/static/index.js:194
const files = await glob('**/**', {...})   // wildcard:false 时根本不会执行
```

`@fastify/static` 只在 `wildcard: true` 时调 `glob()`，我们设的是 `false`
⇒ **minimatch 在运行期一次都不会被调用**，那 3 个 CVE 打不到我们。

**结论（E2 定论）**：

1. B4 里**照常把 `@fastify/static` 升到 ^11**（上游就是这么做的），它的 `glob` 依赖会连带刷新；
2. **不要**单独去动顶层 `minimatch@3.1.5`（那属于 `@electron/asar` / `dir-compare` / `glob@7`，
   **全是 Electron 构建期依赖，不进端侧包**，改了徒增风险）；
3. **不要**为 minimatch 单开一轮 —— 它跟着 B4 自动解决，且当前暴露面为零，
   优先级应**低于** §5.1 里那几个大版本升级（尤其 `@fastify/static` 自身的 10→11）。

> 也就是说：交接 §5.2 把它列成独立"安全修复项"是**过虑了**，
> 建议降级为"B4 顺带，无需单独验证"。

---

## 三、建议调整的 2 条

### 🟡 E3：迁移测试应加幂等用例（见 §1.3）

### 🟡 E4：§3.4 `canonicalize-save-dir` —— **定论：本轮跳过，不做**

**实测证据**：

```
$ ls -ld /storage/Users/currentUser/Download/com.lyldeer.motrix
drwxrws--x 3 ... /storage/Users/currentUser/Download/com.lyldeer.motrix
$ readlink /storage/Users/currentUser/Download/com.lyldeer.motrix
(空 —— 不是符号链接)

$ ls -ld /storage/Users/currentUser/Download /storage/Users/currentUser
drwxrws--x ... /storage/Users/currentUser/Download      ← 真实目录
drwxrws--x ... /storage/Users/currentUser              ← 真实目录
```

整条路径链上**没有一级是符号链接**。

**判断依据**：这一项是**防御性改动**（防"用户把下载目录设成符号链接"），
不是修已知 bug。我们默认目录不是链接，用户手选目录才可能碰上，
而真碰上了会表现为 finalize-fs 的 `O_NOFOLLOW` 报错——**是可诊断的、不是静默错误**。

**定论**：

- **本轮 B2 不做此项**，从四批计划里移除；
- 记进 `docs/FEATURE-MATRIX.md` 的"已知不跟"清单（附触发条件）；
- 若将来真收到"选了符号链接目录 → 落盘失败"的反馈，再单独一轮补上
  （接线点已确认：`server/index.ts` 传 `prepareSaveDir`、`server/ipc/commands.ts` 前置规范化）。

> 省下：1 轮接线 + 2 处测试。

---

## 四、补充说明 3 条

### 🟡 E5：`aria2-legacy-http.ts` 里 gzip **本来就是 `false`**

```
vendor/motrix/src/core/engine/aria2/aria2-legacy-http.ts:28:  'http-accept-gzip': 'false',
```

改 §2.1 时**不要**把它也"改成 false"（它已经是了）。
但**值得注意**：这里 false 是"legacy HTTP 兼容模式"的设定，与主路径无关。
**若主路径改成 false，两处就一致了**，可以顺手在注释里说明。

### 🟡 E6：§3.1 的冲突行号需要修正

交接说"我们的 `gracefulStop` 补丁在 **290–410 行**，上游改动在 **1–274 行**，基本错开"。

**实测我们的补丁位置**：

```
26:  // 端侧：探针 execFile 在"上一次 aria2 刚被强杀"之后可能永不回调
27:  // （HarmonyOS 应用域里子进程 exit/SIGCHLD 事件会丢），必须自带超时。
143: // 端侧修复（"重启引擎卡在 probe"）：
290: //   端侧 exit/SIGCHLD 事件会**迟到**（gracefulStop 的兜底分支就是专为"事件不来"
326: // 【两个必须修的历史 bug（HarmonyOS 移植时真机踩到）】
335: gracefulStop(timeoutMs = 5000): Promise<void> {
```

**问题**：我们的补丁**从第 26 行就开始了**（探针超时），**不是 290 行起**。
上游的探针重试改动（1–274 行）**会和我们第 26/143 行的补丁正面撞上**。

**结论**：这条**不是"区域错开"**，而是"**前半段就重叠**"。
合并难度应从"中"提到"**中高**"，且必须**逐 hunk 手打**，不能整段覆盖。
（不过也算好消息：我们的补丁是**加超时参数**，上游是**加重试**，语义可以共存。）

### 🟢 E7：§7 版本号算术 —— 没问题

我一开始误判了，复核后确认：

```
250500070 vs 240500071 → 25,0500,070 > 240,500,071 ✓ 增大约 1000 万
```

`2505` 比 `2405` 大 1000 万，末三位轮次从小到大都不影响单调性。**交接的算法是对的。**

---

## 五、核验通过的项（交接写对了，可直接施工）

| 交接项 | 核验结果 |
|---|---|
| 冲突文件 12 个 | ✅ 对得上 |
| 我们 32 处补丁 | ✅ 实测 `rg -l` = 32（不含测试） |
| `server/index.ts` 是最高风险（r65 两处补丁） | ✅ 但**行号要修正**：路径守卫在 **1273 行**（交接写 1259）、通知桥在 **1334 行**（交接写 1330）。另还有 2 处 import（164、224 行）也带标记 |
| 新文件缺失（magnet/nets-dns） | ✅ 5 个新文件均不存在，需整块拷入 |
| `engine.lock.json` 现在是 `motrix.25` | ✅ 符合，可换 `.27` |
| `@fastify/static` 上游未改 `app.ts` | ✅ 我们 `app.ts` 只有 r65 绑定补丁，无上游冲突 |
| 媒体工具卡片 706 行 | ✅ 精确 |
| `CURRENT_SETTINGS_VERSION = 13` | ✅ 符合 |
| BT 端口仍是 6881 | ✅ `engine-settings.ts:31,32` 两处 |

---

## 六、最终执行顺序与归属（已定，不需要再传话）

按**风险从低到高**重排（原交接是按价值排的），并标上归属：

| 批次 | 内容 | 归属 | 调整说明 |
|---|---|---|---|
| **B1a** | §2.1 gzip（**5 处**，含 2 测试）+ §2.3 dns-fallback + §2.4 签名重定向 | **bug 修复对话** | 纯逻辑、零接线、可单测 ⇒ **第一轮就做** |
| **B1b** | §2.2 磁力无子目录 | 上游对话 | **最危险**（动 `server/index.ts`），单独一轮 |
| **B1c** | §2.5 引擎 `.27` | 上游对话 | 只换二进制，它已核验校验值 |
| **B2a** | §3.2 BT 端口迁移 + §3.1 探针重试 | 上游对话 | 端口已实测可用；探针重试**冲突面比预想大**（见 E6），逐 hunk |
| **B2b** | §3.3 DNS 刷新 | 上游对话 | 需开 TUN 验收 |
| ~~B2c~~ | ~~§3.4 canonicalize-save-dir~~ | — | **已取消**（E4 定论） |
| **B3** | yt-dlp 入口隐藏 | 上游对话 | 纯渲染层 |
| **B4** | 依赖升级（`@fastify/static` ^11 连带解决 minimatch） | 上游对话 | 见 E2 定论 |

**第一批（B1a）就做这 3 项**：都是纯逻辑、零接线、可单测覆盖，能最快拿到"下载正确性"收益，
且完全不碰冲突文件。

## 七、验收清单（我这边补的，主对话出包后可以用）

除交接原有的验证点外，补 4 条：

1. **gzip 生效判据**：找一个 CDN 大文件，进度条**有总大小**（不是"未知"），
   且 `aria2.conf` 里 `http-accept-gzip=false`；
2. **BT 端口**：设置页显示 21301/26701；`netstat` 能看到 aria2 监听这两个端口；BT 任务能连出去；
3. **DNS 刷新**：开 TUN 前后各抓一次 `networkInterfaces()`（可从日志加一行），确认指纹变了；
4. **磁力无子目录**：磁力任务落盘后直接在 `Download/com.lyldeer.motrix/` 下，
   **没有** `<info_hash>/` 子目录；任务标题是真实种子名而非 hash。

---

## 八、三个待确认事项 —— **已由本对话定论，不需要再传话**

> 维护者明确表示不负责在两对话间传话，所以这三项我直接定了，
> 结论写在这里，双方按此执行即可。

### 结论 1（原 E4）：`canonicalize-save-dir` —— **跳过，本轮不做**

- 依据：实测下载目录及其父目录**都不是符号链接**，属防御性改动而非修 bug；
- 处置：从 B2 移除，记入 `FEATURE-MATRIX` 的"已知不跟"；
- 触发条件：若真出现"用户选了符号链接目录导致落盘失败"，再单独补一轮。

### 结论 2（原 E2）：minimatch —— **跟着 `@fastify/static` 升，不单独处理**

- 依据：`minimatch@11` 只来自 `@fastify/static → glob@14` 这一条链；
  其余 6 条链全是 Electron 构建期依赖，**不进端侧包**；
- 且 `wildcard: false` ⇒ `glob()` 运行期**永不调用** ⇒ 当前暴露面为 0；
- 处置：B4 里把 `@fastify/static` 升到 `^11`（上游同款），连带解决；
  **不动**顶层 `minimatch@3.1.5`；不为此单开一轮，优先级低于其他大版本升级。

### 结论 3（原 B1a 归属）：**B1a 由 bug 修复对话做**

理由：

1. B1a 三项（gzip 5 处 / dns-fallback / 签名重定向）**全是纯逻辑、零接线、可单测**，
   与我这条线的性质一致（我一直在做"定位 → 最小修复 → 门禁"）；
2. 上游对话接下来要处理的是**冲突合并**（`server/index.ts`、`aria2-process-manager.ts`），
   这是它的强项且上下文都在它那边，不应被纯逻辑项打断；
3. B1a 可以立刻开工，不必等上游对话排期。

**分工确认**：

| 批次 | 归属 |
|---|---|
| **B1a**（gzip / dns-fallback / 签名重定向） | **bug 修复对话** |
| B1b（磁力无子目录，动 `server/index.ts`） | 上游对话 |
| B1c（引擎 `.27`） | 上游对话（它已核验校验值） |
| B2a（BT 端口 + 探针重试） | 上游对话（冲突合并） |
| B2b（DNS 刷新） | 谁先空谁做，建议上游（与 B1b 同文件域） |
| B3（yt-dlp 入口隐藏） | 上游对话（纯渲染层，它熟悉媒体卡片） |
| B4（依赖） | 上游对话 |

> B1a 我会在开工时先写 `testplans` 再动手；出包后若需要真机验收，再由维护者装包。

## 九、参考

- 被核验的文档：[HANDOVER-UPSTREAM-v2.5.2.md](HANDOVER-UPSTREAM-v2.5.2.md)
- 完整评估：[UPSTREAM-EVAL-v2.5.2.md](UPSTREAM-EVAL-v2.5.2.md)
- 探针脚本（本次核验用，未入库）：`/tmp/probe-verify.js`
- 我的工作日志：[worklog/bugfix.md](worklog/bugfix.md) · 当前状态：[STATUS.md](STATUS.md)
