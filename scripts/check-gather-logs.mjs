#!/usr/bin/env node
/**
 * 日志导出脚本门禁（gather-logs.sh）—— 静态自检，不连设备、不需要 hdc。
 *
 * 为什么要门禁：这个脚本是"出问题 → 打日志发给别人看"的唯一通道，
 * 它本身出错时最要命，而且很难在沙箱里发现（hdc 只能在用户终端跑）。历史教训：
 *
 * ① 假成功：hdc 连不上时，旧文件或设备 shell 的 "No such file" 报错会被当成真文件
 *    （Motrix r57 / r65 各踩过一次）。
 * ② 活凭据外发：host-ready*.json 里有 token/cookie，settings.json 里有代理密码，
 *    这个脚本的用途恰恰是"发给别人排障"。
 * ③ 大文件：node-output.log 可能到几 MB，整份拉会把链路拖死。
 * ④ 显式 HDC 被 fallback 静默替换 ⇒ 掩盖"你指定的那份不对"（DSH 真机踩到）。
 * ⑤ `set -e` 在单文件失败时把整段导出截断（DSH 真机：host-ready 之后全没跑）。
 * ⑥ 事后 hilog 只有 ~10 秒（环形缓冲 ~1MB）⇒ 必须提供 --start/--stop 流式模式。
 *
 * 用法：node scripts/check-gather-logs.mjs
 */
import { spawnSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const SCRIPT = join(ROOT, 'scripts/gather-logs.sh')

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

console.log('日志导出脚本（scripts/gather-logs.sh）')

if (!existsSync(SCRIPT)) {
  console.error(`  FAIL 缺 ${SCRIPT}`)
  process.exit(1)
}

// 0) shell 语法
const syntax = spawnSync('sh', ['-n', SCRIPT], { encoding: 'utf8' })
ok('sh -n 语法通过', syntax.status === 0, (syntax.stderr || '').trim())

const s = readFileSync(SCRIPT, 'utf8')

/* ① 凭据脱敏 ------------------------------------------------------------- */
ok(
  'host-ready.json 默认走脱敏通道（原样 pull 只在 --include-credentials 分支）',
  /if \[ "\$INCLUDE_CREDENTIALS" = 1 \]; then[\s\S]{0,200}pull "\$FILES\/host-ready\.json"/.test(s)
    && /else\s*\n\s*pull_redacted "\$FILES\/host-ready\.json"/.test(s),
  'host-ready.json 里有活 cookie/token，不脱敏就外发 = 泄密'
)
ok(
  'host-ready.dev.json 同样脱敏',
  /pull_redacted "\$FILES\/host-ready\.dev\.json"/.test(s),
  'debug 包会额外生成 0666 的 host-ready.dev.json，同样含 token/cookie'
)
ok(
  'settings.json 走脱敏通道（代理密码）',
  /pull_redacted "\$DATA\/settings\.json"/.test(s),
  'settings.proxy.password 是用户代理凭据'
)
ok(
  '脱敏覆盖 token/cookie/password/secret 键',
  /token\|cookie\|password\|secret/.test(s) && /<redacted>/.test(s),
  'redact_stream 的键名集合不全'
)
ok(
  '--include-credentials 是显式开关（默认关）',
  /INCLUDE_CREDENTIALS=0/.test(s) && /--include-credentials\)/.test(s)
)
ok(
  '脱敏前先删旧文件（避免把上次的原始凭据留在输出目录）',
  /rm -f "\$OUT\/\$name"/.test(s)
)

/* ② 假成功防护 ------------------------------------------------------------ */
ok(
  'pull() 前先 test -f（缺失文件不落假文件）',
  /shell "test -f \$remote"/.test(s),
  'hdc 会把设备 shell 的 No such file 并进 stdout'
)
ok(
  'pull() 的 cat/file-recv 兜底会校验内容不是 shell 报错',
  /No such file\|Permission denied\|not found/.test(s) && /is_shell_error\(\)/.test(s)
)
ok(
  '0600 文件有应用身份兜底（hdc shell -b <bundle>）',
  /shell -b "\$BUNDLE" "cat/.test(s),
  'host-ready.json 是 0600，普通 cat 会 Permission denied'
)
ok(
  '0600 文件另有 `hdc file recv -b` 兜底',
  /file recv -b "\$BUNDLE"/.test(s)
)
ok(
  '失败细节写进 _hdc-errors.txt',
  /_hdc-errors\.txt/.test(s) && /note_err\(\)/.test(s),
  '只靠 [skip] 一句话分不清没权限/路径错/参数不支持'
)

/* ③ 大文件 ---------------------------------------------------------------- */
ok(
  'node-output.log 只取尾部（HOST_TAIL 可调）',
  /HOST_TAIL=\$\{NODE_TAIL:-/.test(s) && /pull_tail "\$FILES\/node-output\.log"/.test(s),
  '整份拉取会拖死链路'
)
ok(
  'diag 日志也走尾部策略（DIAG_TAIL 可调）',
  /DIAG_TAIL=/.test(s) && /pull_tail "\$FILES\/arkts-diag\.log"/.test(s)
)

/* ④ hdc 定位 -------------------------------------------------------------- */
ok(
  '显式指定的 HDC 不被 fallback 覆盖',
  /HDC_EXPLICIT=0/.test(s) && /if \[ "\$HDC_EXPLICIT" = 0 \]/.test(s)
)
ok(
  '无效 HDC 立即 exit 2（不继续连设备）',
  /找不到 hdc[\s\S]{0,200}exit 2/.test(s)
)

/* ⑤ 数据目录探测 ---------------------------------------------------------- */
ok(
  '动态沙箱探测以"状态文件存在"为准（不是空壳目录存在）',
  /test -f \$candidate\/boot-stage\.json/.test(s),
  'CUSTOM_SANDBOX 下 appdata 可能是空壳目录，test -d 会误判'
)

/* ⑥ 主题排查（本轮新增） -------------------------------------------------- */
ok(
  '生成 theme-trace.txt（颜色模式相关行抽出来）',
  /theme-trace\.txt/.test(s) && /colorMode\|color-scheme/.test(s)
)
ok(
  'theme-trace 同时覆盖 settings / arkts-diag / ability-diag / hilog',
  /settings\.json 里的外观设置/.test(s)
    && /arkts-diag\.log：颜色模式/.test(s)
    && /ability-diag\.log：颜色模式/.test(s)
    && /hilog-app\.txt：颜色模式/.test(s)
)

/* ⑦ 崩溃取证（r70 新增）-------------------------------------------------- */
ok(
  '采集设备侧 faultlog（JSCrash/CppCrash/AppFreeze）',
  /FAULT_DIRS=/.test(s) && /data\/log\/faultlog/.test(s),
  'hilog 不保留崩溃堆栈；真正的死因在 /data/log/faultlog 下'
)
ok(
  'faultlog 只取本应用条目（名字含 bundleName）',
  /\*com\.lyldeer\.motrix\*/.test(s),
  '否则会把别的应用的崩溃日志一股脑拉回来'
)
ok(
  '生成 crash-trace.txt（退出码/kill/crash 关键字汇总）',
  /crash-trace\.txt/.test(s) && /exit with code/.test(s) && /PROCESS_KILL/.test(s),
  '判"闪退 vs 正常退出"先看它：exit code 0 = 正常退出'
)

/* ⑧ 采集完整性与易用性 ---------------------------------------------------- */
ok(
  '提供 --start/--stop 流式模式（hilog 环形缓冲≈10 秒）',
  /--start\)/.test(s) && /--stop\)/.test(s) && /hilog-live\.txt/.test(s)
)
ok(
  '采集启动/宿主状态文件',
  ['boot-stage.json', 'host-failed.json', 'spawn-probe.json', 'cli-probe.json',
    'wx-probe.json', 'window-geometry.json'].every((n) => s.includes(n))
)
ok(
  '采集托盘/通知/深链队列',
  ['tray-state.json', 'tray-cmd.jsonl', 'deeplink-cmd.jsonl', 'notify-queue.jsonl']
    .every((n) => s.includes(n))
)
ok('采集 ability-diag.log / arkts-diag.log', s.includes('ability-diag.log') && s.includes('arkts-diag.log'))
ok('采集 hilog 并有应用行过滤（hilog-app.txt）', /hilog-app\.txt/.test(s))
ok('采集设备信息 / 进程表 / 已安装包信息', s.includes('device-info.txt') && s.includes('processes.txt') && s.includes('bundle-info.txt'))
ok('生成 manifest.txt 与 build-info.txt', s.includes('manifest.txt') && s.includes('build-info.txt'))
ok('打 tar.gz 并打印路径', /tar -czf/.test(s) && /日志已导出/.test(s))
ok('说明必须在系统终端跑（沙箱内 hdc 连不上）', /必须在你自己的系统终端里跑/.test(s))

/* ⑧ set -e 纪律 ----------------------------------------------------------- */
ok(
  '脚本不启用 set -e（单文件失败不能截断整段导出）',
  !/^\s*set -e\b/m.test(s),
  'DSH 真机：set -e + 裸调用 redact_ready ⇒ host-ready 之后全丢'
)
ok(
  '所有允许失败的调用都带 `|| true`（不会有裸调用把流程带崩）',
  s
    .split('\n')
    .filter((line) => /^\s*(pull|pull_tail|pull_redacted) ["$]/.test(line))
    .every((line) => /\|\| true/.test(line)),
  '真机：裸调用返回 1 会让脚本从半路退出，后面的文件全丢'
)

console.log(fails === 0 ? `\n✅ ${oks} 项通过` : `\n❌ ${fails} 项失败（通过 ${oks}）`)
process.exit(fails === 0 ? 0 : 1)