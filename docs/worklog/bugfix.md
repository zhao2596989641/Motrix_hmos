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

---

## 2026-12-01 · r67：定位并修复「跟随系统颜色模式不跟随」

**现象**（维护者原话）：系统切换颜色模式后，软件内不跟着切换；必须在软件内把颜色模式
切换成别的再切换回「跟随系统」，才会变成正确的颜色。

**定位过程**（不用真机，jsdom 里复现）：

1. 用 `vendor/motrix/node_modules` 里的 jsdom + react + **项目实际安装的 next-themes 0.4.6**，
   把 Index.ets 的 document-start 注入脚本原样抽出来执行，再挂 `ThemeProvider defaultTheme="system" enableSystem`；
2. 模拟 ArkTS 运行期推送 `window.__motrixSetPlatform({colorMode:'light'})`：
   页面 class **仍是 dark**、`systemTheme` 仍是 dark —— 症状 1:1 复现；
3. 手动 `setTheme('dark')` → `setTheme('system')`：class 变 light —— 与维护者描述的
   "切走再切回才正确"完全一致；
4. 插桩发现：next-themes 调用的是**旧接口** `mql.addListener(A)`（单参数），
   而注入脚本把 `addListener` 别名成了 `addEventListener(type, fn)` ⇒
   `A` 落在 `type` 参数上、不等于 `'change'` ⇒ **监听器被静默丢弃**（`_listeners.length === 0`）。

**修法**：`Index.ets` 注入脚本里按各自签名分别实现
`addListener(fn)` / `removeListener(fn)` 和 `addEventListener('change', fn)`。
用户显式选浅/深色时仍不会被系统值覆盖（r65 A6 行为保留）。

**为什么现在才爆**：该别名从 r64 甚至更早就存在，但 r65 之前每次推送都会
`applyThemeClass()` 直接改 `<html class>`，把坏监听器掩盖了；r65 的 A6 修复删掉运行期
`applyThemeClass()` 后，matchMedia 事件链成为唯一通道，缺陷才变成用户可见。

**证据 / 回归**：
- 新增 `scripts/test-theme-injection.mjs`：抽取注入脚本 + 真实 next-themes，2 场景
  （system 跟随 / 显式深色不被覆盖）全绿。
- **负向验证**：把源码临时改回 `mql.addListener = mql.addEventListener;`，该测试必红
  （`FAIL 系统切到 light 后页面没跟随`）；恢复后全绿。说明测试确实能抓住此 bug。
- 顺手踩到并修复了一个测试环境坑：`react-dom` / `next-themes` 在**模块求值期**探测
  `window`，必须在 jsdom 建好、全局补齐之后再 require/import，否则会落到 SSR 分支假红；
  Node 26 自带实验性 `localStorage`，也要用 jsdom 的覆盖掉，否则"显式深色"场景假红。

**产物**：r67（`2.4.5.67` / `240500067`），待维护者真机验证：
① 系统切深/切浅，应用应**立即**跟随且双向都跟；② 显式选深色时系统切浅不应覆盖；
③ 冷启动主题正确；④ 不再需要"切走再切回"。

---

## 2026-12-01 · r68：三键配色跟随深浅色 + 托盘速度图配色对齐

**输入**：维护者用新脚本导出 r67 日志（`logs/export-20261201-183514/`，脚本工作正常：
全量 hilog 9MB、theme-trace 79KB、`_hdc-errors.txt` 里只有几个"文件本来就不存在"的条目）。

**从日志确认的事**（r67 颜色模式修复链路 OK）：
- 18:34:51 / 18:35:04 两次系统换色：`onConfigurationUpdate` → `onSystemConfigurationUpdated.onColorModeUpdated mode=1/0`
  → `push platform -> ... colorMode=light/dark` 都出现了 ⇒ ArkTS 推送链路正常、r67 的 jsdom 修复在真机上也该生效。
- 但同一时刻 `ability-diag.log` 里**没有** `immersive:` 行 —— 该行只在冷启动 `applyImmersiveWindow` 打一次。

**问题 1：右上角三键不跟随**
- 根因：`setDecorButtonStyle({colorMode})` 只在冷启动调，且浅色分支不调；运行期
  `publishColorMode` 只写 AppStorage（Web UI 会变），**从不重刷原生窗口底色/三键**
  ⇒ 切深色后三键停在深色（深底黑键看不见）。
- 修法：`ImmersiveWindow.apply()` 深浅都显式设；`publishColorMode()` 调
  `applyWindowBackground()`（底色+三键一起刷）；`onForeground()` 与托盘唤回窗口后
  按 `lastKnownColorModeCode` 再补刷一次（覆盖"藏托盘期间换色"）。
- SDK 语义已核对（`@ohos.window.d.ts` DecorButtonStyle.colorMode）：
  深色底传 `COLOR_MODE_DARK` → 三键变浅色；浅色底传 `COLOR_MODE_LIGHT` → 三键变深色。

**问题 2：托盘速度图配色**
- 主界面 token：`globals.css` 的 `--chart-1`（下载）/`--chart-2`（上传），
  深色档 hsl(193 83% 55%) / hsl(243 92% 72%)，浅色档 hsl(193 83% 50%) / hsl(243 96% 66%)。
- 托盘原来是 `#317AF7` / `#ED6F21`（蓝/橙），已改为逐档对齐：
  深 `#2DC2EB` / `#7C76F9`，浅 `#16BBE9` / `#5D55FC`；下载面积渐变与两枚色点同步。
- 新增 `scripts/check-tray-chart-colors.mjs`（4 项）：把 globals.css 的 HSL 换算成 hex
  与 TrayPanel 调色板比对，主界面 token 一改不同步就红。负向验证过（临时改回橙色 → 必红）。

**产物**：r68（`2.4.5.68` / `240500068`），`verify-hap` 全绿。
**待维护者真机验证**：① 深/浅两种主题下三键都清晰；② 藏托盘期间换色、唤回后三键正确；
③ 托盘面板折线为青蓝/蓝紫且与主界面一致；④ r67 的跟随系统回归。

---

## 2026-12-01 · r69：托盘点「打开文件位置」不再顺带弹主窗口

**现象**（维护者）：关掉主窗口只留托盘时，点托盘面板的「打开文件位置」图标，
主窗口会先弹出来，然后才打开文件夹。

**定位**（日志 + 代码，5 分钟）：
- 导出日志 `logs/export-20261201-211501/ability-diag.log` 里每次点击都成对出现
  `tray event: com.lyldeer.motrix.tray.open` → `main window shown`
  （21:13:45 / 21:14:04 / 21:14:10 / 21:14:17 / 21:14:21 / 21:14:45）；
- 代码里 `TrayPanel.openTaskLocation()` 成功分支调 `this.publishOpen()` —— 这个事件的语义
  是「把主窗口拉到前台」（`EntryAbility.setupTrayEvents` 收到就 `restoreMainWindow()`）。
  当初借它是为了"顺手收起面板"，实际变成"顺带开主窗口"。

**修法**：面板是浮层，收起只该结束**自己的扩展会话** ——
新增 `dismissPanel(context)` → `UIExtensionContext.terminateSelf()`（SDK：销毁本
UIExtensionAbility 并关闭其窗口，不触碰主窗口）；成功分支改调它。
「打开 Motrix」按钮保持原样（`publishOpen` 的语义本来就是这个）。

**回归门禁**：新增 `scripts/check-tray-behaviors.mjs`（6 项）：
`openTaskLocation` 不许出现 `publishOpen`、成功分支必须 `dismissPanel`、
`dismissPanel` 必须用 `terminateSelf`、`publishOpen` 仍保留。
做了负向验证（把成功分支改回 `publishOpen` → 必红；注释里出现关键字不会误报，已按行剔除注释）。

**顺带观察**：这次导出（21:15）是事后 dump，`hilog-app.txt` 只有 25 行、
没有 `MOTRIX-TRAYPANEL` 行—— hilog 环形缓冲已把操作时段冲掉了。
下次抓交互类问题建议 `--start` → 操作 → `--stop`（脚本用法已写在 TESTING.md）。

**产物**：r69（`2.4.5.69` / `240500069`），`verify-hap` 全绿，待真机验证。

---

## 2026-12-06 · 分析"闪退"日志（结论：这次不是崩溃）+ 补采集盲区

**输入**：`logs/export-20261206-225616/`（r69 包，设备 MateBook Pro S / OpenHarmony 7.0.0.130）。

### 结论：本次是**正常退出（exit 0）**，不是崩溃

判据（都在 `hilog-full.txt`，22:56:08.947）：

```
610 610 W C02C11/appspawn/APPSPAWN: com.lyldeer.motrix with pid 52855 exit with code:0
```

- 全量 hilog 里搜 `jscrash|cppcrash|appfreeze|Fault thread|Stacktrace|SIGSEGV|SIGABRT|SIGSYS|SIGILL|SIGBUS`
  → **零命中**（只有别的应用 com.huawei.hmos.browser 的 SIGSYS 噪音）；
- `PROCESS_KILL` 事件的 `msg` 是 `Kill Reason:app exit`（自己退的），不是 `APP_CRASH`；
- 22:56:08.894 有 `PREPARE_APP_TERMINATE` 被拒 ⇒ **曾发起过一次退出流程**；
- 退出后 22:56:11 立刻起来了新进程 55683（boot-stage ready 1398ms），
  22:56:25 又一次 onCreate —— 所以观感是"闪退又自己回来"，实际是"退出了 + 用户/系统又拉起"。

### 但有一条真实异常：退出链路把**整个应用**带走了

22:56:08.898 → 08.947 的因果链（hilog 原文）：

1. 托盘右键菜单弹出/关闭期间，AMS 记录了 `PREPARE_APP_TERMINATE` 权限被拒；
2. `sceneboard/WMSLife: Request scene container session destruction, name: BackGroundAbility/com.lyldeer.motrix/entry/0(persistentId:675)`；
3. `52855 ... MOTRIX-BGABILITY: background ability onDestroy`；
4. `AppMS: PROCESS_KILL pid=52855 ... Kill Reason:app exit`；
5. `appspawn: com.lyldeer.motrix with pid 52855 exit with code:0`。

**这是单进程模型**（`killId=4`，只杀了 52855 一个进程）：`module.json5` 没有给任何 Ability/Extension 声明
独立的 `process`，所以主窗口、`BackGroundAbility`（托盘挂靠）、`TrayStatusBarAbility`（托盘面板）
**都在同一个进程里**。后台 Ability 一被销毁，整个进程连同端侧 Node 一起没了。

### 顺带纠正一处此前的说法

`entry/src/main/ets/entryability/EntryAbility.ets` 的注释里写过"注册了 windowStageClose 后
`onPrepareToTerminate` 不再被调用"，本轮日志显示**它确实被调用了**
（22:56:08.894 的 `PREPARE_APP_TERMINATE` 检查就是它），只是被 AMS 拒了。

### 本轮做的事：把崩溃取证补进日志脚本（r70）

这次能下"不是崩溃"的结论，全靠自己在 hilog 里翻；脚本本身**没有任何崩溃采集**。已补：

- 采集 `/data/log/faultlog/{faultlogger,temp}` 下**名字含本包名**的条目
  （JSCrash / CppCrash / AppFreeze 的真堆栈在那边，hilog 里没有）；
- 新增 `crash-trace.txt`：① appspawn 退出记录（**exit code 是关键**）② PROCESS_KILL/PROCESS_CRASH
  ③ 崩溃关键字 ④ PREPARE_APP_TERMINATE 检查；
- 仍然只采本应用，避免把整机其他应用的崩溃拉回来；
- 门禁扩到 33 项（新增 3 项：faultlog 采集 / 只取本包 / crash-trace 生成），并做了 mock 回归：
  造了 JSCrash 文件 + exit code 0 的 hilog，验证能正确导出、且**没有**误采别的应用。

### 待维护者确认（决定要不要修）

1. **退出的触发点**：是不是在托盘右键菜单（系统自带"退出"）点的？
2. 崩溃的场景：是在做**哪个操作**时"闪退"的？（托盘面板？打开文件位置？切换主题？）

若确实是从托盘右键"退出"触发的正常退出，那属于预期行为（只是观感像闪退）；
若不是用户主动退出，那"后台 Ability 被销毁 → 整进程被杀"就是真 bug，
需要把 `BackGroundAbility`/`TrayStatusBarAbility` 拆到独立进程（`"process"` 字段）。

---

## 2026-12-07 · r71：定位「后端没加载完就关窗 → 直接退出」的 SIGABRT

**维护者复现步骤**：应用刚起来、后端还没完全就绪时点关闭按钮
（本意是"收进托盘继续下载"），结果应用整个退掉了。

### 日志证据（`logs/export-20261206-231507/`）

这次抓到的是**真崩溃**，不是正常退出（纠正我在 r70 的判断）：

```
23:14:22.897 14537 15144 F C02C11/com.lyldeer.motrix/APPSPAWN:
  [appspawn_server.c:72]Unexpected call: exit(0)
23:14:22.898 14537 15144 I DfxSignalHandler: signo(6), si_code(-6),
  pid(14537), processName(com.lyldeer.motrix), threadName(MainThread)
23:14:23.157 AppMS: PROCESS_KILL pid=14537 ... reason=Cpp Crash
23:14:23.199 appspawn: com.lyldeer.motrix with pid 14537 exit with signal:6
```

- **SIGABRT 的直接成因**：有人调了 libc `exit()`。鸿蒙 appspawn 只允许 `_exit()`，
  遇到 `exit()` 就 `abort()`（`Unexpected call: exit(0)`）⇒ 进程被 SIGABRT 打死。
- **为什么 JS 层的 exit 拦截没生效**：没生成 `host-failed.json`、`node-output.log` 里
  也没有 `process.exit(…) 被拦截`，说明**不是** `process.exit()` 走的（那是 JS 层，
  会被 main.mjs 覆盖）。是原生 libc `exit()` —— 覆盖不到。
- **进程模型纠正（r70 说错了）**：`BackGroundAbility` / `statusBarView` 是
  **独立进程**（日志里是 `com.lyldeer.motrix:entry:BackGroundAbility:9`、
  `m.lyldeer.motrix:statusBarView`），不是单进程。r70 那句"单进程模型"结论作废。

### 已确认并修复的 bug：残留 `host-stop-request` 会杀死下一次启动

上一实例 55683 的时间线：

```
23:14:13.851  MOTRIX-ABILITY: stop request written        ← 写入 <filesDir>/host-stop-request
23:14:13.941  appspawn: pid 55683 exit with code:0         ← 90ms 后就退了
```

host 的 `stopTimer` 轮询间隔是 **1500ms**，而清理该文件的 `fs.unlinkSync(stopPath)`
**只在"读到文件之后"才执行** ⇒ 这个实例活得太短，根本没轮到 tick，
**文件就留在盘上**。下一个实例起来后 `stopTimer` 第一次 tick 会读到"上一轮的停止请求"，
执行 `exitAllowed = true; realExit(0)` 把新进程送走。

**修法**（`scripts/host/main.mjs`）：启动最早期（`host-failed.json` 清理旁边）
主动删掉残留的 `host-stop-request`，并打一条日志。
语义上这个文件只对"当前这一次运行"有意义，跨进程无效。

**门禁**：`scripts/check-stale-stop-cleanup.mjs`（4 项：存在清理、在 stopTimer 之前、
包 try/catch、有日志）。做了负向验证（抽掉清理 → 必红）。

### 采集器的自我修正（我 r70 引入的 bug）

r70 的 faultlog 采集按 `*com.lyldeer.motrix*` 过滤文件名，
但 OHOS 的**真实命名是 `cppcrash-<pid>-<ts>.json`**（不含包名）⇒ 全被滤掉，
所以上一次导出里一条 faultlog 都没有（这次也是靠 hilog 反推的）。

已修（`scripts/gather-logs.sh`）：
- 名字带包名 → 直接收；
- 否则按 `<类型>-<pid>-` 取 pid，再验证 `/proc/<pid>` 已消失或在 hilog 里见过 → 收；
- 另出 `faultlog-manifest.txt`（列出目录内容，能区分"没崩过"和"读不到目录"）；
- `crash-trace.txt` 新增「## 0) 结论速览」：直接点出 `Unexpected call: exit(` /
  CppCrash / `signal:6`，并说明"绕过 JS 层所以没有 host-failed.json"。

### 诚实交代：仍未百分之百锁定 exit() 的调用者

SIGABRT 的**机制**已经确定（libc `exit()` → appspawn abort），残留 stop 文件这条
**已被证实会导致同样的现象**并已修复；但 23:14:22.897 那一次崩溃，
按时间线（stopTimer 首 tick 应在 23.922，崩溃在 22.897）**早于**可能读到旧文件的时间点，
所以那一次还可能有另一个 `exit()` 调用点。
下一版装了 r71 若仍复现，`crash-trace.txt` 的「结论速览」＋真正的 faultlog 堆栈
（现在能采到了）会直接给出调用栈。

### 产物

r71（`2.4.5.71` / `240500071`），待真机验证：
① 后端未就绪时点关闭 → 应正常收进托盘、不退出；
② 反复"关闭→托盘唤回"若干次稳定；
③ 若仍退出，按上文抓 `--start/--stop` 日志（现在会带 faultlog 堆栈）。

---

## 2026-12-07 · 核验上游 v2.5.2 同步方案（未改实现代码）

**任务**：上游对话写了 `docs/HANDOVER-UPSTREAM-v2.5.2.md`，要我按代码和 API 实际验证后回执。

**核验产出**：**[docs/VERIFY-UPSTREAM-v2.5.2.md](../VERIFY-UPSTREAM-v2.5.2.md)**

### 三个阻塞项：全部通过 ✅

用**项目自己的 libnode**（`scripts/dev-local-repro.sh --shell`，dlopen 的就是应用内嵌的
`libnode.so.137`）跑真实探针，不是宿主 brew node：

| 项 | 结果 |
|---|---|
| 21301 / 26701 bind | ✅ IPv4 通配 + 双栈通配都 OK，无 EACCES/EADDRINUSE |
| `networkInterfaces()` | ✅ 正常返回（lo + wlan0），TUN 类接口本次没有（环境差异，非能力缺失） |
| 设置迁移幂等性 | ✅ `migrate()` 开头 `version === CURRENT` 直接返回 ⇒ 天然幂等；现有 46 条测试全绿 |

### 抓出 2 个必须修正的错误 🔴

**E1（必修）**：§2.1 gzip 改动**漏了 2 个测试文件**——
`aria2-config-builder.test.ts:1051` 和 `aria2-adapter.test.ts:394` 都写死了 `true`。
"3 处"应为"**5 处（3 源码 + 2 测试）**"，不改必红。

**E2（必修）**：§5.2 minimatch 版本**写错了**——交接说 `11.0.8`，
`pnpm-lock.yaml` 实际是 **`11.0.5`**；且 `node_modules` 里有 **5 个 minimatch 副本**
（顶层解析到 3.1.5），不能靠一次 `pnpm update` 解决。建议先 `pnpm why`。

### 2 条建议调整 🟡

**E3**：迁移测试加 2 条幂等用例（跑两遍 deepEqual），约 10 行，比静态推演更有说服力。

**E4**：`canonicalize-save-dir`（§3.4）**建议跳过**。
实测 `Download/com.lyldeer.motrix` 及其父目录**都不是符号链接**（`readlink` 为空），
这项是防御性改动、不是修已知 bug，能省 1 轮接线。

### 3 条补充说明

**E5**：`aria2-legacy-http.ts:28` 里 `http-accept-gzip` **本来就是 `false`**，改 §2.1 时别弄反。

**E6（重要）**：§3.1 说"上游改 1–274 行、我们的补丁在 290–410 行，区域基本错开"——
**这个判断偏乐观**。实测我们的补丁**从第 26 行就开始了**：
- 26–27：`PROBE_TIMEOUT_MS = 8000`（探针超时）
- 143–150：`probe()` 的缓存复用（"重启卡 probe"修复）
- 290+：`gracefulStop` 兜底

而上游的**探针重试**（`probeRetryDelaysMs` / `Aria2ProbeError`）改的正是 1–274 行区域
⇒ **前半段就正面重叠**，不是"基本错开"。合并难度应从"中"提到"**中高**"，必须逐 hunk 手打。
（好消息：我们加的是超时参数、上游加的是重试，语义可共存。）

**E7**：§7 版本号算术**是对的**。我一开始误判成"可能回退"，复核后确认
`250500070 > 240500071`（`2505` 比 `2405` 大 1000 万），单调性没问题。

### 顺带修正交接里的行号偏差

`server/index.ts` 的两处 r65 补丁：路径守卫在 **1273 行**（交接写 1259）、
通知桥在 **1334 行**（交接写 1330）；另有 164、224 两处 import 也带标记。

### 结论

**方案整体可施工，四批划分合理**，建议把 B1 再拆细（B1a 纯逻辑 → B1b 磁力最危险 → B1c 引擎），
第一轮先做 B1a（3 项纯逻辑、零接线、可单测覆盖）。

**未改任何实现代码。** 原计划"等上游对话确认"，但维护者不传话 ⇒ 三个待确认项已自行定论（见下）。

### 补充：三个待确认事项已自行定论（维护者不传话）

维护者明确"不负责传话"，所以我把原第八节的三问直接定了，并写进
[VERIFY-UPSTREAM-v2.5.2.md](../VERIFY-UPSTREAM-v2.5.2.md) 第八节：

1. **`canonicalize-save-dir` → 跳过**。实测下载目录及父目录都不是符号链接
   （`readlink` 为空），属防御性改动不是修 bug。从 B2 移除。
2. **minimatch → 跟着 `@fastify/static` 升，不单独处理**。查清了整条链：
   `minimatch@11` 只来自 `@fastify/static → glob@14`；其余 6 条链
   （`@electron/asar`/`dir-compare`/`filelist`/`ts-morph`/`app-builder-lib`/`glob@7`）
   **全是 Electron 构建期依赖，不进端侧包**。而且 `app.ts` 里 `wildcard: false`
   ⇒ `@fastify/static` 的 `glob()` **运行期永不调用** ⇒ 当前暴露面为 0。
   B4 升 `@fastify/static` 到 ^11 会连带解决，不给它单开一轮。
3. **B1a 由 bug 修复对话做**。三项纯逻辑/零接线/可单测，与我这条线性质一致；
   上游对话接下来要做冲突合并（`server/index.ts`、`aria2-process-manager.ts`），
   不该被纯逻辑项打断。

---

## 2026-12-23 · r74：托盘图标颜色鸿蒙适配（外观弹窗缺「托盘图标」设置项）

**维护者反馈**：设置卡片「外观」写着「主题、语言、托盘图标」，点进去却没有托盘图标设置项，
问是不是以前屏蔽了。

### 结论：不是移植屏蔽，是上游按平台渲染

- 卡片文案来自上游 `settings.cards.appearance.desc`（zh-CN 是「主题、语言、托盘图标」）。
- 弹窗里 `trayIconColor` 行是 `{isLinux && ...}`，`isLinux = transport.platform === 'linux'`；
  鸿蒙壳用 `HttpWsTransport`，`platform` **恒为 `'web'`**，所以 mac/win/linux 分支全不进。
- `trayIconColor` 在上游只被 Electron 主进程 `tray.ts` 消费，我们的托盘是 ArkTS `SystemTray.ets`
  （r54 固定白/黑 SVG 自动适配），即使显示出来也是空转。
- 两个文件 git 历史只有首个快照提交 `68456b6`，没有后续移植补丁；也不在 `UPSTREAM-PATCHES`。

### 适配方案（r74）

HarmonyOS `statusBarManager.StatusBarIcon` 只有 `white`（深色背景）/`black`（浅色背景）两张图，
**没有直接设颜色的接口**。用同一张单色图填两个字段来强制颜色：

| 设置值 | white 字段 | black 字段 | 效果 |
|---|---|---|---|
| `auto`（跟随系统） | 白图 | 黑图 | 系统自动挑（原 r54 行为） |
| `light`（浅色图标/深色面板） | 白图 | 白图 | 强制始终浅色 |
| `dark`（深色图标/浅色面板） | 黑图 | 黑图 | 强制始终深色 |

三层改动：

1. **渲染层** `appearance-dialog.tsx`：`isHarmonyShell()` 为真时显示「系统托盘」分组 +
   「托盘图标颜色」下拉；鸿蒙上 auto 文案改用 `themeAuto`（「跟随系统」——实际跟随系统面板，
   不是应用主题）；桌面平台逻辑不变。
2. **宿主** `scripts/host/main.mjs`：按 mtime 缓存读 `<dataDir>/settings.json` 的
   `app.trayIconColor`，写进每秒的 `tray-state.json`（字段 `trayIconColor`）。
3. **ArkTS** `TrayBridge.ets` 增 `TraySnapshot.trayIconColor`；`SystemTray.ets` 冷启动先读快照
   颜色建图标，之后每秒轮询、**只在值变化且图标已挂上时**调
   `statusBarManager.updateStatusBarIcon()`（系统有限频 1010710003），`remove()` 停轮询。

### 验证

- 前端 `appearance-dialog.test.tsx` **32/32 通过**（新增鸿蒙壳用例：`platform='web'` +
  `__MOTRIX_PLATFORM__` ⇒ 出现下拉、标题 `System tray`、auto 文案 `System`，保存发 `trayIconColor`）。
- 新门禁 `scripts/check-tray-icon-color.mjs` **30 项通过**（静态 + 宿主 `readTrayIconColor()` 真函数行为；做了负向验证：删掉
  `updateStatusBarIcon` 调用后必红）。
- 宿主 `readTrayIconColor()` 行为已并入该门禁（6 个用例：缺文件→auto、light、dark（mtime 变化）、
  非法值 `white`→auto、再变回 light、settings.json 消失沿用上次缓存）。
- 既有门禁全部通过：`check-tray-behaviors` 6、`check-tray-chart-colors`、`check-stale-stop-cleanup` 4、
  `check-gather-logs` 33、`test-theme-injection` 2。
- 重新构建 renderer-web（`app-root-D2ORoYxP.js` / `index-DItG5i8r.js`）后重出 HAP；HAP 语义核验：
  renderer 含 `themeAuto`/`systemTray` 分支、`main.mjs` 含 `readTrayIconColor`、
  `modules.abc` 含 `trayIconColor`/`updateStatusBarIcon`；`verify-hap` 全绿。
- 产物：`Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.74-debug-signed-r74.hap`
  · 196,567,087 B · MD5 `e5d55c284a2d585f9498725b34ac57a0`。

### 构建踩坑（下次注意）

- 只改 vendor 源码不够：`build-hap.sh` 直接拷 `vendor/motrix/dist`（gitignore），必须先重建
  renderer-web（`node --require scripts/fakeplat.cjs node_modules/vite/bin/vite.js build
  --config vite.renderer.web.config.ts`），否则 HAP 里还是旧渲染层（第一次构建就踩到：hash 没变）。
- 第二次构建前 `build/`（含 `build/bin`、`build/native`）整个不见了（原因未确认），
  从 `entry/libs/arm64-v8a/` 恢复 aria2c/ffmpeg/finalize-fs、用本地 node-headers 重编
  better-sqlite3 后才成功。

### 待真机验证

按 [testplans/r74.md](../testplans/r74.md)：① 外观里看到「系统托盘」+「托盘图标颜色」；
② 浅色/深色切换 1–2 秒生效（变白/变黑）；③ 跟随系统恢复自动；④ 冷启动保留；
⑤ 托盘/面板/关窗收托盘/Dock 回归；⑥ 普通浏览器打开 Web UI 不显示该行。

**未验证点**：`updateStatusBarIcon` 是否接受把同一个 PixelMap 填进 `white`/`black` 两个字段来强制颜色；
若某个系统版本不接受/仍自动挑图，改为分别创建两份 PixelMap（日志里会有 `updateStatusBarIcon failed` 或仍不变色）。

---

## 2026-12-23 · r75：托盘图标「彩色图标」选项（更正 r74 的"只能单色"误判）

**维护者指出**：鸿蒙可以用彩色的（只是要自己设置）；Clash 鸿蒙版开启后托盘能直接变色，
让我们查 MCP 和 `clash_verge_ohos` 项目。

### 查证结果

- MCP `statusbar-extension-manager` / `statusbar-extension-guide`：
  `StatusBarIcon.white/black` 分别用于深/浅背景展示（文档写"**建议**纯白/纯黑"），支持
  PNG/SVG 等格式。系统只是按背景二选一，**不会把图强制反色**。
- 本机参考项目 `/storage/Users/currentUser/Documents/codes/clash_verge_ohos`：
  `codes/ClashVerge_OHOS/entry/src/main/ets/core/TrayIcon.ets`
  - TUN 开启且没有自定义图时：把 `icons/tray_tun_gradient.png` 读两次分别填
    `white`/`black` ⇒ 状态栏直接显示紫粉渐变猫（彩色）；
  - 自定义图标路径：`{ white: pixel, black: pixel }`（同一 PixelMap 对象）也正常。
- 上游 Motrix 自带彩色托盘图：`extra/tray/mo-tray-colorful-normal.png`（及 `-active.png`），
  Windows 托盘就用它（`tray-icon.ts` 的 Windows provider），512×512 RGBA。
- 结论：r74 说"鸿蒙只有白/黑两张图"只对了"两个槽位"，**"只能单色"是错的**——槽位里可以放彩色图。
  已在 CHANGELOG r74 条里补了更正说明。

### r75 改动

- 渲染层 `appearance-dialog.tsx`：鸿蒙壳的「托盘图标颜色」多一项「彩色图标」（`colorful`）；
  桌面平台不显示；26 个语言文件加 `settings.appearance.trayIconColorColorful`。
- 资源：`entry/src/main/resources/rawfile/tray_colorful.png` ← 上游
  `extra/tray/mo-tray-colorful-normal.png`（上游 Windows 同款彩色图标）。
- ArkTS `SystemTray.ets`：`color === 'colorful'` 时 `loadRawImage('tray_colorful.png')`，
  white/black 两个字段都填它；读不到回退单色（auto）。`loadRawSvg` 改名 `loadRawImage`
  （同一实现也读 PNG）。
- 宿主 `scripts/host/main.mjs`：`tray-state.json` 的 `trayIconColor` 白名单加 `colorful`。
- `trayIconColorSchema` 枚举加 `colorful`；Electron Linux provider 也补了 colorful 分支
  （用上游彩色图 `mo-tray-colorful-{normal,active}.png`），避免该值落到桌面端语义不明。

### 验证

- 测试：`appearance-dialog.test.tsx` / `app-settings.test.ts` / `tray-icon.test.ts` /
  `settings-form-schemas.test.ts` **4 文件 128 passed**；`check:i18n` 26 locales / 2842 keys passed。
- 门禁 `scripts/check-tray-icon-color.mjs` 扩到 **38 项**通过（新增 colorful 选项/资源/schema/
  Linux provider/ArkTS 分支/宿主行为等）。
- 重建 dist：**renderer + server + worker 三段都重建**。
  ⚠️ 本轮改了 shared schema，**server 必须重建**——设置保存走服务端 zod 校验，
  不重建 server dist 会把 `colorful` 打回 `auto`。
- HAP 语义核验（zip 内直接查）：
  - `resources/rawfile/tray_colorful.png` 在包里；
  - renderer `app-root-C6AHmJxa.js` 含 `trayIconColorColorful` / `value:colorful`；
  - server bundle 含 `auto,light,dark,colorful`；
  - `ets/modules.abc` 含 `colorful` / `tray_colorful.png` / `updateStatusBarIcon`。
- `verify-hap` 全绿。产物：
  `Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.75-debug-signed-r75.hap`
  · 196,681,004 B · MD5 `bb0b002aa8834af154938d52cad353a3`。
- 真机验收：[testplans/r75.md](../testplans/r75.md)。

### 待真机确认

- 彩色图在 24vp 状态栏的观感（直接用的上游 512×512 PNG；若偏大或报 1010710001 就缩小）。
- `updateStatusBarIcon` 用同一 PixelMap 填 white/black 是否被系统接受（Clash 自定义图路径这样做，
  预期没问题；不行就改成读两次分别建 PixelMap）。

---

## 2026-12-23 · r76：托盘颜色语义对齐上游 + 新增鸿蒙「左键单击托盘图标」设置

**维护者要求**：① 核对托盘图标颜色模式是否与上游一致，不一致就改；② 上游没有托盘左键
单击设置项的话就自己做一个（左键打开面板 / 直接打开软件），放在外观弹窗系统托盘下面，
可参考 Clash 和 MCP。

### 一、颜色模式核对：r76 前并不一致

上游 `vendor/motrix/src/main/platform/native-theme-sync.ts` 把 `app.theme` 写进
`nativeTheme.themeSource`，`tray-icon.ts` 的 Linux provider 在 `auto` 时读
`nativeTheme.shouldUseDarkColors` ⇒ **auto 跟随应用主题**（深色主题 → 白图，浅色主题 → 黑图）。
文案是 `trayIconColorAuto`（「跟随应用主题」）。`light`=浅色图标（深色面板）、`dark`=深色图标
（浅色面板）与我们 r74 的 white/black 填槽一致。

我们 r74/re75 的 `auto` 做成了"系统按面板/壁纸明暗自动挑"（white+black 各一张），文案用
`themeAuto`「跟随系统」——与原意不同。r76 对齐：

- 宿主 `scripts/host/main.mjs`：原 `readTrayIconColor()` 重构为 `readTraySettings()`，
  按 mtime 缓存读 `app.trayIconColor` / `app.theme` / `app.trayClickAction` 三个字段，
  随 `tray-state.json` 每秒下发（字段 `trayIconColor`、`appTheme`、`trayClickAction`）。
- `TrayBridge.TraySnapshot` 加 `appTheme?: string`（及 `trayClickAction`）。
- `SystemTray.resolveIconColor(snapshot)`：非 auto 直接返回（含 colorful）；auto 时
  `appTheme=dark → ICON_COLOR_LIGHT`（白图强制）、`light → ICON_COLOR_DARK`（黑图强制）、
  `system → 读 AppStorage 'motrix.systemColorMode'`（dark→白图，否则黑图）。
  与上游 `nativeTheme.shouldUseDarkColors` 等价（app.theme=system 时它也是跟系统）。
- 渲染层 auto 文案恢复 `trayIconColorAuto`，删掉 isHarmony 的 themeAuto 条件。
- `colorful`（r75）保留为鸿蒙扩展第 4 项（上游没有，上游 Windows 是默认彩色无开关）。

### 二、上游没有托盘左键单击设置 ⇒ 自建（鸿蒙专属）

核对上游：只有 `tray.ts` 的 `tray.on('click')`——非 macOS `toggleMainWindow()`，macOS
`popUpContextMenu()`；`docs/release-notes/2.0.0-beta.23.zh-CN.md` 也写"Linux 单击托盘现在会切换
主窗口"。**没有设置项**。

新增 `app.trayClickAction`：`panel`（默认，打开托盘面板，保持 r32 起行为）| `window`（直接
打开 Motrix 主窗口）。

- schema：新文件 `vendor/motrix/src/shared/schemas/tray-click-action.ts`（zod enum + 默认
  panel），接进 `app-settings.ts`、`types/settings.ts`（`MotrixAppSettings.trayClickAction`）、
  `appearanceFormSchema`、`AppearanceFields`/DEFAULTS/hydrate。
- 渲染层 `appearance-dialog.tsx`：在「系统托盘」分组内、trayIconColor 行下面加
  `{isHarmony && <FormField name="trayClickAction">}`（下拉：打开托盘面板 / 直接打开 Motrix），
  只有鸿蒙壳显示。26 个语言文件补 `trayClickAction*` 4 个键。
- 机制（MCP `@hms.pcService.statusBarManager.d.ts` `QuickOperation.abilityName` 文档：
  "If an empty string is passed, the click service can be processed by listening for the
  statusBarIconClick events"），与 Clash `TrayIcon.ets` 的 `tray_event=tray_menu|main_window`
  同一做法：
  - `SystemTray.buildQuickOperation()`：window 模式 `abilityName:''` + `height:1`；
    panel 模式 `abilityName:'TrayStatusBarAbility'` + `PANEL_HEIGHT`；
  - `add()` 从快照读 `trayClickAction` 决定 quickOperation（冷启动首次即生效）；
  - `registerListeners(handleMenuCode, handleIconClick = null)`：`statusBarIconClick` 在
    window 模式调 `handleIconClick()`（panel 模式仍只记日志，面板由系统弹）；
  - EntryAbility 传 `() => this.onTrayIconClick()` → `restoreMainWindow()`；
  - 运行期切换：`refreshIconColor()` 每秒比对快照，发现 clickAction 变化调
    `reapplyForClickAction()`：`removeFromStatusBar` → `added=false` → `bgHeld=false`（重挂后台
    Ability）→ `add()` 重挂；`quickOperation` 不能原地更新（Clash 结论）。重挂失败
    `refreshIconColor` 里 `!added` 分支下一秒自动再试；不调 `remove()`（避免 unregisterListeners）。
  - icon 颜色自动解析也会跟着 `appTheme`/系统深浅变化（appTheme=system 时）。

### 三、验证

- 前端测试：`appearance-dialog.test.tsx`(33) / `app-settings.test.ts`(27) /
  `settings-form-schemas.test.ts`(54) / `tray-icon.test.ts`(17) = **131 passed**
  （新增：鸿蒙壳「左键单击托盘图标」下拉 + 保存 `trayClickAction:'window'`；桌面不显示该行；
  auto 文案断言改为 `Follow app theme`；schema 默认/非法值）。
- `check:i18n`：26 locales / 2846 keys passed。
- 门禁：`scripts/check-tray-icon-color.mjs` 重写为 r74–r76 版 **43 项**（auto 按 appTheme 解析、
  readTraySettings 真函数 6 组行为）；新增 `scripts/check-tray-click-action.mjs` **29 项**；
  check-tray-behaviors 6、check-tray-chart-colors、check-stale-stop-cleanup 4、check-gather-logs 33、
  test-theme-injection 2 全绿。
- 重建 dist：renderer + server + worker 三段（shared schema 改了，server 必须重建）；
  renderer 产物 `app-root-0zKkLs65.js`。
- r76 HAP 语义核验：renderer 含 `trayClickActionPanel`、`trayIconColorAuto` 且无 themeAuto 条件；
  server 含 `trayClickAction`；`modules.abc` 含 `trayClickAction` / `buildQuickOperation` /
  `onTrayIconClick` / `reapplyForClickAction` / `motrix.systemColorMode`；`main.mjs` 含
  `readTraySettings()` 与 `...readTraySettings()` 展开。`verify-hap` 全绿。
- 产物：`Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.76-debug-signed-r76.hap`
  · 196,690,970 B · MD5 `74a6f43b556a3e5eb784a3b945fe7a86`。
- 真机验收：[testplans/r76.md](../testplans/r76.md)。

### 待真机确认

- `quickOperation.abilityName=''` 在本机 API 26 是否确实触发 `statusBarIconClick`（文档 12+，
  Clash 同款做法）。
- `removeFromStatusBar`+`addToStatusBar` 重挂后原有 `statusBarIconClick`/`rightMenuClick`
  监听是否继续有效（Clash 重装后会重新注册监听；我们保留监听。若失效下一步补 re-register）。
- 重挂瞬间可能闪一下图标（1s 轮询内完成）。

---

## 2026-12-23 · r77：修 r76 的托盘左键切换 bug（1010710004：无前台窗口不能删状态栏图标）

**维护者复现（r76）**：
1. 冷启动没开过面板 → 设「打开软件」正常 → 再切回「打开面板」→ 点击**没反应**；
2. 冷启动开过面板 → 切「打开软件」→ 点击**仍弹面板**。

**日志**（`/storage/Users/currentUser/Documents/codes/Motrix/logs/`：
`This PC-1798002674-hilog.txt` 主窗口 + 3 个 `statusBarView` 托盘面板日志）：

```
13:10:42.992 MOTRIX-TRAY  tray click action changed -> window; re-adding icon
13:10:44.640 MOTRIX-TRAY  tray icon clicked -> open main window          ← 工作
13:10:48.842 MOTRIX-ABILITY close -> hide ability to tray                ← 窗口隐藏
13:10:49.003 MOTRIX-TRAY  tray click action changed -> panel; re-adding icon
13:10:49.020 JsStatusbarManager E sendMessageRequest failed, code: 1010710004,
                           message: The icon cannot be deleted when no window is in the foreground
13:10:49.018 MOTRIX-TRAY  tray icon added color=dark / re-added panel -> true（其实没换成）
13:10:50.761+             tray icon clicked (panel handled by system) × N，面板不弹
```

**根因**：`removeFromStatusBar` 在没有前台窗口时报 **1010710004**
（d.ts：`The icon cannot be deleted when no window is in the foreground`）。
保存设置后 1–2 秒轮询才检测到变化，用户此时已把窗口收进托盘 ⇒ remove 被拒。r76 没判断失败：
先把 `this.clickAction` 改成新值、照旧 `add()`（重复 add 被系统忽略 "Repeated adding is invalid"，
我们的日志却照打成功）⇒ 本地状态与系统 quickOperation 错位：
① 本地 panel / 系统 window ⇒ 点击走 `statusBarIconClick`，本地按 panel 只记日志 ⇒ 没反应；
② 本地 window / 系统 panel ⇒ 点击仍弹面板。

**r77 修法（只动 ArkTS，schema/renderer/host 不变）**：

1. `SystemTray.reapplyForClickAction()`：先 `removeFromStatusBar`，**成功后才** `this.clickAction = action`
   并 `add()`；catch 里 `iconColorUpdating=false` 直接 return，不改 clickAction、不 add ⇒ 本地永远
   等于系统真实状态（图标保持旧模式，点击按旧模式工作，不会"没反应"）。
2. `appForeground` 门控：`refreshIconColor()` 发现 `trayClickAction` 变化时只有
   `this.appForeground` 才尝试重挂，否则留待；`EntryAbility` 在 `onForeground` / `onBackground` /
   `restoreMainWindow` 成功（showWindow 与 fallback restore 两处）/ `hideMainWindowToTray` 成功
   （hideAbility 与 fallback minimize 两处）调 `tray.setAppForeground()`；回前台时
   `tryApplyPendingClickAction()` 立刻补做。
3. 兜底自愈：`TrayPanel.refresh()` 读到快照 `trayClickAction === 'window'` 时（系统仍按旧 panel
   quickOperation 弹了面板）→ `publishOpen()` + `dismissPanel()`，一次（`selfClosingForWindow` 防重）。
   window→panel 方向没有面板可自愈：点击按旧 window 唤回主窗 → 回前台 → pending 立刻应用成 panel。
4. `holdBackgroundAbility`：`16000068 The ability is already running` 视为已挂靠，`bgHeld = true`
   （重挂后再 startAbility 必然撞上），不再每轮 W 日志。
5. 失败日志：`removeFromStatusBar for click action failed: %{public}d %{public}s; keep old mode, retry when foreground`。

**验证**：
- 门禁 `scripts/check-tray-click-action.mjs` 扩到 **40 项**（r77 12 项：appForeground 门控、remove
  失败保持旧状态、成功才改 clickAction、tryApplyPendingClickAction、EntryAbility 四个通知点、
  16000068 容忍、TrayPanel 自愈）。其余门禁全绿（icon-color 43 / behaviors 6 / chart-colors /
  stale-stop 4 / gather-logs 33 / theme-injection 2）。
- r77 HAP 语义核验：modules.abc 含 `appForeground` / `setAppForeground` /
  `tryApplyPendingClickAction` / `retry when foreground` / `background ability already running` /
  `selfClosingForWindow` / `self-close for window mode failed`。`verify-hap` 全绿。
- 产物：`Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.77-debug-signed-r77.hap`
  · 196,694,758 B · MD5 `f85c0596fe15f9dc9a5508557c43685a`。
- 真机验收：[testplans/r77.md](../testplans/r77.md)。

**其他观察（未动）**：
- 系统 `JsStatusbarManager` 每次 `addToStatusBar` 都打 `The size of the pixelmap exceeds the limit.`
  与 `getCurrentInstanceKey ... Multi-instance is not supported`（r76 冷启动首次 add 也有），但图标
  显示/点击正常、r54 以来一直如此；与本次 bug 无因果，先记录。
- `statusBarView` 扩展日志只有 `tray panel extension onCreate/onDestroy`（各 1 行），没有错误。

---

## 2026-12-23 · r78：托盘图标颜色模式恢复 r75「跟随白黑彩」

**维护者要求**：r76 把 auto 改成上游的"跟随应用主题"语义；「还是改回之前的跟随白黑彩吧」。

**改动**（仅撤销 r76 的颜色语义部分，保留 r76 左键单击设置与 r77 修复）：

- 渲染层 `appearance-dialog.tsx`：`auto` 文案恢复 `isHarmony ? themeAuto : trayIconColorAuto`
  （鸿蒙「跟随系统」/ 桌面「跟随应用主题」）。
- 宿主 `scripts/host/main.mjs`：`readTraySettings()` 去掉 `app.theme` 读取；快照缓存/下发
  字段去掉 `appTheme`（只留 `trayIconColor` + `trayClickAction`）。
- `TrayBridge.ets`：`TraySnapshot` 去掉 `appTheme`；注释更新为 r78 语义。
- `SystemTray.ets`：删除 `resolveIconColor()`（appTheme→白/黑的解析）；`add()` 与
  `refreshIconColor()` 直接用 `SystemTray.normalizeIconColor(snapshot.trayIconColor)`；
  `loadIcons('auto')` 保持 r74/r75 的白/黑各一张（系统自动挑），`light`/`dark`/`colorful`
  分支不变；r77 的 `appForeground`/`reapplyForClickAction` 等全部保留。
- 门禁 `scripts/check-tray-icon-color.mjs` 改回 r78 断言（40 项）：鸿蒙 auto 文案 themeAuto、
  桌面 trayIconColorAuto、`appTheme` 不再下发/消费、`readTraySettings()` 真函数行为
  （快照只剩两个字段）；`check-tray-click-action.mjs` 未动（40 项仍过）。
- 前端 4 测试文件 131 passed（appearance-dialog 鸿蒙 auto 文案断言改回 `System`）；
  `check:i18n` 26 locales 未变。
- dist：只重建 renderer-web（`app-root-CzxoALtD.js` / `index-CHPfTQ8_.js`）；server/worker
  dist 未变（schema 未动）；build-hap 重新打包 host main.mjs 与 ArkTS。
- r78 HAP 语义核验：renderer 中 auto 标签为 `_ ? themeAuto : trayIconColorAuto`；
  `ets/modules.abc` 无 `appTheme`/`resolveIconColor`，含 `normalizeIconColor` 与 r77 符号
  （`tryApplyPendingClickAction` 等）；`main.mjs` 无 `appTheme`、含 `trayIconColor`/`trayClickAction`。
  注意 `motrix.systemColorMode` 仍在 abc 中——那是 EntryAbility r67/r68 的系统外观通道，
  与托盘颜色无关，未动。
- 产物：`Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.78-debug-signed-r78.hap`
  · 196,696,012 B · MD5 `f26f57e69cabf6c7930a77d2de593c6c`。
- 真机验收：[testplans/r78.md](../testplans/r78.md)。
