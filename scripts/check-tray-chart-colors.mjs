#!/usr/bin/env node
/**
 * 托盘速度图配色 ↔ 主界面图表 token 一致性门禁（r68）。
 *
 * 为什么要有：托盘面板是 ArkUI Canvas（`TrayPanel.ets` 里写死 hex），
 * 主界面是 Web（`vendor/motrix/src/renderer/styles/globals.css` 里的 `--chart-1/--chart-2` HSL）。
 * 两边一旦不同步，用户一眼就能看出来（r68 之前托盘是蓝/橙、主界面是青蓝/蓝紫）。
 *
 * 这个脚本把 globals.css 的 HSL 换算成 hex，和 TrayPanel.ets 的深/浅两套调色板比对：
 *   --chart-1（下载）  ↔ TrayPalette.down
 *   --chart-2（上传）  ↔ TrayPalette.up
 *
 * 用法：node scripts/check-tray-chart-colors.mjs
 */
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const CSS = join(ROOT, 'vendor/motrix/src/renderer/styles/globals.css')
const TRAY = join(ROOT, 'entry/src/main/ets/pages/TrayPanel.ets')

/** HSL（CSS 空格写法，如 "193 83% 55%"）→ #RRGGBB */
function hslCssToHex(css) {
  const match = /^(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)%\s+(\d+(?:\.\d+)?)%$/.exec(css.trim())
  if (!match) return null
  const h = Number(match[1]) / 360
  const s = Number(match[2]) / 100
  const l = Number(match[3]) / 100
  const hue = (p, q, t) => {
    let tt = t
    if (tt < 0) tt += 1
    if (tt > 1) tt -= 1
    if (tt < 1 / 6) return p + (q - p) * 6 * tt
    if (tt < 1 / 2) return q
    if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6
    return p
  }
  let r
  let g
  let b
  if (s === 0) {
    r = l
    g = l
    b = l
  } else {
    const q = l < 0.5 ? l * (1 + s) : l + s - l * s
    const p = 2 * l - q
    r = hue(p, q, h + 1 / 3)
    g = hue(p, q, h)
    b = hue(p, q, h - 1 / 3)
  }
  const hex = (v) =>
    Math.round(Math.min(1, Math.max(0, v)) * 255)
      .toString(16)
      .padStart(2, '0')
      .toUpperCase()
  return `#${hex(r)}${hex(g)}${hex(b)}`
}

/** 从 CSS 里取某个选择器块的 --chart-1/--chart-2（不依赖顺序，按块找） */
function readChartTokens(css, selector) {
  // 找 `selector { ... }` 的简单块（本项目 CSS 里 :root / .dark 都是单层块）
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  const block = new RegExp(`${escaped}\\s*\\{([\\s\\S]*?)\\n\\}`).exec(css)
  if (!block) return null
  const pick = (name) => {
    const m = new RegExp(`--${name}\\s*:\\s*([^;]+);`).exec(block[1])
    return m ? m[1].trim() : null
  }
  return { chart1: pick('chart-1'), chart2: pick('chart-2') }
}

/** 从 TrayPanel.ets 取深/浅两套 down/up 颜色 */
function readTrayPalette(src) {
  const dark = /up: string = '(#[0-9A-Fa-f]{6})';\s*down: string = '(#[0-9A-Fa-f]{6})';/.exec(src)
  const light = /this\.up = '(#[0-9A-Fa-f]{6})';\s*this\.down = '(#[0-9A-Fa-f]{6})';/.exec(src)
  if (!dark || !light) return null
  // 注意源码顺序是 up 在前、down 在后
  return {
    dark: { up: dark[1].toUpperCase(), down: dark[2].toUpperCase() },
    light: { up: light[1].toUpperCase(), down: light[2].toUpperCase() },
  }
}

console.log('托盘速度图配色 ↔ 主界面图表 token')

const css = readFileSync(CSS, 'utf8')
const tray = readTrayPalette(readFileSync(TRAY, 'utf8'))
if (!tray) {
  console.error(`  FAIL 解析 TrayPanel.ets 的 up/down 调色板失败（格式变了？）`)
  process.exit(1)
}

let fails = 0
function check(label, expectedHsl, actualHex) {
  const expected = expectedHsl ? hslCssToHex(expectedHsl) : null
  if (!expected) {
    fails += 1
    console.error(`  FAIL ${label}: globals.css 里找不到合法 HSL（拿到 ${JSON.stringify(expectedHsl)}）`)
    return
  }
  if (expected !== actualHex) {
    fails += 1
    console.error(`  FAIL ${label}: 主界面 ${expected}（hsl ${expectedHsl}） ≠ 托盘 ${actualHex}`)
    return
  }
  console.log(`  ok   ${label}: ${actualHex}（hsl ${expectedHsl}）`)
}

// 注意 CSS 里 :root 是浅色档、.dark 是深色档
const lightTokens = readChartTokens(css, ':root')
const darkTokens = readChartTokens(css, '.dark')
if (!lightTokens || !darkTokens) {
  console.error('  FAIL 解析 globals.css 的 :root / .dark 图表 token 失败')
  process.exit(1)
}
check('浅色 下载 --chart-1', lightTokens.chart1, tray.light.down)
check('浅色 上传 --chart-2', lightTokens.chart2, tray.light.up)
check('深色 下载 --chart-1', darkTokens.chart1, tray.dark.down)
check('深色 上传 --chart-2', darkTokens.chart2, tray.dark.up)

if (fails > 0) {
  console.error(`\n❌ ${fails} 项不一致：主界面 token 改了就要同步 TrayPanel 的调色板`)
  process.exit(1)
}
console.log('\n✅ 深/浅两套下载/上传色与主界面一致')