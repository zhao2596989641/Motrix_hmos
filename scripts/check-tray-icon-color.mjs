#!/usr/bin/env node
/**
 * 托盘图标颜色适配门禁（r74）。
 *
 * 背景：上游设置里有 `app.trayIconColor`（auto / light / dark），但外观弹窗里只有
 * Linux 才渲染这一行（上游 `isLinux && ...`）；鸿蒙壳的 transport.platform 恒为
 * 'web'，因此设置项一直看不到。r74 把它接到鸿蒙：
 *   · 渲染层：`__MOTRIX_PLATFORM__` 存在（isHarmonyShell）时显示设置项 + 「系统托盘」标题，
 *     auto 文案改用「跟随系统」（鸿蒙上 auto 由系统按面板明暗挑图标，不是应用主题）；
 *   · 宿主：`scripts/host/main.mjs` 从 settings.json 读 app.trayIconColor，随 tray-state.json
 *     每秒带给端侧；
 *   · ArkTS：`SystemTray` 读快照，light/dark 时把同一张单色图填进 StatusBarIcon 的
 *     white/black 两个字段，强制只显示该颜色；auto 保持「白/黑各一张、系统自选」。
 *
 * 判定（静态，不连设备）。用法：node scripts/check-tray-icon-color.mjs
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

console.log('托盘图标颜色适配（r74）')

// ── 渲染层 ───────────────────────────────────────────────────────────────────
ok('外观弹窗引入 isHarmonyShell', /import \{ isHarmonyShell \} from '@renderer\/lib\/platform-actions'/.test(dialog))
ok('平台判断里有 isHarmony = isHarmonyShell()', /const isHarmony = isHarmonyShell\(\)/.test(dialog))
ok('显示条件包含 isLinux || isHarmony（设置行）', (dialog.match(/isLinux \|\| isHarmony/g) || []).length >= 1)
ok('显示条件包含 isHarmony（分组标题）', /isMac \|\| isWindows \|\| isLinux \|\| isHarmony/.test(dialog))
ok('鸿蒙分组标题用 systemTray 文案', /settings\.appearance\.systemTray/.test(dialog))
ok('鸿蒙 auto 选项用 themeAuto 文案', /isHarmony\s*\?\s*'settings\.appearance\.themeAuto'/.test(dialog))
ok('鸿蒙壳提供「彩色图标」选项（colorful）', /value: 'colorful' as const/.test(dialog) && /settings\.appearance\.trayIconColorColorful/.test(dialog))
ok('前端单测覆盖鸿蒙壳', /HarmonyOS shell/.test(dialogTest) && /__MOTRIX_PLATFORM__/.test(dialogTest))
ok('前端单测覆盖 colorful 保存', /trayIconColor: 'colorful'/.test(dialogTest))

// ── 宿主 ──────────────────────────────────────────────────────────────────────
ok('宿主从 settings.json 读 app.trayIconColor', /parsed\.app\.trayIconColor/.test(host))
ok('宿主用 mtime 缓存避免每秒重读', /trayIconColorMtimeMs/.test(host))
ok('宿主只在合法值里选（auto/light/dark/colorful）', /raw === 'light' \|\| raw === 'dark' \|\| raw === 'colorful' \|\| raw === 'auto'/.test(host))
ok('宿主把 trayIconColor 写进托盘快照', /trayIconColor: readTrayIconColor\(\)/.test(host))
ok('TrayBridge.TraySnapshot 带 trayIconColor 字段', /trayIconColor\?: string/.test(bridge))
ok('schema 允许 colorful 值', /z\.enum\(\['auto', 'light', 'dark', 'colorful'\]\)/.test(read('vendor/motrix/src/shared/schemas/tray-icon-color.ts')))
ok('Electron Linux 托盘也处理 colorful（用上游彩色图）', /mo-tray-colorful-normal\.png/.test(read('vendor/motrix/src/main/platform/tray-icon.ts')))
ok('彩色图标资源已随包（rawfile/tray_colorful.png）', existsSync(join(ROOT, 'entry/src/main/resources/rawfile/tray_colorful.png')))

// ── ArkTS 托盘 ────────────────────────────────────────────────────────────────
ok('SystemTray 引入 readTraySnapshot', /import \{ readTraySnapshot \} from '\.\/TrayBridge'/.test(tray))
ok('SystemTray 调用 statusBarManager.updateStatusBarIcon', /statusBarManager\.updateStatusBarIcon\(this\.context, icons\)/.test(tray))
ok(
  'light → 两张图都填白色图（强制浅色图标）',
  /if \(color === ICON_COLOR_LIGHT\) \{\s*return \{ white: white, black: white \}/.test(tray)
)
ok(
  'dark → 两张图都填黑色图（强制深色图标）',
  /if \(color === ICON_COLOR_DARK\) \{\s*return \{ white: black, black: black \}/.test(tray)
)
ok('auto → 白/黑各一张（系统自动选）', /return \{ white: white, black: black \}/.test(tray))
ok('colorful → 同一张彩色图填 white/black 两槽', /loadRawImage\('tray_colorful\.png'\)/.test(tray) && /return \{ white: colorful, black: colorful \}/.test(tray))
ok('colorful 读不到时回退单色', /colorful tray png unavailable, fallback to monochrome/.test(tray))
ok('每秒轮询快照', /setInterval\(\(\) => \{\s*this\.refreshIconColor\(\);\s*\}, ICON_COLOR_POLL_MS\)/.test(tray))
ok('只在值变化时更新（appliedIconColor 比较）', /next === this\.appliedIconColor/.test(tray))
ok('有并发守卫（iconColorUpdating）', /this\.iconColorUpdating = true/.test(tray))
ok('取值非法/缺省回退 auto', /if \(raw === ICON_COLOR_LIGHT \|\| raw === ICON_COLOR_DARK \|\| raw === ICON_COLOR_COLORFUL\) \{\s*return raw;\s*\}\s*return ICON_COLOR_AUTO;/.test(tray))
ok('remove() 停止颜色轮询', /stopIconColorWatch\(\)/.test(tray) && /remove\(\): void \{[\s\S]{0,200}stopIconColorWatch\(\)/.test(tray))

// ── 宿主 readTrayIconColor 行为（从 main.mjs 抽真函数跑，不是另写一份） ────────
{
  const start = host.indexOf("let trayIconColorCache = 'auto'")
  const fnStart = host.indexOf('function readTrayIconColor()', start)
  const fnEnd = host.indexOf('\n}\n', fnStart)
  if (start < 0 || fnStart < start || fnEnd < fnStart) {
    ok('行为：能从 main.mjs 抽出 readTrayIconColor()', false)
  } else {
    const dir = mkdtempSync(join(tmpdir(), 'motrix-tray-color-'))
    const settingsPath = join(dir, 'settings.json')
    const body = host.slice(start, fnEnd + 3)
    const read = new Function('fs', 'path', 'dataDir', `${body}\nreturn readTrayIconColor`)(
      { ...await import('node:fs') },
      await import('node:path'),
      dir
    )
    const touch = (offsetMs) => {
      const t = new Date(Date.now() + offsetMs)
      utimesSync(settingsPath, t, t)
    }
    ok('行为：无 settings.json → auto', read() === 'auto')
    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'light' } }))
    ok('行为：读到 light', read() === 'light')
    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'colorful' } }))
    touch(2000)
    ok('行为：mtime 变化后读到 colorful', read() === 'colorful')
    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'dark' } }))
    touch(3000)
    ok('行为：mtime 变化后读到 dark', read() === 'dark')
    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'white' } }))
    touch(4000)
    ok('行为：非法值回退 auto', read() === 'auto')
    writeFileSync(settingsPath, JSON.stringify({ app: { trayIconColor: 'light' } }))
    touch(6000)
    ok('行为：再变回 light', read() === 'light')
    rmSync(settingsPath)
    ok('行为：settings.json 消失时沿用上次缓存', read() === 'light')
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
    `${loc} 有 systemTray/themeAuto/trayIconColor/trayIconColorColorful 文案`,
    Boolean(ap.systemTray && ap.themeAuto && ap.trayIconColor && ap.trayIconColorColorful)
  )
}

console.log(fails === 0 ? `\n✅ ${oks} 项通过` : `\n❌ ${fails} 项失败（${oks} 项通过）`)
process.exit(fails === 0 ? 0 : 1)
