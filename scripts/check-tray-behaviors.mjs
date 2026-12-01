#!/usr/bin/env node
/**
 * 托盘面板行为门禁（r69）。
 *
 * 钉住一条真实回归：托盘面板里点「打开文件位置」时，**不许**把主窗口拉起来。
 * 历史 bug：`openTaskLocation()` 成功后调了 `publishOpen()`（那个事件是"打开主窗口"
 * 的语义，EntryAbility 收到就 restoreMainWindow）⇒ 用户从托盘点"打开文件夹"，
 * 主窗口先弹出来，然后才开文件管理器。
 *
 * 判定（静态，不连设备）：
 *   1. `openTaskLocation()` 函数体里不能出现 `publishOpen(`；
 *   2. 成功分支必须调 `dismissPanel(`；
 *   3. `dismissPanel()` 必须用 `UIExtensionContext.terminateSelf()`（只收面板，不碰主窗）；
 *   4. `publishOpen()` 仍然存在（「打开 Motrix」按钮还要用，别误删）。
 *
 * 用法：node scripts/check-tray-behaviors.mjs
 */
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const TRAY = join(ROOT, 'entry/src/main/ets/pages/TrayPanel.ets')
const src = readFileSync(TRAY, 'utf8')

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

/** 去掉注释行，避免把说明文字里的 `publishOpen()` 当成真实调用 */
function stripComments(text) {
  return text
    .split('\n')
    .filter((line) => {
      const trimmed = line.trim()
      return !(trimmed.startsWith('//') || trimmed.startsWith('*') || trimmed.startsWith('/*'))
    })
    .join('\n')
}

/** 截取一个方法体：从 `private xxx(` 到下一个同级 `\n  private ` / `\n  // ──` */
function methodBody(name) {
  const start = src.indexOf(`private ${name}(`)
  if (start < 0) return null
  const rest = src.slice(start)
  const end = rest.search(/\n  (private |\/\/ ──)/)
  const body = end < 0 ? rest : rest.slice(0, end)
  return stripComments(body)
}

console.log('托盘面板行为（TrayPanel.ets）')

const openTaskLocation = methodBody('openTaskLocation')
ok('找到 openTaskLocation()', openTaskLocation !== null)
if (openTaskLocation !== null) {
  ok(
    '定位成功分支不再调 publishOpen()（那是"打开主窗口"的语义）',
    !/publishOpen\s*\(/.test(openTaskLocation),
    'r69 之前：点"打开文件位置"会先把主窗口拉出来'
  )
  ok('定位成功后调 dismissPanel() 收起面板', /dismissPanel\s*\(/.test(openTaskLocation))
}

const dismiss = methodBody('dismissPanel')
ok('找到 dismissPanel()', dismiss !== null)
if (dismiss !== null) {
  ok('dismissPanel 用 UIExtensionContext.terminateSelf() 只结束本扩展会话',
    /terminateSelf\s*\(/.test(dismiss),
    'terminateSelf 不会拉起主窗口')
}

ok('publishOpen() 仍保留（「打开 Motrix」按钮要用）', /private publishOpen\(/.test(src))

console.log(fails === 0 ? `\n✅ ${oks} 项通过` : `\n❌ ${fails} 项失败（通过 ${oks}）`)
process.exit(fails === 0 ? 0 : 1)