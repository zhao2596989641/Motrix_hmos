#!/usr/bin/env node
/**
 * 「跟随系统颜色模式」注入脚本回归测试（无头，不连设备、不用 ArkWeb）。
 *
 * 背景（r67 修的 bug）：
 *   ArkTS 用 document-start 注入脚本给 `window.matchMedia('(prefers-color-scheme: …)')`
 *   打桩，运行期系统换深浅色时由 `__motrixSetPlatform({colorMode})` 触发桩的 change 事件，
 *   交给 next-themes（theme='system'）自己改 `<html class>`。
 *   原来的桩把旧接口 `addListener` 别名成 `addEventListener`，而 next-themes 0.4.x 调的是
 *   `addListener(fn)`（**单参数**）⇒ 监听器被静默丢弃 ⇒ 系统换色后页面永远不动，
 *   只有在设置里手动切一次主题再切回「跟随系统」才恢复。
 *
 * 这个脚本把 Index.ets 里的注入脚本模板原样抽出来，在 jsdom 里跑，并挂载**项目实际安装的**
 * next-themes 版本，断言：
 *   1. 冷启动注入后首帧主题正确；
 *   2. 系统切色 → ArkTS 推送 → 页面跟着变（r67 修复点）；
 *   3. 用户显式选了深色时，系统切色**不覆盖**（r65 A6 的行为不能回退）。
 *
 * 依赖：vendor/motrix/node_modules 下的 jsdom / react / react-dom / next-themes
 * （按 docs/BUILD.md 装好依赖就有）。缺依赖时打印 SKIP 并返回 0，不当失败。
 *
 * 用法（仓库根目录）：node scripts/test-theme-injection.mjs
 */
import { spawnSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const VENDOR = join(ROOT, 'vendor/motrix')
const INDEX_ETS = join(ROOT, 'entry/src/main/ets/pages/Index.ets')

/** 从 Index.ets 抽出 buildPlatformScript() 的模板串（项目约定：脚本里不许出现反引号） */
function extractInjectionTemplate(initialColorMode) {
  const src = readFileSync(INDEX_ETS, 'utf8')
  const marker = 'return `(function(){'
  const start = src.indexOf(marker)
  if (start < 0) throw new Error('Index.ets 里找不到 buildPlatformScript 的模板起点')
  const tplStart = src.indexOf('`', start) + 1
  const tplEnd = src.indexOf('`', tplStart)
  if (tplEnd < 0) throw new Error('注入脚本模板没有闭合反引号')
  let script = src.slice(tplStart, tplEnd)

  // 模板里的 ${…} 都是确定表达式；用测试值替换，出现未知表达式就报错（防止悄悄漏测）
  const values = new Map([
    ['JSON.stringify(language)', 'zh-Hans'],
    ['JSON.stringify(colorMode)', initialColorMode],
    ['Index.BUILD_TAG', 'r66'],
    ['JSON.stringify(autoStartup)', 'unknown'],
    ['JSON.stringify(pluginRuntime)', 'ready'],
    ['JSON.stringify(this.titleButtonWidth > 0 ? this.titleButtonWidth : 0)', 0],
    ['JSON.stringify(this.decorHeight > 0 ? this.decorHeight : 54)', 54],
  ])
  for (const [expr, value] of values) {
    script = script.split('${' + expr + '}').join(JSON.stringify(value))
  }
  const leftover = script.match(/\$\{[^}]*\}/g)
  if (leftover) throw new Error(`注入脚本里有未识别的插值：${leftover.join(', ')}`)
  return script
}

function missingDeps() {
  const missing = []
  for (const dep of ['jsdom', 'react', 'react-dom', 'next-themes']) {
    if (!existsSync(join(VENDOR, 'node_modules', dep))) missing.push(dep)
  }
  return missing
}

// ── 子进程：跑一个场景 ──────────────────────────────────────────────────────
async function runScenario(name) {
  const req = createRequire(join(VENDOR, 'package.json'))
  const missing = []
  let JSDOM
  try {
    ;({ JSDOM } = req('jsdom'))
  } catch {
    missing.push('jsdom')
  }
  for (const dep of ['react', 'react-dom', 'next-themes']) {
    if (!existsSync(join(VENDOR, 'node_modules', dep))) missing.push(dep)
  }
  if (missing.length > 0) {
    console.log(`SKIP（缺依赖：${missing.join(', ')}，先按 docs/BUILD.md 装 vendor 依赖）`)
    process.exit(0)
  }

  const initialMode = 'dark' // 冷启动时系统是深色
  const injected = extractInjectionTemplate(initialMode)

  const dom = new JSDOM(
    '<!doctype html><html><head></head><body><div id="root"></div></body></html>',
    { url: 'http://127.0.0.1:21420/', pretendToBeVisual: true, runScripts: 'dangerously' }
  )
  const { window } = dom
  // 用户偏好：'system'（跟随系统）或显式的 'dark'
  window.localStorage.setItem('theme', name === 'explicit-dark-keeps' ? 'dark' : 'system')
  const tag = window.document.createElement('script')
  tag.textContent = injected
  window.document.head.appendChild(tag)

  // ★ 顺序很关键：react-dom / next-themes 在**模块求值期**就会探测 window
  //   （next-themes 的 `O = typeof window === 'undefined'`、react-dom 的 canUseDOM）。
  //   所以必须先建好 jsdom、把全局补齐，再 require/import 它们；否则拿到的是一条
  //   "服务端渲染"分支，监听器/主题逻辑都不是真机路径。
  globalThis.window = window
  globalThis.document = window.document
  try {
    Object.defineProperty(globalThis, 'navigator', { value: window.navigator, configurable: true })
  } catch {
    // Node 自带 navigator，忽略
  }
  try {
    Object.defineProperty(globalThis, 'location', { value: window.location, configurable: true })
  } catch {
    // 忽略
  }
  // Node 26 自带一个实验性的 localStorage（默认不可用，会打 warning）。
  // next-themes 读的是裸 `localStorage`，不覆盖的话它会落到 defaultTheme='system'，
  // 「显式深色不被覆盖」这条断言就会假红。
  try {
    Object.defineProperty(globalThis, 'localStorage', { value: window.localStorage, configurable: true })
  } catch {
    globalThis.localStorage = window.localStorage
  }
  globalThis.CustomEvent = window.CustomEvent
  globalThis.HTMLElement = window.HTMLElement

  const React = req('react')
  const { createRoot } = req('react-dom/client')
  const { ThemeProvider, useTheme } = await import(
    join(VENDOR, 'node_modules/next-themes/dist/index.mjs')
  )

  const cls = () => window.document.documentElement.className
  const hasClass = (c) => cls().split(/\s+/).includes(c)
  const fail = (message) => {
    console.error(`FAIL ${message}`)
    dom.window.close()
    process.exit(1)
  }

  if (!hasClass('dark')) fail(`注入后首帧应为 dark，实际 class=${cls()}`)

  function Probe() {
    const theme = useTheme()
    window.__probe = {
      theme: theme.theme,
      resolvedTheme: theme.resolvedTheme,
      systemTheme: theme.systemTheme,
      setTheme: theme.setTheme,
    }
    return null
  }
  const root = createRoot(window.document.getElementById('root'))
  root.render(
    React.createElement(
      ThemeProvider,
      { attribute: 'class', defaultTheme: 'system', enableSystem: true },
      React.createElement(Probe)
    )
  )
  await new Promise((r) => setTimeout(r, 400))

  const before = window.__probe
  if (name === 'explicit-dark-keeps') {
    if (!hasClass('dark')) fail(`显式深色在挂载后应保持 dark，实际 class=${cls()}`)
    window.__motrixSetPlatform({ colorMode: 'light' })
    await new Promise((r) => setTimeout(r, 300))
    if (!hasClass('dark')) {
      fail(`显式深色被系统值覆盖（class=${cls()}）—— r65 A6 的行为回退了`)
    }
    console.log(`ok   ${name}（系统 light 推送后仍保持显式 dark）`)
  } else {
    if (before.systemTheme !== 'dark') fail(`挂载后 systemTheme 应为 dark，实际 ${before.systemTheme}`)
    window.__motrixSetPlatform({ colorMode: 'light' })
    await new Promise((r) => setTimeout(r, 300))
    if (!hasClass('light') || window.__probe.systemTheme !== 'light') {
      fail(
        `系统切到 light 后页面没跟随（class=${cls()} systemTheme=${window.__probe.systemTheme}）。` +
          ` 典型原因：matchMedia 桩的旧接口 addListener(fn) 没有真正注册监听器。`
      )
    }
    console.log(`ok   ${name}（系统 dark→light 后页面跟随，class=${cls()}）`)
  }

  dom.window.close()
  process.exit(0)
}

// ── 父进程：逐场景起子进程（隔离 jsdom/React 全局态）───────────────────────
const scenarioArg = process.argv.indexOf('--scenario')
if (scenarioArg >= 0) {
  await runScenario(process.argv[scenarioArg + 1])
}

const missing = missingDeps()
if (missing.length > 0) {
  console.log(`SKIP 主题注入回归：缺依赖 ${missing.join(', ')}（按 docs/BUILD.md 装 vendor 依赖后再跑）`)
  process.exit(0)
}

console.log('主题注入回归（jsdom + 项目实际 next-themes）')
const scenarios = ['system-follows', 'explicit-dark-keeps']
let failed = 0
for (const name of scenarios) {
  const result = spawnSync(process.execPath, [fileURLToPath(import.meta.url), '--scenario', name], {
    cwd: ROOT,
    encoding: 'utf8',
    timeout: 120_000,
  })
  const out = `${result.stdout || ''}${result.stderr || ''}`.trim()
  if (result.status !== 0) {
    failed += 1
    console.error(out)
    console.error(`FAIL ${name}（退出码 ${result.status}）`)
  } else {
    console.log(out.split('\n').filter((line) => line.startsWith('ok ')).join('\n') || `ok   ${name}`)
  }
}
if (failed > 0) {
  console.error(`\n❌ ${failed}/${scenarios.length} 个场景失败`)
  process.exit(1)
}
console.log(`\n✅ ${scenarios.length} 个场景通过`)