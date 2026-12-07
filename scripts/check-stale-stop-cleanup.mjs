#!/usr/bin/env node
/**
 * 「启动时清理残留 host-stop-request」门禁（r71）。
 *
 * 背景（2026-12-06 真机，SIGABRT）：
 *   上一实例写了 `<filesDir>/host-stop-request` 后只过了 90ms 就退出，
 *   而 host 的 stopTimer 轮询间隔是 **1500ms** —— 它来不及 `unlinkSync` 就死了，
 *   文件留在盘上。下一次启动若不清它，stopTimer 第一次 tick 就会读到"上一轮的停止请求"
 *   并 `exitAllowed=true; realExit(0)`，把刚起来的新进程当场带走（绕过所有 JS 层拦截，
 *   直接 libc exit → appspawn 拦截 → SIGABRT）。
 *
 * 静态判据（不连设备）：
 *   1. main.mjs 启动早期有删除 host-stop-request 的代码；
 *   2. 该删除发生在 stopTimer 的创建之前（否则可能先被读到）；
 *   3. 删除带 try/catch（失败不能阻断启动）。
 *
 * 用法：node scripts/check-stale-stop-cleanup.mjs
 */
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const MAIN = join(ROOT, 'scripts/host/main.mjs')
const src = readFileSync(MAIN, 'utf8')

let fails = 0
function ok(name, cond, detail) {
  if (cond) {
    console.log(`  ok   ${name}`)
    return
  }
  fails += 1
  console.error(`  FAIL ${name}${detail === undefined ? '' : ' — ' + detail}`)
}

console.log('host 启动清理（scripts/host/main.mjs）')

// 1) 存在清理代码
const hasCleanup = /unlinkSync\(staleStopPath\)/.test(src) || /unlinkSync\(stopPath\)/.test(src)
ok('启动时删除 host-stop-request', hasCleanup, '残留文件会让下一次启动被立刻终止')

// 2) 清理必须在 stopTimer 创建之前
const cleanupIdx = Math.max(
  src.indexOf('unlinkSync(staleStopPath)'),
  src.indexOf('staleStopPath')
)
const stopTimerIdx = src.indexOf('const stopTimer = setInterval')
ok(
  '清理发生在 stopTimer 创建之前',
  cleanupIdx > 0 && stopTimerIdx > 0 && cleanupIdx < stopTimerIdx,
  '否则第一次 tick 可能先读到旧文件'
)

// 3) 带 try/catch（失败不阻断启动）
const around = src.slice(Math.max(0, cleanupIdx - 400), cleanupIdx + 300)
ok('清理包在 try/catch 里（失败不阻断启动）', /try\s*\{/.test(around) && /catch/.test(around))

// 4) 有诊断日志（下次一看日志就知道有没有清）
ok('清理时写日志', /清理了上一轮残留的 host-stop-request/.test(src))

console.log(fails === 0 ? '\n✅ 4 项通过' : `\n❌ ${fails} 项失败`)
process.exit(fails === 0 ? 0 : 1)
