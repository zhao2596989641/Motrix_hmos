#!/usr/bin/env node
/**
 * 托盘左键单击行为设置门禁（r76，鸿蒙专属）。
 *
 * 上游没有这个设置：桌面端左键行为按平台固定（macOS 弹菜单；Windows/Linux 切换主窗口，
 * 见 upstream src/main/platform/tray.ts 的 tray.on('click')）。鸿蒙壳的官方接口
 * `statusBarManager.QuickOperation.abilityName` 文档写明：**传空串时点击交给
 * statusBarIconClick 事件**；非空则弹 StatusBarViewExtensionAbility 面板。
 * 所以做成设置 app.trayClickAction：
 *   panel  = 系统弹托盘面板（默认，保持 r32 起行为）
 *   window = abilityName 空串 + statusBarIconClick 回调 → 直接唤回主窗口
 *
 * 判定（静态）。用法：node scripts/check-tray-click-action.mjs
 */
import { readdirSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = (rel) => readFileSync(join(ROOT, rel), 'utf8')

const schema = read('vendor/motrix/src/shared/schemas/tray-click-action.ts')
const appSettings = read('vendor/motrix/src/shared/schemas/app-settings.ts')
const types = read('vendor/motrix/src/shared/types/settings.ts')
const formSchema = read('vendor/motrix/src/renderer/routes/settings/cards/settings-form-schemas.ts')
const dialog = read('vendor/motrix/src/renderer/routes/settings/cards/appearance-dialog.tsx')
const dialogTest = read('vendor/motrix/src/renderer/routes/settings/cards/appearance-dialog.test.tsx')
const host = read('scripts/host/main.mjs')
const bridge = read('entry/src/main/ets/runtime/TrayBridge.ets')
const tray = read('entry/src/main/ets/runtime/SystemTray.ets')
const ability = read('entry/src/main/ets/entryability/EntryAbility.ets')
const panel = read('entry/src/main/ets/pages/TrayPanel.ets')
const localeDir = join(ROOT, 'vendor/motrix/src/shared/locales')
const locales = readdirSync(localeDir).filter((f) => f.endsWith('.json'))

let fails = 0
let oks = 0
function ok(name, cond, detail) {
  if (cond) {
    oks += 1
    console.log(`  ok   ${name}`)
    return
  }
  fails += 1
  console.error(`  FAIL ${name}${detail === undefined ? '' : ' — ' + detail}`)
}

console.log('托盘左键单击行为设置（r76）')

// ── schema / 类型 ─────────────────────────────────────────────────────────────
ok('新增 tray-click-action schema（panel | window）', /z\.enum\(\['panel', 'window'\]\)/.test(schema))
ok('默认值 panel', /DEFAULT_TRAY_CLICK_ACTION: TrayClickAction = 'panel'/.test(schema))
ok('app-settings 挂上 trayClickAction（带 catch 默认）', /trayClickAction: trayClickActionSchema\.catch\(DEFAULT_TRAY_CLICK_ACTION\)/.test(appSettings))
ok('MotrixAppSettings 类型有 trayClickAction', /trayClickAction: TrayClickAction/.test(types))
ok('appearanceFormSchema 选入 trayClickAction', /trayClickAction: true/.test(formSchema))

// ── 渲染层 ───────────────────────────────────────────────────────────────────
ok('AppearanceFields 含 trayClickAction', /\|\s*'trayClickAction'/.test(dialog))
ok('DEFAULTS 含 trayClickAction', /trayClickAction: DEFAULT_APP_SETTINGS\.trayClickAction/.test(dialog))
ok('加载时回填 trayClickAction', /all\.app\.trayClickAction \?\? DEFAULTS\.trayClickAction/.test(dialog))
ok('选项：打开托盘面板 / 直接打开 Motrix', /trayClickActionPanel/.test(dialog) && /trayClickActionWindow/.test(dialog))
ok('鸿蒙专属行（isHarmony 门控）', /\{isHarmony && \(\s*<FormField[\s\S]{0,200}name="trayClickAction"/.test(dialog))
ok('前端单测覆盖左键单击设置', /Tray icon click/.test(dialogTest) && /trayClickAction: 'window'/.test(dialogTest))
ok('前端单测断言桌面端不出现该行', /queryByRole\('combobox', \{ name: 'Tray icon click' \}\)/.test(dialogTest))

// ── 宿主 / 桥 ────────────────────────────────────────────────────────────────
ok('宿主读 app.trayClickAction', /rawClick = app\.trayClickAction/.test(host))
ok('宿主白名单 panel/window', /rawClick === 'window' \|\| rawClick === 'panel' \? rawClick : 'panel'/.test(host))
ok('宿主随快照下发（...readTraySettings()）', /\.\.\.readTraySettings\(\)/.test(host))
ok('TrayBridge.TraySnapshot 带 trayClickAction 字段', /trayClickAction\?: string/.test(bridge))

// ── ArkTS ─────────────────────────────────────────────────────────────────────
ok('常量 TRAY_CLICK_PANEL / TRAY_CLICK_WINDOW', /const TRAY_CLICK_PANEL = 'panel';/.test(tray) && /const TRAY_CLICK_WINDOW = 'window';/.test(tray))
ok('normalizeClickAction 缺省 panel', /raw === TRAY_CLICK_WINDOW \? TRAY_CLICK_WINDOW : TRAY_CLICK_PANEL/.test(tray))
ok(
  'window 模式：quickOperation.abilityName 空串 + height 1',
  /if \(this\.clickAction === TRAY_CLICK_WINDOW\) \{[\s\S]{0,300}abilityName: ''/.test(tray) && /height: 1,/.test(tray)
)
ok('panel 模式：abilityName = TrayStatusBarAbility + PANEL_HEIGHT', /abilityName: 'TrayStatusBarAbility'/.test(tray) && /height: PANEL_HEIGHT/.test(tray))
ok('add() 按快照决定 clickAction 并用 buildQuickOperation()', /this\.clickAction = SystemTray\.normalizeClickAction\(/.test(tray) && /quickOperation: this\.buildQuickOperation\(\)/.test(tray))
ok('registerListeners 接收 handleIconClick 回调', /registerListeners\(\s*handleMenuCode: \(menuCode: string\) => void,\s*handleIconClick: \(\(\) => void\) \| null = null/.test(tray))
ok('onIcon 在 window 模式调 handleIconClick()', /if \(this\.clickAction === TRAY_CLICK_WINDOW\) \{[\s\S]{0,300}handleIconClick\(\)/.test(tray))
ok('轮询发现 clickAction 变化 → reapplyForClickAction', /normalizeClickAction\(snapshot\.trayClickAction\)/.test(tray) && /this\.reapplyForClickAction\(nextAction\)/.test(tray))
ok('reapplyForClickAction 摘图标后重新 add()', /removeFromStatusBar\(this\.context\)/.test(tray) && /void this\.add\(\)\.then/.test(tray))
ok('重挂失败后下一 tick 重试（!this.added → add()）', /if \(!this\.added\) \{[\s\S]{0,200}this\.add\(\)/.test(tray))
ok('EntryAbility 传 onTrayIconClick 回调', /this\.onTrayIconClick\(\)/.test(ability))
ok('r77：appForeground 字段 + setAppForeground 入口', /private appForeground: boolean = true;/.test(tray) && /setAppForeground\(foreground: boolean\): void \{/.test(tray))
ok('r77：refreshIconColor 只在有前台窗口时尝试重挂', /if \(this\.appForeground\) \{\s*this\.reapplyForClickAction\(nextAction\);/.test(tray))
ok('r77：remove 失败不改为新 clickAction、不继续 add（保留旧模式）', /removeFromStatusBar for click action failed[\s\S]{0,250}keep old mode, retry when foreground[\s\S]{0,160}return;/.test(tray))
ok('r77：只有 remove 成功后才改 clickAction', /removeFromStatusBar\(this\.context\);[\s\S]{0,600}this\.clickAction = action;/.test(tray))
ok('r77：tryApplyPendingClickAction 在回到前台时补应用', /private tryApplyPendingClickAction\(\): void/.test(tray) && /if \(desired !== this\.clickAction\) \{\s*this\.reapplyForClickAction\(desired\);/.test(tray))
ok('r77：EntryAbility onForeground 通知 setAppForeground(true)', /onForeground\(\): void \{[\s\S]{0,500}this\.tray\.setAppForeground\(true\)/.test(ability))
ok('r77：EntryAbility onBackground 通知 setAppForeground(false)', /onBackground\(\): void \{[\s\S]{0,300}this\.tray\.setAppForeground\(false\)/.test(ability))
ok('r77：restoreMainWindow 显示成功后通知 setAppForeground(true)', /main window shown[\s\S]{0,300}this\.tray\.setAppForeground\(true\)/.test(ability))
ok('r77：hideMainWindowToTray 隐藏后通知 setAppForeground(false)', /main window hidden; process \+ tray continue[\s\S]{0,250}this\.tray\.setAppForeground\(false\)/.test(ability))
ok('r77：16000068（ability already running）不刷 warn，视为已挂靠', /error\.code === 16000068[\s\S]{0,200}this\.bgHeld = true/.test(tray))
ok('r77：托盘面板看到 trayClickAction=window 时自收并 publishOpen', /snapshot\.trayClickAction === 'window'[\s\S]{0,400}this\.publishOpen\(\)[\s\S]{0,300}this\.dismissPanel\(/.test(panel))
ok('onTrayIconClick 调 restoreMainWindow()', /private onTrayIconClick\(\): void \{[\s\S]{0,200}this\.restoreMainWindow\(\)/.test(ability))

// ── 文案（26 语言） ──────────────────────────────────────────────────────────
let missing = 0
for (const f of locales) {
  const d = JSON.parse(readFileSync(join(localeDir, f), 'utf8'))
  const ap = d.settings && d.settings.appearance
  if (!ap || !ap.trayClickAction || !ap.trayClickActionDesc || !ap.trayClickActionPanel || !ap.trayClickActionWindow) {
    missing += 1
    console.error(`  FAIL ${f} 缺 trayClickAction* 文案`)
  }
}
ok(`26 个语言文件都有 trayClickAction 系列文案（共 ${locales.length} 个）`, missing === 0 && locales.length === 26, `${missing} 个缺失`)

console.log(fails === 0 ? `\n✅ ${oks} 项通过` : `\n❌ ${fails} 项失败（${oks} 项通过）`)
process.exit(fails === 0 ? 0 : 1)
