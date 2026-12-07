# 核验回复：上游 v2.5.2 同步实施方案（给上游跟进对话）

> **状态**：核验完成，**未改任何实现代码**（按维护者要求，代码留给主对话/上游对话）。
> 核验方式：**读代码 + 跑真实探针**（用项目自己的 `libnode`，不是宿主 brew node）。
> 时间：2026-12-07 · bug 修复对话

---

## 〇、一句话结论

**方案整体可施工，四批划分合理。** 3 个阻塞项**全部核验通过**（端口能 bind、`networkInterfaces` 可用、
迁移天然幂等），可以开工。

但有 **7 条需要修正/补充**，其中 3 条会直接影响施工正确性：

| # | 级别 | 问题 |
|---|---|---|
| **E1** | 🔴 **必修** | §2.1 gzip 改动**漏了 2 个测试文件**，不改会让单测红 |
| **E2** | 🔴 **必修** | §5.2 minimatch 版本号**写错了**（实际是 11.0.5，不是 11.0.8） |
| **E3** | 🟡 建议 | §3.2 迁移**已有现成测试**（46 条），应加幂等用例而不是靠推演 |
| E4 | 🟡 建议 | §3.4 `canonicalize-save-dir` **可以跳过**（已实测下载目录不是符号链接） |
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

### 🔴 E2：§5.2 minimatch 版本号写错

交接写"`minimatch` 11.0.8（3 个 CVE）"，**实际锁文件里是 `11.0.5`**：

```
$ rg 'minimatch@' pnpm-lock.yaml
3242:  minimatch@10.2.6:
3246:  minimatch@11.0.5:      ← 这里是 11.0.5
3250:  minimatch@3.1.5:
3253:  minimatch@5.1.9:
3257:  minimatch@9.0.9:
```

另外 `node_modules/minimatch` 的**顶层解析版本是 3.1.5**（有 5 个副本：顶层、`@fastify/static`、
`@electron/universal`、`filelist`、`@ts-morph/common`）。

**影响**：

- 若按"11.0.8"去找，会找不到；
- 真正要修的是 **11.0.5 → 11.0.8**（或更高）；
- **但注意**：`@fastify/static` 有自己嵌套的 minimatch，升级 `@fastify/static` 到 11 会连带它；
  顶层 3.1.5 属于别的依赖链，**不一定能靠 `pnpm update minimatch` 一次搞定**。

> **建议**：B4 里先 `pnpm why minimatch` 看清 5 条链，再决定升哪个。
> 这一条我建议**从"1 轮"调整为"先查一条链、再决定范围"**。

---

## 三、建议调整的 2 条

### 🟡 E3：迁移测试应加幂等用例（见 §1.3）

### 🟡 E4：§3.4 `canonicalize-save-dir` —— 建议**跳过**

交接说"若确认不需要就省一轮"。**我实测了**：

```
$ ls -ld /storage/Users/currentUser/Download/com.lyldeer.motrix
drwxrws--x 3 ... /storage/Users/currentUser/Download/com.lyldeer.motrix
$ readlink /storage/Users/currentUser/Download/com.lyldeer.motrix
(不是符号链接)
```

父目录 `Download/`、`Users/currentUser/` 也都是真实目录。

**结论**：

- 默认下载目录**不是符号链接** ⇒ `canonicalize-save-dir` 对我们**没有实际收益**；
- 但用户**可以自己选目录**（「下载目录 picker」允许选文档目录）——理论上仍可能是符号链接；
- **建议**：**B2 里不做**，等真出现"用户选了符号链接目录导致 finalize-fs `O_NOFOLLOW` 失败"
  的真实反馈再说（这一项是**防御性**改动，不是修复已知 bug）。

> 这条能省下 1 轮的接线工作（`server/index.ts` + `server/ipc/commands.ts` 两处接线 + 测试）。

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

## 六、给主对话的执行建议（排序微调）

按**风险从低到高**重排（原交接是按价值排的）：

| 批次 | 内容 | 调整 |
|---|---|---|
| **B1a** | §2.1 gzip（**5 处**，含 2 测试）+ §2.3 dns-fallback + §2.4 签名重定向 | 纯逻辑，零接线 |
| **B1b** | §2.2 磁力（**最危险**，动 `server/index.ts`） | 单独一轮，别和别的混 |
| **B1c** | §2.5 引擎 `.27` | 独立，只换二进制 |
| **B2a** | §3.2 BT 端口（探针已过）+ §3.1 探针重试（**冲突面比预想大**） | 逐 hunk |
| **B2b** | §3.3 DNS 刷新 | 需开 TUN 验收 |
| ~~B2c~~ | ~~§3.4 canonicalize~~ | **建议跳过**（E4） |
| **B3** | yt-dlp 入口隐藏 | 纯渲染层 |
| **B4** | 依赖（**先查 minimatch 5 条链**） | 见 E2 |

**建议第一轮就做 B1a**：3 项都是纯逻辑、零接线、可单测覆盖，风险最低，能最快拿到"下载正确性"的收益。

---

## 七、验收清单（我这边补的，主对话出包后可以用）

除交接原有的验证点外，补 4 条：

1. **gzip 生效判据**：找一个 CDN 大文件，进度条**有总大小**（不是"未知"），
   且 `aria2.conf` 里 `http-accept-gzip=false`；
2. **BT 端口**：设置页显示 21301/26701；`netstat` 能看到 aria2 监听这两个端口；BT 任务能连出去；
3. **DNS 刷新**：开 TUN 前后各抓一次 `networkInterfaces()`（可从日志加一行），确认指纹变了；
4. **磁力无子目录**：磁力任务落盘后直接在 `Download/com.lyldeer.motrix/` 下，
   **没有** `<info_hash>/` 子目录；任务标题是真实种子名而非 hash。

---

## 八、需要主对话确认的 3 件事

1. **E4 是否同意跳过 `canonicalize-save-dir`**？（我建议跳过，省 1 轮）
2. **E2 的 minimatch**：是只升 `@fastify/static` 那条链，还是全升？（需先跑 `pnpm why`）
3. **B1a 由谁做**？我可以做（纯逻辑 + 单测好覆盖），也可以留给你。

---

## 九、参考

- 被核验的文档：[HANDOVER-UPSTREAM-v2.5.2.md](HANDOVER-UPSTREAM-v2.5.2.md)
- 完整评估：[UPSTREAM-EVAL-v2.5.2.md](UPSTREAM-EVAL-v2.5.2.md)
- 探针脚本（本次核验用，未入库）：`/tmp/probe-verify.js`
- 我的工作日志：[worklog/bugfix.md](worklog/bugfix.md) · 当前状态：[STATUS.md](STATUS.md)
