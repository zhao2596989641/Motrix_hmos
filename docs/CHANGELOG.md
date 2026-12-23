# 变更记录（按轮次）

> 本项目按「一轮一包」迭代：每轮出 debug HAP、真机验证、记录问题与修法。
> 完整逐项状态见 `docs/FEATURE-MATRIX.md`；构建见 `docs/BUILD.md`。

## r78 · 托盘图标颜色模式恢复为 r75 的「跟随白黑彩」（2026-12-23）

> 维护者：「r76 把 auto 改回上游的跟随应用主题 —— 还是改回之前的跟随白黑彩吧。」

- **改回 r75 的语义**（仅鸿蒙壳；桌面平台不变）：
  - `auto`（→ 鸿蒙文案「**跟随系统**」，`themeAuto`）：白/黑各一张填进 `white`/`black`，
    由系统按面板/壁纸明暗**自动挑**（不再读 `app.theme`）；
  - `light`（浅色图标 / 深色面板）：两张都填白图；
  - `dark`（深色图标 / 浅色面板）：两张都填黑图；
  - `colorful`（彩色图标，r75 鸿蒙扩展）：两张都填 `tray_colorful.png`。
- **撤回 r76 的配色管道**：宿主 `readTraySettings()` 不再读 `app.theme`、快照不再带
  `appTheme`；`TrayBridge.TraySnapshot` 去掉 `appTheme`；`SystemTray` 删除
  `resolveIconColor()`（appTheme→白/黑 的解析），`add()`/轮询直接用
  `normalizeIconColor(snapshot.trayIconColor)`；渲染层 `auto` 文案恢复
  `isHarmony ? themeAuto : trayIconColorAuto`。
- **保留**：r76 的「左键单击托盘图标」设置（panel/window）与 r77 的全部修复
  （`appForeground` 门控、remove 成功后更新、TrayPanel 自愈、16000068 容忍）均未动；
  schema/`trayClickAction`/26 语言文案未动。
- 门禁 `check-tray-icon-color.mjs` 同步改为 r78 断言（40 项，含「不再下发/消费 appTheme」）；
  `check-tray-click-action.mjs` 40 项不变。前端 4 文件 131 测试通过，i18n 26 语言。
- 只重建了 renderer dist（host + ArkTS 由 build-hap/hvigor 重新打包；server schema 未变）。
- 版本 `2.4.5.78` / `240500078`；产物 MD5 `f26f57e69cabf6c7930a77d2de593c6c`。
- 真机验收：[testplans/r78.md](testplans/r78.md)

## r77 · 修复托盘左键单击切换失效（removeFromStatusBar 需要前台窗口）（2026-12-23）

> 维护者实测 r76 两种情况都错：① 冷启动没开过面板 → 设「直接打开软件」正常 → 再切回
> 「打开面板」后点击没反应；② 冷启动开过面板 → 切「直接打开软件」后点击仍弹面板。

### 根因（日志实证）

`This PC-1798002674-hilog.txt`（主窗口）+ 3 份 `statusBarView` 日志：

```
13:10:42.992 MOTRIX-TRAY  tray click action changed -> window; re-adding icon
13:10:42.996 MOTRIX-TRAY  tray icon added color=dark / tray re-added ... window -> true
13:10:44.640 MOTRIX-TRAY  tray icon clicked -> open main window        ← 这次成功
13:10:48.842 MOTRIX-ABILITY close -> hide ability to tray             ← 窗口收进托盘
13:10:49.003 MOTRIX-TRAY  tray click action changed -> panel; re-adding icon
13:10:49.020 JsStatusbarManager E sendMessageRequest failed, code: 1010710004,
                           message: The icon cannot be deleted when no window is in the foreground
13:10:49.025 MOTRIX-TRAY  tray icon added color=dark / tray re-added ... panel -> true（假成功）
13:10:50.761 起           tray icon clicked (panel handled by system)  × N，面板从未弹出
```

- **`removeFromStatusBar` 在没有前台窗口时被系统拒绝：错误码 `1010710004`「The icon cannot be
  deleted when no window is in the foreground」**（官方 d.ts 注释也写明）。主窗口收进托盘之后，
  删除旧状态栏图标失败。
- r76 的 `reapplyForClickAction` **先**把本地 `this.clickAction` 改成新值，**不管 remove 成败都继续
  `add()`**。remove 失败 ⇒ 系统里仍是旧 quickOperation（window / abilityName=''）；而重复 `add`
  按文档「Repeated adding is invalid」被忽略（日志里我们的 `tray icon added` 仍照打，看不出失败）。
  ⇒ 本地以为已经是 panel，系统实际仍是 window：点击只走 `statusBarIconClick`，r76 的 onIcon 看
  本地 `clickAction=panel` 就只记日志不弹面板 ⇒ **点了没反应**（情况①）。
  情况②反过来：系统里仍是 panel（旧 quickOperation），本地以为是 window ⇒ 点击仍弹面板。
- 顺带：每次 `add()` 后 `holdBackgroundAbility` 报 `16000068 The ability is already running.`
  （重挂后再去 startAbility 撞上已在运行的后台 Ability）——无害但每轮刷 W 日志。

### 修法（r77，全部在 ArkTS 侧；schema/renderer/宿主未改）

1. **`clickAction` 只代表"系统里实际注册的 quickOperation"**：`reapplyForClickAction` 先
   `removeFromStatusBar`，**成功后才**更新 `clickAction` 并重新 `add()`；失败（含 1010710004）直接
   return，不改本地状态、不 add（图标仍是旧模式，点击按旧模式工作，不会再"什么都没反应"）。
2. **有前台窗口才重挂**：`SystemTray.appForeground`（默认 true）；`refreshIconColor()` 轮询发现
   `trayClickAction` 变化时只有前台才调 `reapplyForClickAction`，否则只记下"待应用"，图标颜色
   刷新不受影响。`EntryAbility` 在 `onForeground/onBackground`、`restoreMainWindow` 显示成功、
   `hideMainWindowToTray` 隐藏后都调 `tray.setAppForeground()`；回到前台时
   `tryApplyPendingClickAction()` 立刻补做重挂。
3. **兜底自愈**：`TrayPanel` 每次 refresh 读快照，若 `trayClickAction === 'window'`（设置已改成
   直接打开、但系统还按旧 panel 弹了面板）→ `publishOpen()` + `dismissPanel()`，立刻收起面板并
   打开主窗口；随后主窗口回前台，第 1 条的重挂把 quickOperation 换掉。
   （window→panel 方向：点击按旧 window 模式唤回主窗口，回前台后 pending 立刻应用成 panel。）
4. `holdBackgroundAbility` 的 `16000068 already running` 视为已挂靠（`bgHeld = true`），不再刷 warn。
5. 失败日志带上错误码并写明 `retry when foreground`，下次一眼能看出是不是 1010710004。

### 验证

- 门禁 `scripts/check-tray-click-action.mjs` 扩到 **40 项**（新增 r77 的 12 项：appForeground 门控、
  remove 失败保持旧状态、remove 成功才改 clickAction、tryApplyPendingClickAction、EntryAbility
  四个通知点、16000068 容忍、TrayPanel 自愈）。
- 其余门禁（check-tray-icon-color 43、behaviors 6、chart-colors、stale-stop 4、gather-logs 33、
  theme-injection 2）全绿；web 测试未改（本轮无 schema/渲染层改动）。
- r77 HAP 语义核验：`ets/modules.abc` 含 `appForeground` / `setAppForeground` /
  `tryApplyPendingClickAction` / `retry when foreground` / `background ability already running` /
  `selfClosingForWindow` / `self-close for window mode failed`；`verify-hap` 全绿。
- 版本 `2.4.5.77` / `240500077`；产物 MD5 `f85c0596fe15f9dc9a5508557c43685a`。
- 真机验收：[testplans/r77.md](testplans/r77.md)

## r76 · 托盘图标颜色对齐上游 + 鸿蒙专属「左键单击托盘图标」设置（2026-12-23）

> 维护者指出两点：① r74/r75 的托盘图标颜色模式要和上游一致；② 上游若没有托盘左键单击
> 设置项，就自己做一个（打开托盘面板 / 直接打开软件），放在外观弹窗「系统托盘」下面。

### 一、托盘图标颜色对齐上游

**上游语义**（`src/main/platform/tray-icon.ts` 的 Linux provider + `native-theme-sync.ts`）：
`auto` = 跟随**应用主题**（`nativeTheme.themeSource = app.theme`；`shouldUseDarkColors`
→ 深色主题用浅色（白）图标、浅色主题用深色（黑）图标）；`light` = 浅色图标（深色面板）；
`dark` = 深色图标（浅色面板）；文案 `trayIconColorAuto` 是「跟随应用主题」。

r74/r75 的偏差：`auto` 做成了「交给系统按面板/壁纸明暗自动挑」（文案也改成 `themeAuto`
「跟随系统」）——与上游不一致。r76 改回上游语义：

- 宿主把 `app.theme`（system/light/dark）作为 `appTheme` 随 `tray-state.json` 下发；
- ArkTS `SystemTray.resolveIconColor()`：`auto` 时 `appTheme=dark → 浅色(白)图标`、
  `light → 深色(黑)图标`、`system → 按系统深浅色`（`AppStorage 'motrix.systemColorMode'`，
  由 EntryAbility 维护）；`light/dark` 仍把同一张单色图填 white/black 两槽；
- 渲染层 `auto` 文案恢复上游 `trayIconColorAuto`（「跟随应用主题」），去掉 r74 的
  `isHarmony ? themeAuto : ...` 条件；`colorful`（r75 鸿蒙扩展）保留为第 4 项。

### 二、新增（鸿蒙专属）：托盘左键单击行为

**核对上游**：没有这个设置——`src/main/platform/tray.ts` 里 `tray.on('click')` 按平台写死
（非 macOS 左键 `toggleMainWindow()`；macOS 左键弹菜单），beta.23 发布说明也写明
「Linux 单击托盘现在会切换主窗口」。所以按维护者要求自己做：

- 新设置 `app.trayClickAction`：`panel`（默认，打开托盘面板）/ `window`（直接打开 Motrix）；
  新增 `shared/schemas/tray-click-action.ts`，并接入 `app-settings` / `MotrixAppSettings` /
  `appearanceFormSchema` / `AppearanceFields` / 26 个语言文件。
- 外观弹窗「系统托盘」分组内、托盘图标颜色下面新增「左键单击托盘图标」下拉（仅鸿蒙壳显示）。
- **实现**（官方 `QuickOperation.abilityName` 文档：传空串 ⇒ 点击交给 `statusBarIconClick` 事件）：
  - `panel`：`quickOperation.abilityName = 'TrayStatusBarAbility'` + `height=PANEL_HEIGHT`（原行为）；
  - `window`：`abilityName = ''` + `height=1`，`on('statusBarIconClick')` 回调 → EntryAbility
    `onTrayIconClick()` → `restoreMainWindow()`；
  - 运行期切换：`quickOperation` 不能原地更新（Clash 鸿蒙版结论）⇒ 每秒轮询快照发现
    `trayClickAction` 变化后 `removeFromStatusBar` + `add()` 重挂（重置 `bgHeld` 以重新挂靠
    后台 Ability），失败下一 tick 自动重试。
- 宿主 `readTraySettings()`（原 `readTrayIconColor`，mtime 缓存）一次读
  `trayIconColor` / `app.theme` / `trayClickAction` 下发。

### 三、验证

- 前端测试：`appearance-dialog` / `app-settings` / `settings-form-schemas` / `tray-icon`
  **4 文件 131 passed**（新增：鸿蒙壳左键单击下拉、保存 `window`；桌面端不出现该行；
  `auto` 文案断言 `Follow app theme`；schema 默认/非法值）。
- `check:i18n` 26 locales / 2846 keys passed。
- 门禁：`check-tray-icon-color.mjs` 重写并扩到 **43 项**（含 `auto` 按 `appTheme` 解析、
  `readTraySettings()` 真函数行为 6 组）；新增 `scripts/check-tray-click-action.mjs` **29 项**；
  其余既有门禁全绿。
- 重建 renderer + server + worker 三段 dist（shared schema 改了，server 必须重建）。
- r76 HAP 语义核验：renderer 含 `trayClickActionPanel` 与 `trayIconColorAuto` 且无 themeAuto
  条件分支；server 含 `trayClickAction`；`modules.abc` 含 `trayClickAction` /
  `buildQuickOperation` / `onTrayIconClick` / `reapplyForClickAction` / `motrix.systemColorMode`；
  `main.mjs` 含 `readTraySettings()`。
- 版本 `2.4.5.76` / `240500076`；产物 MD5 `74a6f43b556a3e5eb784a3b945fe7a86`。
- 真机验收：[testplans/r76.md](testplans/r76.md)

## r75 · 托盘图标颜色：增加「彩色图标」（鸿蒙）（2026-12-23）

> r74 补上了鸿蒙缺失的「托盘图标颜色」设置，但只做了 auto/light/dark 单色自适应，
> 文档里还写成"鸿蒙 StatusBarIcon 只有白/黑两张图"。维护者指出：鸿蒙可以直接显示**彩色**图
> （Clash 鸿蒙版开 TUN 后托盘变渐变彩色猫；上游 Motrix 的 Windows 托盘本身就是彩色图标）。

**查证**：MCP 文档说 `StatusBarIcon.white/black` 是"深色/浅色背景下展示的图标，**建议**纯白/纯黑"，
支持 PNG/SVG 等格式；`clash_verge_ohos` 的 `TrayIcon.ets` 在 TUN 开启时把
`icons/tray_tun_gradient.png` 同时填进 white/black（自定义图路径甚至同一 PixelMap 对象传两槽），
系统不会强制反色。所以槽位里放彩色图 ⇒ 直接显示彩色。

- **渲染层**：鸿蒙壳的外观弹窗「托盘图标颜色」多一项「**彩色图标**」（`colorful`）；
  桌面平台不出现该选项；26 个语言文件补 `settings.appearance.trayIconColorColorful`。
- **资源**：随包 `entry/src/main/resources/rawfile/tray_colorful.png`
  ← 上游 `extra/tray/mo-tray-colorful-normal.png`（Windows 同款彩色 Motrix 托盘图标，512×512 RGBA）。
- **ArkTS**：`color === 'colorful'` 时 `loadRawImage('tray_colorful.png')`，white/black 两个字段都填它；
  读不到回退单色（auto）。`loadRawSvg` 改名 `loadRawImage`（同一实现也读 PNG）。
- **宿主**：`tray-state.json` 的 `trayIconColor` 白名单加 `colorful`。
- **schema**：`trayIconColorSchema` 枚举加 `colorful`；Electron Linux provider 也补了 colorful 分支
  （用上游彩色图），避免该值落到桌面端时语义不明。
- 测试：appearance-dialog / app-settings / tray-icon / settings-form-schemas **4 文件 128 通过**；
  `check:i18n` 26 locales 通过；门禁 `check-tray-icon-color.mjs` 扩到 **38 项**。
- 构建注意：本轮改了 shared schema，**server dist 也必须重建**（设置保存走服务端 zod 校验，
  不重建会拒 `colorful`）；renderer + server + worker 三段都重建了。
- 版本 `2.4.5.75` / `240500075`；产物 MD5 `bb0b002aa8834af154938d52cad353a3`。
- 真机验收清单：[testplans/r75.md](testplans/r75.md)

## r74 · 托盘图标颜色（鸿蒙适配）（2026-12-23）

> 维护者反馈：设置 → 外观 的卡片写着「主题、语言、托盘图标」，但点进去看不到托盘图标设置项。
> 排查结论：**不是移植时屏蔽的**——上游只在 `transport.platform === 'linux'` 时渲染
> `trayIconColor`，而鸿蒙壳的 `transport.platform` 恒为 `'web'`。

- **渲染层**（`appearance-dialog.tsx`）：`isHarmonyShell()` 为真时显示「系统托盘」分组 +
  「托盘图标颜色」下拉（`isLinux` 的行为保持不变）；auto 选项在鸿蒙上改用 `themeAuto` 文案
  （「跟随系统」——鸿蒙的 auto 由系统状态栏按面板明暗挑图标，不是跟随应用主题）。
- **宿主**（`scripts/host/main.mjs`）：按 mtime 缓存读 `settings.json` 的 `app.trayIconColor`，
  随每秒的 `tray-state.json` 快照写给端侧（`trayIconColor` 字段）。
- **ArkTS**（`SystemTray.ets` / `TrayBridge.ets`）：`TraySnapshot` 新增 `trayIconColor`；
  启动时按快照里的颜色建图标，每秒轮询，**值变化才**调
  `statusBarManager.updateStatusBarIcon()`（系统对调用频率有限制：1010710003）。
  鸿蒙 `StatusBarIcon` 只有 `white`（深色面板）/`black`（浅色面板）两个槽位，没有直接设颜色的
  接口（r75 更正：槽位里可以放**彩色图**直接显示，不限于单色）：`light` 时把白色单色图填进 white/black 两个字段，`dark` 时都填黑色图，`auto` 保持
  白/黑各一张由系统自动挑。`remove()` 停止轮询。
- **门禁**：新增 `scripts/check-tray-icon-color.mjs`（30 项：静态 + 宿主真函数行为，含负向验证）；
  前端 `appearance-dialog.test.tsx` 32/32 通过（新增鸿蒙壳用例）。
- 验证：r74 HAP 自检全绿（renderer 重新构建 → `app-root-D2ORoYxP.js`；`modules.abc` 含
  `trayIconColor` / `updateStatusBarIcon`）。
- 版本 `2.4.5.74` / `240500074`；产物 MD5 `e5d55c284a2d585f9498725b34ac57a0`。
- 真机验收清单：[testplans/r74.md](testplans/r74.md)

## r73 · 上游 v2.5.2 跟进主体完成（B1a/B1b/B2a/B2b）（2026-12-07）

> 本轮把上游 v2.5.2 的**主体修复**全部合入。分工：上游对话实施，bug 对话独立查验。
> 全部按"逐 hunk 手工合并"处理，因为多个文件带我们的移植补丁。

- **B1a 下载正确性**：
  - 关闭 HTTP gzip（**5 处：3 源码 + 2 测试**，bug 对话 E1 原交接只写了 3 处），
    `extra/aria2.conf` 同步为 false；`aria2-legacy-http.ts` 本来就是 false，未动（E5）；
  - 不可达路由 DNS 回退（#2572）：新增 `isUnreachableRouteFailure` / `shouldTriggerDnsFallback`，
    `translate.ts` 把 exit code 1 + 路由不可达/SSL 握手失败细化为 NetworkError；
  - 签名重定向续传（#2560）：`direct-resource-validator.ts` 整块换上游版（无我们的补丁），
    身份哈希忽略临时签名参数、兼容新旧两种哈希、accept-encoding 默认 identity。
- **B1b 磁力无子目录**（#2553/#2571，**最高风险**）：
  - 整块换 3 个无补丁文件（create-task-handler / session-manager / magnet-tracker）及其测试；
  - 新增 `direct-magnet-identity.ts` / `magnet-follow-reconciler.ts`；
  - **逐 hunk 合并 `server/index.ts`**：2 处 import + handlePolledTasks 接力 +
    skippedGids + 字段变化 requestSave。合并后核对 r65 的删除路径守卫与通知桥**都还在**；
  - 补 4 个被新代码引用的支撑模块（media-url / media-selection-task / media-resolver /
    header-replay 增强 / media-final-name 增强）。
- **B2a 探针重试**（#2559/#2595）：E6 纠正——我们的补丁从**第 26 行**就重叠，不是 290 行。
  保留我们的 probe 缓存 + 8s 超时 + SIGKILL 兜底，融入上游的瞬态重试（200/500/1000ms）
  与 `Aria2ProbeError.probeCode`；engine-supervisor 透传 probeCode，
  EngineFailureInfo/Payload 加可选字段。
- **B2b DNS 刷新**（#2595）：新增 `aria2-network-dns.ts`（纯 Node，无 ArkTS），
  在 `aria2-rpc-client.ts` 逐 hunk 接线（保留我们的快速退避补丁）。
- **B3 yt-dlp 入口隐藏**：无需代码——我们从未同步渲染层 yt-dlp UI，入口天然不存在。
- **B4 依赖升级**：**本轮延后**——pnpm 12 装不上（垫片 EEXIST）、重装风险大、
  新代码在旧依赖下已验证全绿、minimatch 暴露面为 0。
- 验证：i18n 26 locales、boundaries 全 PASS、**全量相关测试 1281 passed**、
  server/renderer bundle 均构建成功、verify-hap 全绿。
- 版本 `2.4.5.73` / `240500073`；产物 MD5 `ff886fde54b0b6296440924973768f49`。
- 验收总目录：[ACCEPTANCE-UPSTREAM-v2.5.2.md](ACCEPTANCE-UPSTREAM-v2.5.2.md)

## r72 · 上游 v2.5.2 同步首批：引擎 motrix.27 + BT 端口迁移（2026-12-07）

> 上游跟进对话的第一批实际落地（交接文档的 B1c + B2a 端口部分）。
> 纯逻辑与二进制替换，**不碰任何冲突文件**，风险最低的一批。

- **引擎 `motrix.25` → `.27`**（上游 #2556、#2575）：换官方 `linux-arm64` 资产，
  已核验 archive sha256 `b4899809…` 与 binary sha256 `9e287936…` 均与上游 `engine.lock.json` 一致；
  静态 ELF、无 `DT_NEEDED`，走既有 hap-bin 通道，应用证书签名后随包。
  带来动态 CDN/镜像重定向并发续传、切 `async-dns` 时清空 DNS 缓存、跳过不可路由 IPv6。
- **BT/DHT 默认端口 6881 → 21301 / 26701**（上游 #2558）：6881 是知名端口，
  常被其它 BT 客户端与 TUN 类代理占用。设置 schema 默认值更新，并加**设置迁移 v13→v14**
  （仅当值等于 6881 时替换，保留用户自定义端口）。
- **新增 `BtPortBindFailed`**（`DL_BT_PORT_BIND_FAILED`）：识别 aria2 的
  `Errors occurred while binding port.`（exit code 1 + 特定文案），
  让用户看到"BT 监听端口被占用"而不是笼统的"下载失败"；26 语言文案齐全。
- **迁移幂等性有测试保障**：`migrate()` 在版本号已是最新时直接返回，新增 5 条用例覆盖
  默认迁移 / 自定义端口保留 / 混合场景 / 已是新值 / **连跑两次**。
- **踩到的坑**：签名会把二进制从 10,966,792 变成 10,978,944（+12,152 B 签名块），
  **正好与旧的 .25 同尺寸** ⇒ 不能靠 `ls -la` 判断版本，要用版本字符串核对。
- 验证：i18n 26 locales / 2841 keys、boundaries 全 PASS、迁移 51 tests、
  engine-settings 22、translate 70、descriptor 7 全绿；
  端口 bind 探针（项目自带 libnode）确认 21301 / 26701 在 `0.0.0.0` 与 `::` 均可 bind。
- 版本 `2.4.5.72` / `240500072`；徽章 `HarmonyOS Port r72`；产物 MD5 `f31e4cc9b7b9d3252ecebe7ca1a02c8f`。

## r71 · 修复「后端没就绪就关窗 → 应用直接退出」（SIGABRT）（2026-12-07）

> 维护者复现：应用刚起来、后端还没完全就绪时点关闭按钮（本意是收进托盘继续下载），
> 结果整个应用退掉了。

- **这次是真崩溃**（纠正 r70 的判断）：日志里有
  `APPSPAWN: Unexpected call: exit(0)` → `DfxSignalHandler: signo(6)` →
  `AppMS: PROCESS_KILL ... reason=Cpp Crash` → `exit with signal:6`。
  机制是：进程里有人调了 **libc `exit()`**，而 appspawn 只允许 `_exit()` ⇒ `abort()` → SIGABRT。
  它**绕过 JS 层**，所以不会生成 `host-failed.json`，`process.exit` 覆盖也拦不住。
- **已确认并修复的触发路径**：残留的 `host-stop-request` 会杀死下一次启动。
  上一实例写完停止信号后 **90ms** 就退出（23:14:13.851 → 13.941），
  而 host 的 `stopTimer` 轮询间隔是 **1500ms**，清理文件的 `unlinkSync` 只在"读到之后"执行
  ⇒ 文件留在盘上；新实例第一次 tick 读到它就会 `exitAllowed=true; realExit(0)`。
  **修法**：`scripts/host/main.mjs` 启动最早期删除残留的 `host-stop-request` 并记日志。
- **进程模型纠正**：`BackGroundAbility` / `statusBarView` 是**独立进程**
  （`com.lyldeer.motrix:entry:BackGroundAbility:9`、`:statusBarView`），
  r70 里"单进程模型"的说法作废。
- **采集器自我修正**（r70 引入的 bug）：faultlog 文件名真实格式是
  `cppcrash-<pid>-<ts>.json`（**不含包名**），r70 按包名过滤把它们全滤掉了。
  现在改为「带包名直接收，否则用 pid 校验 `/proc/<pid>` 已消失」，
  并输出 `faultlog-manifest.txt`；`crash-trace.txt` 增加「结论速览」，直接点出
  `Unexpected call: exit(` / CppCrash / `signal:6`。
- 门禁：新增 `scripts/check-stale-stop-cleanup.mjs`（4 项，含负向验证）；
  日志门禁扩到 33 项后保持全绿。
- 版本 `2.4.5.71` / `240500071`；徽章 `HarmonyOS Port r71`。

## r70 · 日志脚本补齐崩溃取证（faultlog + crash-trace）（2026-12-06）

> 维护者报了"闪退"，导出的日志里却找不到任何崩溃痕迹。本轮不改业务代码，
> 只把**崩溃/冻屏取证**补进采集脚本，并把这次的判定过程写清楚。

- **本次判定：不是崩溃，是正常退出**。hilog 里 `appspawn` 记录
  `com.lyldeer.motrix with pid 52855 exit with code:0`（22:56:08.947），
  且 `PROCESS_KILL` 的 msg 是 `Kill Reason:app exit` 而非 `APP_CRASH`；
  `jscrash/cppcrash/appfreeze/Fault thread/Stacktrace/SIG*` 全部零命中。
- **但暴露一条真实异常**：退出链路里 `BackGroundAbility`（托盘挂靠 Ability）被销毁后，
  **整个进程**（含端侧 Node、aria2c）随之退出。原因是单进程模型 ——
  `module.json5` 未给任何 Ability/Extension 声明独立 `process`。
  另：日志证明 `onPrepareToTerminate` **确实会被调用**（22:56:08.894 的
  `PREPARE_APP_TERMINATE` 检查），此前的代码注释说法需要更正。
- **脚本新增**（`scripts/gather-logs.sh`）：
  - 采集 `/data/log/faultlog/{faultlogger,temp}` 下**名字含本包名**的条目
    （JSCrash / CppCrash / AppFreeze 的真实堆栈在这里，hilog 不保留）；
  - 新增 `crash-trace.txt`：退出码 / PROCESS_KILL / 崩溃关键字 / PREPARE_APP_TERMINATE 汇总，
    一眼区分"闪退"与"正常退出"；
  - 只采本应用条目，避免把整机其他应用的崩溃日志拉回来。
- 门禁 30 → **33 项**（新增 faultlog 采集、只取本包、crash-trace 生成），并做了 mock 回归。
- 版本号未变（本轮无端侧行为改动，仍为 `2.4.5.69`）；若真机上确认为 bug，
  下一轮把后台 Ability 拆独立进程即 r71。

## r69 · 托盘点「打开文件位置」不再顺带弹出主窗口（2026-12-01）

> 维护者反馈：关掉主窗口只留托盘时，点托盘面板的「打开文件位置」，
> **主窗口会先弹出来**，然后才打开文件管理器。

- **根因**：`TrayPanel.openTaskLocation()` 在定位成功后调用 `this.publishOpen()`——
  而该事件（`com.lyldeer.motrix.tray.open`）的语义是**把主窗口拉到前台**
  （`EntryAbility.setupTrayEvents` 收到就 `restoreMainWindow()`）。
  当时借它是为了"顺手收起面板"，结果变成"顺带开主窗口"。
  真机日志可证：21:13:45 / 21:14:04 / 21:14:10 / 21:14:17 / 21:14:21 / 21:14:45
  每次点按钮都紧跟一条 `tray event: com.lyldeer.motrix.tray.open` + `main window shown`。
- **修法**：面板是浮层，收起它只该结束**自己的扩展会话**，不碰主窗口 ——
  新增 `dismissPanel(context)`，调 `UIExtensionContext.terminateSelf()`
  （SDK 原文：Destroys this UIExtensionAbility and closes the corresponding window）；
  定位成功后改调它，失败只记日志不影响"文件夹已打开"这个主结果。
  「打开 Motrix」按钮仍走原来的 `publishOpen()`（那才是它的语义）。
- 版本 `2.4.5.69` / `240500069`；徽章 `HarmonyOS Port r69`。

## r68 · 三键配色跟随深浅色 + 托盘速度图配色对齐主界面（2026-12-01）

> 维护者 r67 真机反馈两件事：① 系统切深色后右上角三键还是黑的，看不见；
> ② 托盘面板的速度折线要和主界面一致（下载蓝、上传紫）。

- **三键（窗口装饰按钮）不跟随的根因**：`setDecorButtonStyle({colorMode})` 只在
  **冷启动** `applyImmersiveWindow()` 里调过一次，而且浅色分支压根没调（指望系统自动匹配）。
  运行期系统换色走的是 `onSystemConfigurationUpdated → publishColorMode`，那条路只写
  AppStorage（Web UI 会跟随），**从不重刷原生窗口底色和三键配色** ⇒ 深色底上留着深色键。
  真机日志可证：`ability-diag.log` 里 `immersive: … dark=…` 只在冷启动出现，
  18:34:51 / 18:35:04 两次系统换色只有 `onColorModeUpdated` + `push platform`。
- **修法**：
  - `ImmersiveWindow.apply()` 冷启动时**深浅两种模式都显式** `setDecorButtonStyle`
    （`COLOR_MODE_DARK` = 深色底→浅色键；`COLOR_MODE_LIGHT` = 浅色底→深色键，按 SDK 语义）；
  - `EntryAbility.publishColorMode()` 在运行期换色时同步调 `applyWindowBackground()`，
    一次刷「窗口底色 + 三键配色」；
  - 补两处兜底：`onForeground()` / 托盘唤回窗口后，按最近一次已知系统色再刷一次
    （收进托盘期间换色、或隐藏态调用失败时不会留下陈旧配色）。
- **托盘速度图配色**：`TrayPanel` 原来用 蓝 `#317AF7` / 橙 `#ED6F21`，与主界面对不上。
  改为直接对齐主界面 CSS token（`globals.css`：`--chart-1` 下载、`--chart-2` 上传）：
  - 深色：下载 `#2DC2EB`（`hsl(193 83% 55%)`）、上传 `#7C76F9`（`hsl(243 92% 72%)`）；
  - 浅色：下载 `#16BBE9`（`hsl(193 83% 50%)`）、上传 `#5D55FC`（`hsl(243 96% 66%)`）；
  - 下载面积渐变同步换成新下载色的 rgba 变体；顺带 UI 里那两枚「上传/下载」色点也一起对齐。
- 版本 `2.4.5.68` / `240500068`；徽章 `HarmonyOS Port r68`。

## r67 · 修复「跟随系统颜色模式」运行期不生效（2026-12-01）

> 维护者反馈：系统切换深浅色后，软件内**不跟着变**；必须在软件设置里把颜色模式
> 切到别的再切回「跟随系统」，才会变成正确的颜色。

- **根因**：ArkTS 注入脚本给 `window.matchMedia('(prefers-color-scheme: …)')` 打的桩
  把旧接口 `addListener` **别名**成了新接口 `addEventListener`：
  旧接口签名是 `addListener(fn)`（**单参数**），新接口是 `addEventListener(type, fn)`。
  别名后调用方传进来的回调落在 `type` 参数上（`!== 'change'`）⇒ 监听器被**静默丢弃**。
- **谁踩到**：next-themes 0.4.6 的 `useEffect` 用的正是**旧接口** `o.addListener(A)`
  （见 `node_modules/next-themes/dist/index.mjs`），于是系统换色时它收不到 change 事件，
  页面停在旧主题；只有设置里手动切一次再切回「跟随系统」触发强制重解析才恢复。
- **为什么 r65 之后才明显**：r65 的 A6 修复删掉了运行期 `applyThemeClass()`（避免系统值
  覆盖用户显式选择），这条 matchMedia 事件链成为**唯一**通道；此前每次推送都直接改
  `<html class>`，把这个坏掉的监听器掩盖了（r64 及更早其实已有该缺陷）。
- **修法**（`entry/src/main/ets/pages/Index.ets` 注入脚本）：按各自签名分别实现
  `addListener(fn)` / `removeListener(fn)` 与 `addEventListener('change', fn)`；
  显式选择的浅色/深色仍不被系统值覆盖（r65 A6 行为保留）。
- **回归测试**（新增 `scripts/test-theme-injection.mjs`）：把 Index.ets 的注入脚本模板
  原样抽出，在 jsdom 里挂**项目实际安装的 next-themes**，断言两个场景：
  ① 系统 dark→light 推送后页面跟随；② 用户显式选 dark 时不被系统值覆盖。
  已做负向验证：把 `addListener` 改回旧别名后该测试**必红**，证明它真能抓住这个 bug。
- 版本 `2.4.5.67` / `240500067`；徽章 `HarmonyOS Port r67`。

## r66 · 托盘「打开文件位置」+ 修复「在文件夹中显示」（2026-12-01）

> 维护者两件事：① 托盘面板完成态的「重新下载」不实用，换成「打开文件位置」；
> ② 下载页右键的「打开文件夹」在鸿蒙上一直没适配好。顺带要求图标一律用华为官方。
> r65（窗口冷启动居中 + 34 项审查修复）经维护者真机验证通过，本轮在其之上。

- **托盘按钮语义**（`TrayPanel.ets` + `TrayBridge.ets`）：新增 `isTaskCompleted()`，
  把"完成"从"终结"里拆出来 —— 完成/做种 → **打开文件位置**（`sys.symbol.arrow_right_folder_fill`）；
  出错/已移除仍给重试（`arrow_clockwise`）；运行中暂停、暂停中继续。
  原先四种终结态共用一个重试按钮，完成态那个确实不实用：文件本来就在硬盘上。
- **托盘行补路径**（`scripts/host/main.mjs`）：`summarizeTasks()` 新增
  `finalPath` / `diskPath` / `saveDir` 三个字段。面板按这个顺序取第一个非空的。
  优先 `finalPath` 是因为完成时 `.motrix` 半成品会被 rename，`diskPath` 可能已清空。
- **「在文件夹中显示」真因**：旧实现拼 `file://${encodeURI(path)}`，而鸿蒙的 file URI 是
  **`file://<bundleName>/<path>`** —— 少属主包名 ⇒ 文件管理器解析失败 ⇒ `startAbility`
  静默失败 ⇒ 用户看到"点了没反应"。渲染层还雪上加霜：`revealTaskFolder()` 和
  `canRevealTaskFolder()` 都只认 `diskPath`，完成态 `diskPath` 为空 ⇒ **菜单项直接不渲染**。
- **修法**：新增 `entry/src/main/ets/runtime/FileReveal.ets` 统一实现，导出 `RevealHost`
  接口屏蔽两种 context（主窗口 `UIAbilityContext` / 托盘 `UIExtensionContext`）。
  URI 优先 `fileUri.getUriFromPath()`，失败按官方格式手拼（包名从 `bundleManager` 查）；
  拉起走三条通道降级：`openLink('filemanager://openDirectory')` →
  显式 want(`MainAbility` + `parameters.fileUri`) → 隐式 viewData。全失败才 toast。
  渲染层改取 `finalPath || diskPath`（`open-task-file.ts`、`task-actions.ts`）。
- **图标**：`sys.symbol` 官方库在 SDK 里就有（`ets-loader/sysResource.js`，共 4042 个），
  本轮 5 个图标全部核对存在，**不需要外部 SVG**。系统托盘那张单色图另算，保持现状。
- 版本 `2.4.5.66` / `240500066`；徽章 `HarmonyOS Port r66`；
  产物 MD5 `b8728467a4e1b61dae3e7a5ce849b938`，`verify-hap` 全绿。

## r64 · FFmpeg 适配：随包最小构建（2026-11-27）

> 上游托管安装只支持 darwin/linux/win32，鸿蒙恒 `unsupported`；brew 方案要拉 15 个依赖。
> 因此自建最小 ffmpeg 随包，4.3 MB，LGPL-2.1+。

- 用 CLT clang（aarch64-linux-ohos）从 ffmpeg 7.1 源码构建，`--disable-everything` +
  按需开启 mov/matroska/mpegts/flv 等 demuxer、mp4/matroska 等 muxer、
  h264/hevc/aac 的 annexb BSF（`-c copy` 合并的关键）、aac/flac/pcm 编码器；
- 关键 trick：configure 会**运行**它刚编出的探测程序，鸿蒙拒绝执行未签名 ELF ⇒ 写了
  cc 包装器，链接后剥 `.codesign` 占位段并自签，configure 才能跑通；
- 打包复用 aria2c 的官方 hap-bin 通道：`build/bin/ffmpeg`（应用证书签名）→
  `entry/libs/arm64-v8a/ffmpeg.bin` → `module.json5.executableBinaryPaths`；
- 宿主 `resolveBundledExecutable('ffmpeg')` 并注入 `MOTRIX_FFMPEG_PATH`，
  core 的 env 探测层直接判为 active（不走 GitHub 下载/验签）；
- 本机实测：`ffmpeg -i` 探测 m4a 正常、`-c copy` 重封装 m4a 成功（5.13e3×）。
- 版本 `2.4.5.64` / `240500064`；徽章 `HarmonyOS Port r64`。

## r63 · CLI 直接安装打通 + core 层收拢（2026-11-27）

> r62 真机：`CUSTOM_SANDBOX` 把进程从 `u:r:debug_hap:s0` 换到 `u:r:develop_tools_debug_hap:s0`，
> 于是能 exec 用户的 `brew`/`node`、能穿符号链接；数据目录没搬，无需迁移。

- `src/main/cli/*` → **`src/core/cli/*`**（架构边界：server 不得 import main），
  `src/main/index.ts` / `src/main/ipc/commands.ts` 改用 `@core/cli/…`；
- 新增 `src/server/cli-tool-runtime.ts`：按用户目录构造 `CliToolService`
  （HOME/SHELL/PATH/neutralDir，`directInstallSupported: true`）；
- `Queries.GetCliToolStatus` 改为真实探测；`Commands.InstallCliTool` 真的执行
  `npm install -g @motrix/cli@latest`（复用 Electron 同一套实现，300s 超时 + 失败原因归类）；
- 宿主注入 `MOTRIX_CLI_DETECT=1` / `MOTRIX_USER_HOME`；删掉 r61 的只读检测模块；
- 本机自测：`phase=ready`、`capability=direct`、`nodeVersion=26.12.0`、npm/pnpm 可用。
- 版本 `2.4.5.63` / `240500063`；徽章 `HarmonyOS Port r63`。

## r62 · CUSTOM_SANDBOX 已获批 + 动态沙箱/exec 探针（2026-11-27）

> `CUSTOM_SANDBOX` 的 ACL 随 DevEco 自动签名**直接下发**（profile 里 4 条 ACL 齐全），
> 因此本轮出探针包验证两件事：动态沙箱是否自动生效、自签 ELF 能否 exec。

- `module.json5` 新增 `ohos.permission.CUSTOM_SANDBOX` 标记块（已解注，仅用于签名申请 ACL）；
- `patch-module-permissions.mjs` 支持 `custom-sandbox`（含 enable↔disable 回环校验）；
- `string.json` 增加申请理由；`docs/BUILD.md` 权限表补一行；
- 探针：`ability-diag.log` 记录 `filesDir/cacheDir/bundleCodeDir`（判断沙箱有没有搬到用户目录）；
  `cli-probe.json` 新增 `sandbox` 段（sandboxHome/dataDir/cwd/旧 el2 目录/`~/appdata`）+ 原有 exec 探针；
  `gather-logs.sh` 会自动探测动态沙箱下的新日志路径；
- 产物 `2.4.5.62`（192,280,628 B，MD5 `b0292cf792f4a1ae939bf0c3e7694bbc`）。

## r61 · 命令行工具真实检测 + BitFun 机制对照（2026-11-27）

> r60 真机结论：能读用户目录真实文件、**能写 `~/.harmonybrew/bin`**、不能 exec 用户二进制。

- 新增 `src/server/cli-tool-detect.ts`（只读）：走真实路径读 `@motrix/cli` 的
  `package.json`（版本 + bin 入口），并统计 `Cellar` formula 数与全局 npm 包数；
- `Queries.GetCliToolStatus` 在宿主注入 `MOTRIX_CLI_NPM_PREFIX` 时返回真实状态：
  已安装 → `installed` + 版本 + 入口；未安装 → `manual-only` + 可复制的 npm 命令 + 端侧限制说明；
- 宿主注入 `MOTRIX_CLI_NPM_PREFIX` / `MOTRIX_CLI_BREW_PREFIX`（均指 `~/.harmonybrew`）；
- **BitFun 对照**（读源码）：它 `which` + 读 `.zshrc` 反推 brew 前缀做检测，
  **真的 spawn** `~/.harmonybrew/bin/brew` 与 `bin/node npm-cli.js install -g` 做安装，
  并额外声明 `CUSTOM_SANDBOX`（动态沙箱）。我们卡在 ELF 签名（自签 → EPERM）与 symlink 沙箱策略，
  所以先做"检测 + 手动安装命令"；应用内安装只能走"自己下载 npm tarball 解包"这条纯文件路线。
- 版本 `2.4.5.61` / `240500061`；徽章 `HarmonyOS Port r61`。

## r60 · CLI 集成可行性定论 + 写/枚举探针（2026-11-27）

> r59 日志证明：`READ_WRITE_USER_FILE` 生效，但 symlink 与 exec 是两条独立的平台策略。

- **能读**：`Homebrew/bin/brew`、`Cellar/node/.../node`、`~/.npmrc` 都能 `open`（真实路径）；
  `Cellar` 88 个 formula、`lib/node_modules` 7 个全局包、`bin` 539 个命令名都可枚举。
- **不能跟 symlink**：`~/.harmonybrew/bin/*` 是 symlink，`lstat/realpath/open` 一律 `EACCES`；
  必须走真实路径。
- **不能 exec**：harmonybrew 的 `node` 是 `self-sign`，应用域 exec → `EPERM`（只有本应用证书
  签名的 ELF 才能执行，见 RUNTIME.md）；`brew` 脚本 shebang 是 `#!/usr/bin/zsh -pu`，
  而 `/usr/bin/zsh` 在应用命名空间里 `ENOENT`。
- **r60 新增探针**：`userFile.write.*`（用户目录 / harmonybrew/bin / ~/npm/bin 的建删文件）、
  `userFile.shells`（7 个候选 shell 的可达性）、`userFile.installed.*`（formula / npm 包 / 命令名全量）。
  这决定 CLI 集成走「写 shell 垫片 + 只读检测」还是「只读检测 + 复制命令」。
- 版本 `2.4.5.60` / `240500060`；徽章 `HarmonyOS Port r60`。

## r59 · ACL 生效但文件打不开：symlink/realpath/group 深层探针（2026-11-27）

> r58 aclprobe 真机日志：`READ_WRITE_USER_FILE` 让目录可读（用户目录 170 项、harmonybrew/bin 539 项），
> 但 `brew`（symlink）、`brew node`（symlink）仍是 EACCES，spawn 也失败。

- 新增 `linkProbe`：对 `brew`/`node` 的 symlink 与真实路径分别输出 `lstat` / `readlink` /
  `realpath` / `open`（含 errno 与文件头）；
- 新增 `userFile.groups` / `uid` / `gid`，确认应用进程是否在 `file_manager` 组（文件 mode 770）；
- spawn 增加真实路径（绕过 symlink）：`brewNodeReal` / `brewReal` / `brewRealViaSh`；
- 结论分支：realpath 能读 ⇒ CLI 检测可行（exec 另说）；全部 EACCES ⇒ 只能"复制安装命令"。
- 版本 `2.4.5.59` / `240500059`；徽章 `HarmonyOS Port r59`。

## r58 · r57 收尾 + READ_WRITE_USER_FILE 权限探针（2026-11-27）

> 目标是把集成里的「命令行工具」往 BitFun 的做法推进：先确认端侧能不能看到/执行用户目录下的
> Harmonybrew / npm。r58 加入受限权限声明开关与探针，等 ACL 下发后再出探针包。

- **权限开关**：`module.json5` 增加 `MOTRIX_USER_FILE_PERMISSION` 标记块（默认注释）；
  `scripts/patch-module-permissions.mjs` 支持 `jit` / `user-file` 两块；
  `build-hap.sh` 支持 `MOTRIX_ENABLE_USER_FILE_PERMISSION=1`（构建前解注、结束还原；没 ACL 时声明会装不上）。
- **探针**：`cli-probe.json` 新增 `userFile` 段——用户目录、`.harmonybrew`、`brew` 脚本、
  `brew node`、`/usr/bin/zsh` 的目录/文件可读性，以及前 3 行内容；配合原有 spawn 结果，
  可直接判断「没权限 / 有权限但 exec 被拒 / 完全可用」。
- **gather-logs 假成功修复**（r57 已改，r58 继承）：拉文件前先删本地旧副本。
- 版本 `2.4.5.58` / `240500058`；徽章 `HarmonyOS Port r58`。

## r57 · 开屏改成系统 logo → m·o 字标 + 扩展配对码显示（2026-11-27）

> r56 真机两件事：开屏"空前地长"（实际 12.3s）；扩展点配对，Motrix 没有 PIN 弹窗。

- **开屏 12s**：r56 把撤遮罩判据改成"渲染层挂载"，但 `runJavaScript` 轮询 `html.mtx-booting`
  一直等不到（100 次超时才放行）。r57 恢复 onPageEnd 撤遮罩，并按维护者定义改成：
  ① 系统增强启动页 app logo → ② ArkUI 遮罩 m·o 字标（112×25/.85）→ ③ 网页 `#renderer-boot`
  同一个字标（注入 CSS 放大到 112×25/.85）。②→③ 同尺寸同透明度，拼接成一段字标 loading。
- **配对无 PIN**：r56 的 `operatorDelivery=local` 下服务端会丢弃扩展配对事件，Web UI 收不到码。
  宿主补 `MOTRIX_PUBLIC_URL=http://127.0.0.1:<port>` + `MOTRIX_ALLOW_INSECURE_OPERATOR_HTTP=1`，
  `operatorDelivery` 变 `web`，配对提示与 8 位配对码通过事件流显示在窗口里（回环 HTTP 安全，公网仍只认 HTTPS）。
- 版本 `2.4.5.57` / `240500057`；徽章 `HarmonyOS Port r57`。

## r56 · 开屏三段跳 / 扩展桥端口 / 托盘面板减高（2026-11-27）

> r55 真机反馈三件事：开屏先大 logo 再小 logo 再 m·o 字标；集成卡片显示"扩展通道还没启动"；
> 托盘左键面板的下载任务卡太高（没任务时也占一大块）。

- **开屏**：系统启动页改用增强启动页（`startWindow` profile + 整窗背景图），与 ArkUI 遮罩
  共用 `splash_background.png`（1200×800，logo 已合成，浅/深两套）⇒ ①→② 无跳变；
  遮罩撤除从 `onPageEnd` 推迟到"React 真正挂载"（轮询 `html.mtx-booting`，12s 兜底），
  并在鸿蒙壳隐藏网页自带的 `#renderer-boot` 字标。图片由 `scripts/make-splash-assets.mjs` 生成。
- **扩展桥**：r55 用 16801..16806 选端口，真机上 16801 被占后选中 16802，随后 aria2 引擎
  也顺延到 16802 ⇒ `EADDRINUSE`，整个 MDXP 桥启动失败。r56 候选改为 `17891..17896`，
  避开 aria2 RPC 的 16800+20 顺延段。
- **托盘面板**：`PANEL_HEIGHT` 880 → 740，下载任务列表约缩到原来的 2/3。
- **CLI 探测**：失败原因写进 `node-output.log`，`gather-logs.sh` 增加 `cli-probe.json`；
  并补了 `zsh`/带 brew 环境变量的 spawn 探测（对齐 BitFun 的调用方式）。
- 版本 `2.4.5.56` / `240500056`；徽章 `HarmonyOS Port r56`。

## r55 · 浏览器扩展通道打通 + CLI 环境探测（2026-11-27）

> 维护者确认华为浏览器 / 海泰浏览器都能装 Chromium 扩展；本轮把端侧的扩展通道真正打开，
> 同时把“能不能像 BitFun 那样调用户的 brew/npm”做成一份只读探测报告（cli-probe.json）。

- **扩展通道**：宿主不再把 `MOTRIX_MDXP_PORT` 置 0，而是抢 `16801…16806` 里的空闲端口，
  同时设 `MOTRIX_MDXP_HOST=127.0.0.1`、`MOTRIX_REMOTE_EXTENSION_ENABLED=1`、
  `MOTRIX_REMOTE_EXTENSION_PUBLIC_URL=ws://127.0.0.1:<port>`；服务端据此打开远程扩展面，
  集成卡片从“扩展配对不可用”变成可用的扩展管理界面。
- **鸿蒙连接提示**：新增 `HarmonyExtensionHint`，显示实际连接地址 `ws://127.0.0.1:<port>`
  与三步配对说明（装 Chromium 版扩展 → 添加远程服务器 → 输入 8 位配对码），并提醒
  开发者模式加载的扩展要先在「可信扩展」里加 ID。
- **CLI 探测**：宿主 ready 后 20s 写 `cli-probe.json`（brew/npm 目录可见性 + spawn 结果），
  为 r56 的命令行工具集成提供真机依据（BitFun 的做法是直接 spawn harmonybrew 的 brew/node）。
- 版本 `2.4.5.55` / `240500055`；徽章 `HarmonyOS Port r55`。

## r54 · 界面细节收尾：隐藏更新 / 徽章对齐 / 单色托盘 / 开屏 logo / 自启跳转（2026-11-26）

> 收敛阶段的一轮「观感与入口」小改，不动下载逻辑。

- **关于页隐藏更新**：鸿蒙壳里「检查更新」区域与「自动检查更新」开关整块不渲染，
  也不再向 server 查询更新状态（上游 web 形态点它会 500，白跑 RPC）。
- **徽章对齐**：`HarmonyOS Port rNN` 与 `2.4.5` 原来按文字基线排，药丸看起来偏下；
  改为同一行内 `items-center` 居中对齐。
- **托盘单色图标**：按华为 `StatusBarIcon` 规范改为 `rawfile/tray_white.svg`（纯白）/
  `tray_black.svg`（纯黑）24vp×24vp 自适应填充；读不到时退回彩色 startIcon 兜底。
- **开屏只留 logo**（Clash 风格）：删掉转圈与「正在启动内核 / 等待引擎 / 载入界面」文案，
  居中 112vp 图标；错误页保持原样。
- **开机自启改成跳转按钮**：上游确实有开关，但鸿蒙只给查询、不给设置 ⇒
  关于页提示删除，设置 → 通用新增「登录时启动」行：状态（已开启/未开启/设备不支持）+
  「打开系统设置」按钮（`motrix-action://autostart`，壳按 应用详情页 → 应用与元服务 → 设置首页 依次降级）。
- 版本 `2.4.5.54` / `240500054`；徽章 `HarmonyOS Port r54`。

## r53 · 插件"需要处理"红标自愈 + 日志时间改本地时区（2026-11-26）

> 真机反馈两件事：①Smart Link 插件页一直挂"需要处理 / 2 个错误"，清日志没用；
> ②插件日志与 arkts 诊断日志的时间比本地早 8 小时。两者都是上游行为，本轮修掉。

- **红标根因**：插件错误计数存在 `plugin_state` 表，上游只有 `recordError`、**没有任何
  `clearError` 调用方** ⇒ `errorCount` 只增不减；那 2 个错误来自 r50 的
  `plugin.hook.concurrent_protocol_violation`（hook 10s 超时后迟到的 exit 被丢弃的协议噪声）。
  · r53：该 code 不再计入插件错误（只记 warn 日志）；
  · r53：插件**激活成功时清零历史错误**（自愈）——升级后重启一次，红标即消失。
- **时间显示**：上游插件日志用 `toISOString()`（UTC）显示（`plugin-log-row.formatTs`），
  ArkTS 侧 `arkts-diag.log` / `ability-diag.log` 也用了 `toISOString().slice(11,23)`，
  于是北京时间比本地早 8 小时（时间戳 epoch 本身是对的，只是显示格式）。
  · r53：插件日志行、ArkTS 两处诊断日志全部改为**本地时区**显示（HH:MM:SS.mmm）。
- 版本 `2.4.5.53` / `240500053`；徽章 `HarmonyOS Port r53`。

## r52 · 补上官方内置插件（修"插件市场装不上"的真因）（2026-11-26）

> 真机反馈"两个插件下载不下来" → 实为 **官方内置插件**（`motrix.filename-template` 文件名模板、
> `motrix.url-resolver` URL 解析器）。上游把这些 hook 标为 official builtin，**不允许从市场安装**
> （`plugin.install.official_builtin_hook`），必须随应用提供；而我们的构建此前从未跑过
> `fetch-builtins`，`builtin-plugins/` 一直是空目录 ⇒ UI 显示"未安装"、点安装又报错。

- **打包官方内置插件**：新增 `scripts/fetch-builtins.mjs` 包装器——
  上游脚本在本机用 undici fetch 下 GitHub Release 资产会一路 `fetch failed`，
  但 Node 原生 fetch 抓同一资产是 200；于是先用原生 fetch 下到 `build/builtin-artifacts/`（缓存，
  lockfile 变化才重下），再以 `MOTRIX_BUILTIN_ARTIFACT_DIR` 交给上游脚本做
  **sha256 + Ed25519 签名校验**与解包。当前内置两个插件：
  `motrix.filename-template@1.1.1`、`motrix.url-resolver@1.0.0`（均 "sig verified"）。
- HAP 内新增 `resources/resfile/app/builtin-plugins/…`；宿主已通过 `MOTRIX_BUILTIN_PLUGIN_DIR`
  指过去，registry 会按 builtin 扫描 ⇒ 插件页显示"已安装"，不再需要/不应点"安装"。
- 版本 `2.4.5.52` / `240500052`；徽章 `HarmonyOS Port r52`。

## r51 · 插件健壮化 + JIT 下退回原生网络栈 + 签名口令自动同步（2026-11-26）

> 真机 r50 暴露三件事：①插件沙箱真的能跑（JIT 生效），②**慢插件 hook 超时会 abort 任务创建**，
> ③启动时激活插件让冷启动 +479ms；另有"两个插件下载不下来"待查。

- **JIT 模式下不再安装 jitless 网络垫片**（重要）：r50 仍无条件用纯 JS `fetch/Headers/WebSocket`
  覆盖全局。服务端 `plugin-http-client` 明确用 undici（`Agent/ProxyAgent/fetch`），却拿的是我们
  被替换过的全局 `Headers` ⇒ 插件市场/插件下载这类请求容易出奇怪失败。现在：
  `typeof WebAssembly !== 'undefined'` 时不装任何 shim，直接用 Node 原生 undici；
  jitless 时照旧装（那套 shim 本来就是为 undici-wasm 炸掉准备的）。
- **hook 超时改为 fail-open**：超时（`plugin.hook.timeout` / `timed out after Nms`）≠ 插件明确拒绝。
  以前 role=resolve/post-process 超时会让整条任务链 abort（r50 真机：smart-link 解析 GitHub 仓库页
  超 10s ⇒ 任务创建 500）。现在丢掉该插件的改动、任务继续，只留 warn。
- **启动期插件激活移出关键路径**：`pluginActivation.dispatch({kind:'startup'})` 从 listen 之前
  挪到 listen 之后异步执行（r50 实测启动激活 ~479ms）；任务/命令触发时仍会按需激活。
- **签名口令自动同步**：DevEco 重新自动签名会换密钥库口令，本地 `build-profile.local.json5`
  的旧密文对不上新 p12（`KEYSTORE_PASSWORD_ERROR -115`，本轮踩到）。新增
  `scripts/refresh-local-signing.mjs`（从 `.hvigor/outputs/sync/output.json` 读最新密文），
  `apply-local-signing.sh` 构建前自动调用。
- **RPC 命令失败补日志**：`command:installPlugin` 等返回 500 时，除了 renderer 看到错误，
  node-output.log 里现在有 `[rpc] command failed <channel> <原因>`（fastify 请求日志可能被关掉）。
- 版本 `2.4.5.51` / `240500051`；徽章 `HarmonyOS Port r51`。

## r50 · JIT 正式启用（受限 ACL 已到位，V8 JIT / WebAssembly 恢复）（2026-11-26）

> 维护者在 DevEco 重新自动签名后，调试 profile 的 `acls.allowed-acls` 已包含
> `ohos.permission.kernel.ALLOW_WRITABLE_CODE_MEMORY`（与 `ALLOW_EXTERNAL_NATIVE_CODE` 并列）——
> 即官方受限权限已对本应用生效（无需再等 3 个工作日审核）。

- **JIT 打开**：r49 的探针驱动逻辑即刻生效 —— `probeExecMemory()` 返回 true ⇒ Node 不再带 `--jitless`，
  V8 JIT 与 **`WebAssembly` 恢复可用**；上游 QuickJS 插件沙箱（快速 JS 引擎 wasm）原样工作。
- **插件运行时**：注入渲染层的 `pluginRuntime` 自动变为 `'ready'` ⇒ 插件页不再显示"端侧不可用"横幅，
  已安装的插件可以真正激活；server 侧 r47 的 fail-open 兜底保留（插件坏了也不会拖垮下载）。
- **清单声明策略**：`module.json5` 的受限权限声明改为**跟随文件状态**（r50 起仓库默认**已声明**，因为 ACL 已具备）；
  `build-hap.sh` 默认不再擅自改动；`MOTRIX_ENABLE_JIT_PERMISSION=1` 仍可用于"仓库注释态临时解注出包"。
- **降级路径不变**：用户开启「坚盾守护模式」时内核拒绝可执行内存 → 探针 false → 自动回退 `--jitless`，不闪退。
- 版本 `2.4.5.50` / `240500050`；徽章 `HarmonyOS Port r50`。

## r49 · 引擎启动快连 + JIT 受限权限就绪（探针驱动、可降级）（2026-11-26）

> 开发者 AI 确认：**匿名内存可执行是内核级管控**（`EINVAL` 就是官方预期），合法途径只有受限 ACL
> `ohos.permission.kernel.ALLOW_WRITABLE_CODE_MEMORY`，官方可申请场景正是「应用内置 JavaScript
> 虚拟机（V8 等）」——本项目完全匹配；PC/2in1 支持、个人实名开发者可申请、约 3 个工作日。
> 拿到 ACL 后本进程即可 JIT/WASM，于是本版把 JIT 做成**探针驱动 + 可降级**，权限到位即自动生效。

- **引擎启动快 ~450ms**：`aria2-rpc-client.connect()` 的重试退避从固定 `500ms` 改成
  前快后慢 `20/40/80/160/250ms` 再 500ms 封顶。r48 真机 `boot:` 日志显示引擎启动 **663ms**，
  其中 `engine start stage slow: stage=rpc ms=515` —— 就是死等 500ms 造成的。
- **JIT 探针驱动（自动降级）**：原生新增 `probeExecMemory()`（NAPI）；`MotrixHost.start()` 先探针
  再决定 argv —— 可执行内存可用 ⇒ 不带 `--jitless`（V8 JIT + `WebAssembly` 可用）；
  不可用（含用户开启**坚盾守护模式**）⇒ 回退 `--jitless`，功能不受影响、不闪退。
- **插件运行时状态动态化**：注入渲染层的 `pluginRuntime` 由 `isJitAvailable()` 决定，
  JIT 可用时插件页不再显示"端侧不可用"横幅、上游 QuickJS 沙箱原样工作；
  不可用时横幅 + server 侧 fail-open 兜底（r47）保持不变。
- **受限权限构建开关**：`module.json5` 增加带标记的注释块 + `scripts/patch-module-permissions.mjs`
  （enable/disable/status，round-trip 精确）。拿到 ACL 后用
  `MOTRIX_ENABLE_JIT_PERMISSION=1 sh scripts/build-hap.sh` 构建：临时解注 → hvigor → 自动还原。
  **默认不声明**（没 ACL 声明会让安装失败）。
- 版本 `2.4.5.49` / `240500049`；徽章 `HarmonyOS Port r49`。

## r48 · 冷启动优化（并行启动 + 不等引擎 + 启动耗时细分）（2026-11-26）

> 目标：缩短"点图标 → 仪表板可用"。r47 基线：宿主 ready **2500ms**，启动到首个可用画面约 4.7s。

- **宿主不再等引擎就绪**（最大的结构性改动）：
  上游 `/healthz` 只有 `accepting && engine Ready` 才回 200；旧实现为了这个 200 把**引擎启动**
  也算进宿主关键路径。现在只等"HTTP 入口应答"（200 或 **503** 都算端口已通），
  UI 先加载、引擎状态由事件流更新为"启动中 → 就绪"（r45 起引擎状态已是单例 store，本来就支持）。
  新增启动阶段 `http_listening`（记录 healthz 状态与等待毫秒）。
- **spawn 诊断挪出关键路径**：`spawn-probe.json` 那 5 个 `spawnSync`（约 200ms）以前挡在
  `import server` 之前；现在推迟到 ready 之后 20s 再跑（纯诊断，不参与任何判据）。
  → r47 的 `preflight 247ms` 应基本消失。
- **healthz 轮询 300ms → 60ms**：端口一通就继续，少等一个轮询周期。
- **宿主提前启动 + ArkWeb 预热（并行）**：
  · `EntryAbility.onWindowStageCreate` 里（loadContent 之前）就 `preStartHost()`，
    Node 启动与窗口/页面初始化并行；`Index` 只 await 同一个 Promise（新增 `runtime/HostBoot.ets`）。
  · Web 组件**从第一帧就以 `about:blank` 存在**，ArkWeb 内核预热与 Node 启动并行；
    宿主 ready 后再 `loadUrl` 到真实 UI（`onPageEnd` 已加"预热页不算就绪"的保护）。
- **启动耗时细分**：`server/index.ts` 在 `startServer()` 内加 `boot:` 日志（`startServer-entry` →
  `geoip-started` → `plugin-activation-done` → `proxy-applied` → `engine-start-before/done` →
  `session-restored` → `startup-recovery-done` → `http-listening`，每行带 `elapsedMs`）。
  下一轮按这份细分削服务端启动（listen 之前的 1000ms+ 是大头）。
- 版本：`2.4.5.48` / `versionCode 240500048`；徽章 `HarmonyOS Port r48`（见 Index.ets）。

## r47 · 版本号方案 + 插件安全降级 + W^X 探针 + 出包自检（2026-11-26）

> 真机验证：待测。产物 `2.4.5.47`（versionCode `240500047`）。

- **版本号方案（项目作者定）**：`versionCode = 上游 2405 + 占位 00 + 轮次 047`（`240500047`），
  `versionName = 2.4.5.47`；轮次到三位数后占位让一位（r101 → `24050101`）。
  写进 `AppScope/app.json5` 注释，后续每轮只改这两处。
- **插件运行时安全降级（修一个真 bug）**：真机日志实证，装插件后**HTTP 任务直接失败**——
  `plugin chain aborted: ashkan4472.folder-categories: WebAssembly is not defined`。
  现在 `WebAssembly === undefined` 时：
  · `ActivationDispatcher.dispatch` 跳过激活（告警只记一次，不刷屏）；
  · `abortsChainOnFailure` 降级为 **fail-open**：critical 角色插件失败也不再 abort 任务链；
  · 插件页顶部显示横幅（中英双语）：端侧插件沙箱不可用、插件保留但不激活、下载不受影响。
  这样"插件坏"不再拖垮下载功能，也不影响后续换运行时方案。
- **W^X 探针**：`motrixhost.so` 在起 Node 之前试 `mmap(RW) → mprotect(RX)` 与 `mmap(RWX)`，
  结果写 `<dataDir>/wx-probe.json` 并打 hilog `MOTRIX-WX`。这是判断"能否放开 JIT
  （从而让上游 QuickJS 插件沙箱原样可用）"的**唯一判据**——本机实验已证明 libnode 本身支持
  JIT/WASM（不带 `--jitless` 时 `quickjs-emscripten` 能正常 eval），只剩设备域策略未知。
- **出包自检脚本** `scripts/verify-hap.mjs`：一次校验签名、6 个原生件、可执行文件 `.bin` 后缀、
  `main.mjs` 与源码一致、`node_modules`/renderer 产物、`module.json` 版本号与 `ets` 轮次串。
- **上游对照结论**：上游**没有**"打开数据目录"入口，也**没有**用户可见的备份功能
  （任务列表备份只用于导入流程）⇒ 按项目作者要求**不新增**，数据目录保持现状。

## r46 · HAP 减 11.5MB + 启动阶段细分 + Dock 进度重试（2026-11-26）

> 真机验证：2026-11-26 **通过**（项目作者装包后确认可用）。产物 191,994,335 B，MD5 `51a7876508945ebff2bc53b0814564da`。

打包与诊断，不改变下载/引擎行为。

- **HAP 减体积（-11.5MB）**：`resfile/app/bin/{aria2c,motrix-finalize-fs}` 不再随包
  （端侧执行的是 `entry/libs/arm64-v8a/*.bin`，`resfile` 那份纯重复）；
  `build-hap.sh` 第 4 步改为签 `build/bin` 的源文件，`spawn-probe` 不再为不存在的
  resfile 副本记一条无意义 ENOENT。需要旧布局时 `MOTRIX_RESFILE_BIN=1`。
- **启动阶段细分**：宿主在 `boot-stage.json` 的 `stages[]` 里新增
  `server_imported` / `server_healthy` / `operator_token` / `session_cookie` /
  `platform_restore`，下一轮冷启动优化直接看哪一步吃掉时间。
- **Dock 进度条重试**：`TaskbarProgress` 原来先更新 `lastKey` 再推送，导致
  `1020210010`（启动早期快捷栏图标还没出现）这类瞬时失败后进度条**再也不刷新**；
  改为推送成功才记 `lastKey`，失败下一 tick 重试，连续 5 次才放弃。
- 恢复 `scripts/gather-logs.sh`（r44 回档时被删）：用户在自己终端一条命令拉全部诊断文件。
- 关于页徽章：`HarmonyOS Port r46`

## r45 · 引擎状态单例 store（修"切页回仪表板卡在引擎启动中"）（2026-11-26）

只动渲染层的状态读取方式，**不动**服务端、不新增任何"快速重试"。

- `useEngineDisplayStatus` 从"每个挂载实例各自读"改为**模块级单例 store**
  （`src/renderer/hooks/use-engine-display-status.ts`）：
  - 全局一份快照：切页/重挂载立刻拿到上次确认过的状态，**不再从 `starting` 起步闪一下；
    曾经确认过 `ready` 的，即使后续读失败也保持 `ready`**（这是原来卡住的直接原因：
    首个读超时 + 引擎状态没有变化 ⇒ 事件流不再推送 ⇒ 一直停在启动中）
  - 全局最多 **1 条在飞读请求**（coalescer + trailing），修掉"一次挂载 4 个窗口面
    × 2 条读 = 8 条并发"把 ArkWeb 6 条连接池压满的问题
  - 失败退避 5s→10s→20s→30s（带抖动）；**从未确认过引擎时 5s 兜底**，保证冷启动自愈；
    ※ 明确禁止毫秒级快速重试（r43 事故的根因）
  - 事件流 `EngineStateChanged` 仍是主通道（即时、权威），轮询降级为兜底：
    连接正常时 60s，断线 10s；`GetSettings` 只在首次/设置变更时读
  - 会话锁定/epoch 变更会清空快照并使旧响应失效（`sessionGeneration`），
    引擎事件只失效引擎读（`engineGeneration`），不会误伤在飞的设置读
- `http-ws.ts` 增加**只读网络诊断**（仅鸿蒙壳、每类最多 12 行）：
  - `[motrix] query burst: N reads in flight before <channel>`（发起时已有 ≥5 条在飞）
  - `[motrix] slow query <channel> <ms>`（单条读 ≥3s）
  - 目的：下一轮真机日志直接判定"连接池饱和"与"哪条查询慢"，不再靠猜
- 单元测试：`use-engine-display-status.test.tsx` 8 项全部通过（改了 2 项断言，
  新增 1 项"读失败不回退已确认状态"）；相关 dashboard/downloads 70 项测试全通过
- 关于页徽章：`HarmonyOS Port r45`

## r44 · 回到 r38 基线上的 A+C 小批（2026-11-26 15:05）

在 r38 的稳定基线上，只加"不改任何网络/状态行为"的改动：

- **A（零行为风险）**
  - 关于页：`HarmonyOS Port r44` 徽章 + 开机自启提示（鸿蒙只给查询、不给设置）
  - `boot-stage.json` 记录完整启动阶段时间线（`stages[]` + 每步 deltaMs）
  - 仓库：签名物料从 `build-profile.json5` 移除（改占位符），本机真实物料放
    `build-profile.local.json5`（gitignore），构建前跑 `scripts/apply-local-signing.sh`
  - 仓库历史清理：移除误提交的 `.bitfun/`（IDE 缓存，7.9MB）与历史里的签名物料串
- **C（入口）**：只隐藏「完成后关机」入口；插件 / 集成卡片 / 应用内更新**保持可见**（r38 原样）
- **不动**：状态查询/重试、HAP 体积、仪表板逻辑 —— 这些等后续单独小批再上

> 上一版 r43 的"无法连接服务器"教训：任何"失败快速重试"都必须先限制并发，
> 否则会把 ArkWeb 对同一 host 的 6 条连接池塞满，连带 event-ticket 一起死。

## 回档：源码回到 r38（2026-11-26 14:35）

r39~r43 的改动（入口收敛 / HAP 减体积 / 关于页徽章与自启提示 / 仪表板状态缓存）**全部回退到 r38 快照**，
原因：真机上出现"前端无法连接服务器"，排查日志（node-output.log 948 次 `NetworkTransactionTimeout`、
arkts-diag `signal timed out`）指向 **系统代理/梯子劫持了 127.0.0.1**，
与这些改动无直接关系，但为保证可用先回退到已验证版本。

保留（非功能性）：
- `scripts/sign-elf-appcert.mjs` 的 `.profile` strip 修复（否则重复构建会签名失败）
- `docs/RELEASE.md`、`docs/TESTING.md` 等文档
- 仓库本身

回退后验证：重新构建的 renderer 产物 hash 与 r38 HAP 内完全一致
（`app-root-nnoPDFU1.js` / `index-X2IvZFmr.js`），versionCode 回到 1000000。

**环境注意事项（重要）**：鸿蒙上任何"系统代理/TUN 未排除 127.0.0.1"的状态都会让 ArkWeb → 本地 server
的请求超时，表现为"前端无法连接服务器"或数据不刷新。测试前请把 `127.0.0.1/32`、`::1`、`localhost`
加进代理例外，或关闭梯子。

## r43 · 入口恢复显示 + 仪表板"引擎启动中"卡住修复

- **入口恢复**：插件 / 集成卡片 / 应用内更新重新显示（仅保留「完成后关机」隐藏）——
  维护者要再尝试适配这些能力，先不藏
- **修复"切页回仪表板显示引擎启动中、页头按钮消失"**：
  - `useEngineDisplayStatus` 增加**模块级最后一次状态缓存**：dashboard 重挂载立刻显示上次 known-good 状态，
    不再从默认 `starting` 起步
  - 查询失败时 **1.5 秒快速重试**（最多 2 次告警），不再等 30 秒轮询
  - 失败打 `[motrix] engine status read failed` 到 web-console（arkts-diag 可见）
  - dashboard 挂载打印 `[motrix] dashboard mounted`，便于下次日志定位

## r42 · 关于页"开机自启"提示 + 日志收集脚本

- 关于页在 HarmonyOS 下多一行提示：**「开机自启：HarmonyOS 不允许三方应用自行设置，请在设置→应用启动管理里允许 Motrix」**
  （鸿蒙只给 `autoStartupManager` 查询能力，见 `docs/RUNTIME.md`；之前用户无处得知）
- 新增 `scripts/gather-logs.sh`：在用户系统终端一条命令把 6 个诊断文件拉到本地 `logs/`
- 文案走 i18n（en-US / zh-CN），其它语言 fallback 英文

## r41 · 关于页"移植轮次"徽章 + 启动时间线

- 关于页版本号旁新增 **`HarmonyOS Port rNN`**（当前轮次为 r42） 徽章：原生壳注入 `__MOTRIX_PLATFORM__.portVersion`，
  用户一眼能确认装的是哪一版移植（也方便排查"装的是不是最新包"）
- `boot-stage.json` 从"只记最后一步"改为记录**完整阶段时间线**（`stages[]`，含每步相对启动的 deltaMs），
  冷启动优化时可以直接看每一步耗时
- 新增 `docs/RELEASE.md`（发布/装机/合规清单）与 `docs/TESTING.md`（真机测试方法）

## r39 / r40 · 入口收敛 + 体积与启动优化

**入口收敛**（把「平台能力不可用」的入口收起来，而不是让用户点进去看到"不可用"）：

- 侧边栏隐藏「插件」入口（`--jitless` 下无 WebAssembly，QuickJS 不可用）
- 设置页隐藏「集成」卡片（浏览器扩展 / CLI / AppImage / 媒体工具 / 系统协议端侧都不可用；
  协议关联由原生 skills + 自定义 UTD 实现，不需要用户设置）
- 下载页统计栏隐藏「完成后关机」菜单（Electron 主进程专属）
- 关于页隐藏应用内更新（含自动更新开关）
- 判定方式：`isHarmonyShell()`（原生壳会注入 `window.__MOTRIX_PLATFORM__`）
- 重新构建了 `vendor/motrix/dist/renderer-web`（只有渲染层改动，服务端未动）

**体积与启动**：

- **HAP 203.5MB → 192.0MB（-11.5MB）**：不再把 `aria2c` / `motrix-finalize-fs` 塞进
  `resfile/app/bin` 重复存放；端侧执行副本仍在 `entry/libs/arm64-v8a/*.bin`（libs 优先解析）
- 启动诊断探针（4~5 次 `spawnSync`）从启动链路改为 ready 之后延迟 8 秒执行，少占用首屏时间
- `versionCode` 改为「1000000 + 轮次号」（r39 ⇒ 1000039）
- 修复重复构建时 `.profile section already exists` 的签名失败（先 strip 旧签名段再签）
- 删除废弃 HNP 方案目录与脚本

## r38 · 托盘面板：固定排序 / 顶部标题行移除

- 任务列表改为按 `createdAt` 倒序固定排序（新任务在上，暂停/继续/完成都不换位）
- 面板去掉顶部「Motrix + 就绪」行，引擎状态移到底部「打开 Motrix」右侧
- 系统托盘标题 / 悬停提示：「Motrix 下载器」→「Motrix」

## r37 · 托盘面板：三行任务行 + 实时性修复

- **修复面板数据不刷新**：ArkUI `@Builder` 参数按值传递，速度/计数等变化值改为内联渲染；
  `ForEach` key 补全所有显示字段（否则速度变化但百分比不变时行不重建）
- 任务行改为三行：文件名 / 进度条 / 进度文案
- 动作按钮改用官方 `Button(Circle)`（`padding(0)` 修图标偏移）；图标统一主文字色
- 已完成/出错任务提供「圆环箭头 = 重新下载」（`retryTasks`）

## r36 · 托盘面板：按钮与百分比修正

- 修正百分比显示：上游 `task.progress` 是 0~1 比例，宿主统一换算为 0~100 并保留 1 位小数
- 按钮与文案间距、圆钮尺寸、进度条状态色（进行中/暂停/完成/出错）
- 重试命令链路（面板 → 文件队列 → 宿主 RPC）

## r35 · 深链与文件关联 + 面板视觉修正

- 注册 `magnet:` scheme；自定义 UTD `com.lyldeer.motrix.torrent` + `linkFeature: FileOpen`
  让 `.torrent` 出现在「打开方式」
- `EntryAbility.handleDeepLink`（冷启动 onCreate / 热启动 onNewWant）→ 深链命令队列 →
  宿主 `addMagnetTask` / `addTorrentTask`（种子文件转 base64，导入副本用完即删）
- 托盘面板卡片改由带左右 padding 的容器承载（修复 `width(100%) + margin` 溢出导致的"贴边"）
- 面板配色按 Clash 鸿蒙版数值重写（玻璃模式：面板全透明、卡片白/黑 10%；含透明失败实色兜底）

## r32 · 托盘常驻 + 左键面板 v1 + Dock 进度条 + 孤儿清理

- 关窗 = 收进托盘：`windowStageClose` 拦截 → `hideAbility()`（前置：`BackGroundAbility` 挂靠状态栏）
- 托盘左键弹 `StatusBarViewExtensionAbility` ArkUI 面板；右键菜单「打开 / 下载任务 / 通知 / 设置」
- Dock 图标进度条：`quickBarManager`（`SET_ABILITY_INSTANCE_INFO` 权限，2 秒节流，四态）
- 启动时扫 `/proc` 清理上次残留的 `aria2c.bin` / `motrix-finalize-fs.bin`
- 数据交换用文件桥：`tray-state.json`（宿主每秒写）+ `tray-cmd.jsonl`（面板写、宿主执行）

## r18 ~ r31 · 体验与稳定性打磨（bug 修复线）

- 启动链路：卡在载入界面 → 页面看门狗 + 启动阶段诊断 + boot guard
- 窗口：沉浸式标题栏（隐藏系统 decor、三键下移、深色三键）、自绘拖拽条（最大化禁用）、
  窗口尺寸/位置记忆、三键避让（页头按钮 + Toast 下移，只影响页头不缩整页）
- 输入与主题：英文闪帧（注入脚本语言/主题值 + 启动遮罩）、跟随系统深浅色、中英双语
- 通知：系统通知桥（文件队列 → `notificationManager`，服务信息分类带横幅/提示音）
- 引擎：重启卡死（probe 结果缓存 + 阶段打点 + 30s 看门狗 + RPC 端口顺延）
- 拖拽/点击：拖拽条 `pointer-events:none` + document 捕获阶段判断（否则标题栏按钮收不到 mousedown）
- 关键教训：ArkTS 注入脚本里**不能出现反引号**（会提前终止模板字符串，整段注入脚本 SyntaxError）

## r1 ~ r17 · 从零到真机可用（P0）

- 路线选型：Motrix server 模式 + 端侧 Node + ArkWeb 同源加载（不走 Electron-on-OHOS）
- 硬事实验证：HAP 内 ELF 执行靠**代码签名**而非权限位；`.node` 同样需要签名；
  `spawn` 在应用沙箱可用；`--jitless` 下 WebAssembly 不可用
- 关键卡点与解法：
  - 安装失败 `9568393`：`libs/` 下可执行文件**必须带扩展名**（`aria2c.bin`），
    否则 `hap-sign-tool` 的 `IsNativeFile` 会跳过，导致签名条目数量不一致
  - `better-sqlite3` 运行期 `.node` dlopen 被拦 → 交叉编译成 `libbetter_sqlite3.so` 随 HAP 提供 + 运行期模块重定向
  - undici 的 llhttp WASM 在 `--jitless` 下炸 → 用纯 JS fetch 垫片接管
- P0 验收通过：HTTP 下载（MD5 一致）、暂停/续传/删除、设置与任务持久化、
  后台下载、通知、中英文与暗色、引擎就绪

---

## 尚未完成 / 后续计划

1. **入口收敛**：插件页、媒体工具、系统协议、检查更新、完成后关机等平台不可用入口，按鸿蒙隐藏或标注
2. **待真机点验**：限速档位、任务详情、批量操作、创建种子、Tracker 同步、代理设置等
3. **发布工程**：clean install 验证、release 签名、`versionCode` 策略、HAP 体积、冷启动优化、上游补丁管理