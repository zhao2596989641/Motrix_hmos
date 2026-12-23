#!/usr/bin/env node
/**
 * 托盘图标颜色 / 主题对齐门禁（r74；r75 彩色；r76 对齐上游 auto 语义）。
 *
 * 背景：
 *   · 上游设置 `app.trayIconColor`（auto / light / dark）只对 Linux 渲染；鸿蒙壳的
 *     transport.platform 恒为 'web'，r74 起靠 isHarmonyShell()（__MOTRIX_PLATFORM__）显示；
 *   · r75  attested 鸿蒙 StatusBarIcon 可放彩色图 ⇒ 多一个鸿蒙专属「彩色图标」(colorful)；
 *   · r76 对齐上游语义：auto = 跟随**应用主题**（上游 native-theme-sync 把 app.theme 写入
 *     nativeTheme.themeSource；托盘按 shouldUseDarkColors 选图）：
 *       appTheme=dark → 浅色(白)图标；appTheme=light → 深色(黑)图标；
 *       appTheme=system → 按系统深浅色（AppStorage 'motrix.systemColorMode'）。
 *     文案恢复上游 trayIconColorAuto（「跟随应用主题」），不再用 themeAuto（「跟随系统」）。
 *
 * 判定（静态 + 宿主 readTraySettings 真函数行为）。用法：
 *   node scripts/check-tray-icon-color.mjs
 */
import {
  existsSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  utimesSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = (rel) => readFileSync(join(ROOT, rel), 'utf8')

const dialog = read('vendor/motrix/src/renderer/routes/settings/cards/appearance-dialog.tsx')
const dialogTest = read('vendor/motrix/src/renderer/routes/settings/cards/appearance-dialog.test.tsx')
const host = read('scripts/host/main.mjs')
const bridge = read('entry/src/main/ets/runtime/TrayBridge.ets')
const tray = read('entry/src/main/ets/runtime/SystemTray.ets')
const zh = JSON.parse(read('vendor/motrix/src/shared/locales/zh-CN.json'))
const en = JSON.parse(read('vendor/motrix/src/shared/locales/en-US.json'))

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

console.log('托盘图标颜色 / 主题对齐（r74–r76）')

// ── 渲染层 ───────────────────────────────────────────────────────────────────
ok('外观弹窗引入 isHarmonyShell', /import \{ isHarmonyShell \} from '@renderer\/lib\/platform-actions'/.test(dialog))
ok('平台判断里有 isHarmony = isHarmonyShell()', /const isHarmony = isHarmonyShell\(\)/.test(dialog))
ok('显示条件包含 isLinux || isHarmony（设置行）', (dialog.match(/isLinux \|\| isHarmony/g) || []).length >= 1)
ok('显示条件包含 isHarmony（分组标题）', /isMac \|\| isWindows \|\| isLinux \|\| isHarmony/.test(dialog))
ok('鸿蒙分组标题用 systemTray 文案', /settings\.appearance\.systemTray/.test(dialog))
ok(
  'auto 文案用上游 trayIconColorAuto（跟随应用主题），不再用 themeAuto 条件分支',
  /'settings\.appearance\.trayIconColorAuto'/.test(dialog) &&
    !/isHarmony\s*\?\s*'settings\.appearance\.themeAuto'/.test(dialog)
)
ok('鸿蒙壳提供「彩色图标」选项（colorful）', /value: 'colorful' as const/.test(dialog) && /settings\.appearance\.trayIconColorColorful/.test(dialog))
ok('前端单测覆盖鸿蒙壳', /HarmonyOS shell/.test(dialogTest) && /__MOTRIX_PLATFORM__/.test(dialogTest))
ok('前端单测覆盖 colorful 保存', /trayIconColor: 'colorful'/.test(dialogTest))
ok('前端单测断言 auto 文案为 Follow app theme', /toHaveTextContent\('Follow app theme'\)/.test(dialogTest))

// ── 宿主 ──────────────────────────────────────────────────────────────────────
ok('宿主从 settings.json 读 app.trayIconColor', /app\.trayIconColor|rawColor = app\.trayIconColor/.test(host))
ok('宿主读 app.theme（auto 选图依据）', /rawTheme = app\.theme/.test(host))
ok('宿主用 mtime 缓存避免每秒重读', /traySettingsMtimeMs/.test(host))
ok(
  '宿主只在合法值里选（colorful 也在白名单）',
  /rawColor === 'light' \|\| rawColor === 'dark' \|\| rawColor === 'colorful' \|\| rawColor === 'auto'/.test(host)
)
ok(
  '宿主把 app.theme 归一到 system/light/dark',
  /rawTheme === 'light' \|\| rawTheme === 'dark' \|\| rawTheme === 'system' \? rawTheme : 'system'/.test(host)
)
ok('宿主把托盘设置写进快照（...readTraySettings()）', /\.\.\.readTraySettings\(\)/.test(host))
ok('TrayBridge.TraySnapshot 带 trayIconColor 字段', /trayIconColor\?: string/.test(bridge))
ok('TrayBridge.TraySnapshot 带 appTheme 字段', /appTheme\?: string/.test(bridge))
ok('schema 允许 colorful 值', /z\.enum\(\['auto', 'light', 'dark', 'colorful'\]\)/.test(read('vendor/motrix/src/shared/schemas/tray-icon-color.ts')))
ok('Electron Linux 托盘也处理 colorful（用上游彩色图）', /mo-tray-colorful-normal\.png/.test(read('vendor/motrix/src/main/platform/tray-icon.ts')))
ok('彩色图标资源已随包（rawfile/tray_colorful.png）', existsSync(join(ROOT, 'entry/src/main/resources/rawfile/tray_colorful.png')))

// ── ArkTS 托盘 ────────────────────────────────────────────────────────────────
ok('SystemTray 引入 readTraySnapshot/TraySnapshot', /import \{ readTraySnapshot, TraySnapshot \} from '\.\/TrayBridge'/.test(tray))
ok('SystemTray 调用 statusBarManager.updateStatusBarIcon', /statusBarManager\.updateStatusBarIcon\(this\.context, icons\)/.test(tray))
ok(
  'light → 两张图都填白色图（强制浅色图标）',
  /if \(color === ICON_COLOR_LIGHT\) \{\s*return \{ white: white, black: white \}/.test(tray)
)
ok(
  'dark → 两张图都填黑色图（强制深色图标）',
  /if \(color === ICON_COLOR_DARK\) \{\s*return \{ white: black, black: black \}/.test(tray)
)
ok('auto → 白/黑各一张（快照缺失时的兜底）', /return \{ white: white, black: black \}/.test(tray))
ok('colorful → 同一张彩色图填 white/black 两槽', /loadRawImage\('tray_colorful\.png'\)/.test(tray) && /return \{ white: colorful, black: colorful \}/.test(tray))
ok('colorful 读不到时回退单色', /colorful tray png unavailable, fallback to monochrome/.test(tray))
ok(
  'r76：auto 跟随应用主题 —— dark→浅色图标、light→深色图标',
  /if \(appTheme === 'dark'\) \{\s*return ICON_COLOR_LIGHT;\s*\}\s*if \(appTheme === 'light'\) \{\s*return ICON_COLOR_DARK;/.test(tray)
)
ok(
  'r76：appTheme=system 时按系统深浅色（AppStorage motrix.systemColorMode）',
  /AppStorage\.get<string>\('motrix\.systemColorMode'\)/.test(tray) && /systemMode === 'dark' \? ICON_COLOR_LIGHT : ICON_COLOR_DARK/.test(tray)
)
ok('每秒轮询快照', /setInterval\(\(\) => \{\s*this\.refreshIconColor\(\);\s*\}, ICON_COLOR_POLL_MS\)/.test(tray))
ok('只在值变化时更新（appliedIconColor 比较）', /next === this\.appliedIconColor/.test(tray))
ok('有并发守卫（iconColorUpdating）', /this\.iconColorUpdating = true/.test(tray))
ok('取值非法/缺省回退 auto', /if \(raw === ICON_COLOR_LIGHT \|\| raw === ICON_COLOR_DARK \|\| raw === ICON_COLOR_COLORFUL\) \{\s*return raw;\s*\}\s*return ICON_COLOR_AUTO;/.test(tray))
ok('remove() 停止颜色轮询', /stopIconColorWatch\(\)/.test(tray) && /remove\(\): void \{[\s\S]{0,200}stopIconColorWatch\(\)/.test(tray))

// ── 宿主 readTraySettings 行为（从 main.mjs 抽真函数跑，不是另写一份） ────────
{
  const start = host.indexOf("let traySettingsCache = {")
  const fnStart = host.indexOf('function readTraySettings()', start)
  const fnEnd = host.indexOf('\n}\n', fnStart)
  if (start < 0 || fnStart < start || fnEnd < fnStart) {
    ok('行为：能从 main.mjs 抽出 readTraySettings()', false)
  } else {
    const dir = mkdtempSync(join(tmpdir(), 'motrix-tray-color-'))
    const settingsPath = join(dir, 'settings.json')
    const body = host.slice(start, fnEnd + 3)
    const readSettings = new Function('fs', 'path', 'dataDir', `${body}\nreturn readTraySettings`)(
      { ...await import('node:fs') },
      await import('node:path'),
      dir
    )
    const touch = (offsetMs) => {
      const t = new Date(Date.now() + offsetMs)
      utimesSync(settingsPath, t, t)
    }
    const eq = (name, got, want) => ok(`行为：${name}`, JSON.stringify(got) === JSON.stringify(want), `got ${JSON.stringify(got)}`)
    eq('无 settings.json → 默认值', readSettings(), { trayIconColor: 'auto', appTheme: 'system', trayClickAction: 'panel' })

    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'light', theme: 'dark', trayClickAction: 'window' } }))
    touch(2000)
    eq('读到 light / dark / window', readSettings(), { trayIconColor: 'light', appTheme: 'dark', trayClickAction: 'window' })

    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'colorful', theme: 'light', trayClickAction: 'panel' } }))
    touch(4000)
    eq('mtime 变化后读到 colorful / light / panel', readSettings(), { trayIconColor: 'colorful', appTheme: 'light', trayClickAction: 'panel' })

    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'white', theme: 'purple', trayClickAction: 'menu' } }))
    touch(6000)
    eq('非法值全部回退默认', readSettings(), { trayIconColor: 'auto', appTheme: 'system', trayClickAction: 'panel' })

    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'dark', theme: 'system' } }))
    touch(8000)
    eq('合法值 + 缺 trayClickAction → panel', readSettings(), { trayIconColor: 'dark', appTheme: 'system', trayClickAction: 'panel' })

    rmSync(settingsPath)
    eq('settings.json 消失时沿用上次缓存', readSettings(), { trayIconColor: 'dark', appTheme: 'system', trayClickAction: 'panel' })
    rmSync(dir, { recursive: true, force: true })
  }
}

// ── 文案 ──────────────────────────────────────────────────────────────────────
for (const [loc, data] of [
  ['zh-CN', zh],
  ['en-US', en],
]) {
  const ap = data.settings.appearance
  ok(
    `${loc} 有 systemTray/trayIconColorAuto/trayIconColor/trayIconColorColorful 文案`,
    Boolean(ap.systemTray && ap.trayIconColorAuto && ap.trayIconColor && ap.trayIconColorColorful)
  )
}

console.log(fails === 0 ? `\n✅ ${oks} 项通过` : `\n❌ ${fails} 项失败（${oks} 项通过）`)
process.exit(fails === 0 ? 0 : 1)
