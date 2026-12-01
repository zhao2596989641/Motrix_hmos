# worklog · bug 修复对话

> 本文件只记 **bug 修复对话** 的工作。只追加，不重排历史。
> 格式：`## YYYY-MM-DD · 标题`，每条写「现象 / 定位 / 修法 / 证据」。

---

## 2026-12-01 · 建立日志（此前的工作见旧文档）

本对话此前的工作没有沉淀在这里，先指向既有记录，后续从这里继续追加。

| 内容 | 位置 |
|---|---|
| r65：34 项审查修复（退出链路、状态机竞态、主题被抢、窗口居中…） | [SHARE 目录外的修复报告](../../../../share/FIX-REPORT-2026-11-28-r65.md) · [HANDOVER-r64](../HANDOVER-r64.md) |
| r64 全篇 Bug 审查报告（8 A / 16 B / 10 C） | `share/BUG-AUDIT-2026-11-28-r64.md` |
| 逐轮真机验证清单与结果 | [testplans/](../testplans/) |

### 当前待办（承接 STATUS.md 第五节）

1. r66 真机验证 —— 清单在 [testplans/r66.md](../testplans/r66.md)，
   重点是「在文件夹中显示」真机能否拉起文件管理器。
2. clean install 回归（D9）：覆盖安装掩盖了很多首装问题（权限弹窗、picker、db 初始化）。
3. 插件系统实测：JIT ACL 已到位，`WebAssembly` 可用，理论上能跑。
4. HLS/DASH 端到端：ffmpeg 已随包，还没有用扩展抓过真实分离流。

### 已知但未修的问题

| 现象 | 状态 |
|---|---|
| `plugin-http-client.test.ts:146`（HTTPS 安全代理隧道）失败 | 根因未定位，代码与上游逐字节一致，倾向环境限制 |
| `cubic-glass` 两条测试标 `skip` | 移植改了帧调度模型，断言基于旧模型；真机动画正常 |

> 这两条在 r65 报告里已如实标注为「待复核」，不要当成"已修"。

---

## 2026-12-01 · 一键日志导出脚本重写（借鉴 DSH / bilibili_hmos）

**现状**：原 `scripts/gather-logs.sh` 只能事后 dump + 逐个文件 `file recv`，缺三样关键能力：
① hilog 事后 dump 只有环形缓冲最后 ~10 秒，复现类问题等于没抓；② 0600 文件
（`host-ready.json`）没有应用身份兜底；③ 没有设备信息 / manifest / 打包，外发还要手工整理。

**做法**（参考 DSH `tools/gather-logs.sh` 与 bilibili_hmos `tools/gather-logs.sh`）：

- **`--start` / `--stop` 流式模式**：后台 `hdc shell hilog` 抓整段会话（`logs/.live/`），
  复现完再 `--stop` 打包 —— 主题切换、偶发卡顿这类必须用它。
- **数据根探测**：CUSTOM_SANDBOX 候选路径按"目录下真有 `boot-stage.json`/`node-output.log`"判定，
  不是"目录存在"（空壳 appdata 目录会误判，DSH 真机踩过）。
- **拉取原语**：先删旧文件 → `test -f` → `file recv` → `shell cat` → 校验内容不是设备端 shell 报错；
  失败细节写 `_hdc-errors.txt`；**不使用 `set -e`**，单文件失败不截断整段导出。
- **0600 兜底**：`hdc shell -b <bundle> cat` → `hdc file recv -b`。
- **脱敏**：`host-ready*.json` 的 token/cookie、`settings.json` 的 password 默认打成 `<redacted>`；
  原始值需显式 `--include-credentials`。
- **大文件**：`node-output.log` / diag 日志只取尾部（`NODE_TAIL` / `DIAG_TAIL`，默认 8 MiB）。
- **主题取证**：自动生成 `theme-trace.txt`（settings 外观值 + ability/arkts/hilog 里的 colorMode 行）。
- **其余**：hilog 全量 + 应用行过滤 + devecocli；托盘/通知/深链表；设备信息、进程表、`bm dump`、
  `manifest.txt`、主机侧构建标识；最后打 `tar.gz`。

**证据**：
- `node scripts/check-gather-logs.mjs` → **30 项全过**（`sh -n`、脱敏、假成功防护、尾部策略、
  HDC 显式尊重、沙箱探测、流式模式、`set -e` 纪律等）。
- 离线 mock hdc 回归（自建假 hdc + fixtures）：16 个文件拉取成功、`host-ready*`/`settings` 无明文
  凭据泄漏、`node-output.log` 按 `NODE_TAIL` 截尾、动态沙箱路径能选中、`--start/--stop` 流式日志
  正确落盘。mock 只在开发机上用，未入库。

**用法**：`sh scripts/gather-logs.sh`（事后）/ `--start` → 复现 → `--stop`（整段会话）。
文档已同步到 [TESTING.md](../TESTING.md) 与 [STATUS.md](../STATUS.md) 第七节。

---

## 2026-12-01 · 跟随系统颜色模式：代码走查（待真机日志定性）

**现象**：维护者反馈「跟随系统颜色模式还是有点问题」，但尚未给出具体表现（不跟随 / 反着变 /
启动闪一下 / 显式选择被覆盖）。

**当前链路**（r65 起）：
1. `EntryAbility.onCreate`：`setColorMode(NOT_SET)` + `publishSystemAppearance()`（读 `context.config.colorMode`）
   → AppStorage `motrix.systemColorMode`；
2. `onWindowStageCreate` → `loadContent` 回调里再 `setColorMode(NOT_SET)` 并注册
   `onSystemConfigurationUpdated`，300ms 后重新 publish；
3. `Index.buildPlatformScript()` 在 `aboutToAppear` 时把 colorMode **快照**进 document-start 注入脚本，
   `applyThemeClass()` 只在首帧用一次；
4. 运行期系统变色：`onSystemConfigurationUpdated.onColorModeUpdated` → `publishColorMode`
   → AppStorage 变化 → Index watcher → `__motrixSetPlatform({colorMode})` → 注入脚本 fire
   所有 `matchMedia('(prefers-color-scheme: …)')` 桩 → next-themes（theme='system'）自行改 class。

**走查得到的可疑点**（按可疑度排序，均需日志确认）：
1. `onSystemConfigurationUpdated.onColorModeUpdated` 是否真的会回调 —— 历史真机日志（r63 期）
   只有 `registered`，从没出现过回调行；而 r65 起 `onConfigurationUpdate` 被改成**完全忽略**
   colorMode。若该回调在本机不触发，运行期切系统色就完全不会跟随（r65 引入的行为回退）。
2. `aboutToAppear` 的注入快照早于 `loadContent` 回调里的 `setColorMode(NOT_SET)` 生效，
   首帧拿到的可能是 `onCreate` 早期读到的值；若为空/错误，首帧只能回退到 ArkWeb 的
   `prefers-color-scheme`（注释已注明本机不可靠）⇒ 启动闪错主题。
3. `publishColorMode` 只改 AppStorage，**没有**调用 `applyWindowBackground` ⇒ 运行期系统变色后
   原生窗口底色仍是旧主题（页面全屏时不易见，托盘面板/过渡帧可能露出来）。
4. `publishColorMode` 收到 `NOT_SET(-1)` 时只更新 code、保留旧 text ⇒ watcher 会用旧值再推一次，
   若设备在切换过程中先报 NOT_SET 且之后没有 DARK/LIGHT，就会卡在旧主题。

**下一步**：让维护者用新脚本 `--start` → 按固定步骤复现 → `--stop`，重点看 `theme-trace.txt` 里：
`onSystemConfigurationUpdated.onColorModeUpdated mode=?`、`publishSystemAppearance` 的 code、
`Index.aboutToAppear` 的 colorMode/code、`push platform ->` 的时机与值。
拿到日志前**不改代码**（避免在没定位的情况下碰主题链路）。
