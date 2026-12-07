#!/bin/sh
# gather-logs.sh — 一键导出 Motrix 真机诊断日志（HarmonyOS PC）
#
# ═══════════════════════════════════════════════════════════════════════════════
# 为什么必须在你自己的系统终端里跑：
#   hdc 需要用户域/USB 权限，DSH 沙箱里连不上设备（报 usb/uds 相关错误）。
#   本脚本只给你在自己的终端里执行，agent 不代跑 hdc。
#
# 用法（cd 到 codes/MotrixOHOS 仓库根）：
#   sh scripts/gather-logs.sh                     # 事后抓 → logs/export-<时间戳>/
#   sh scripts/gather-logs.sh /path/to/out        # 指定输出目录
#   sh scripts/gather-logs.sh --include-credentials  # 连活凭据（cookie/token/密码）一起导出（默认脱敏）
#   TAIL=60000 sh scripts/gather-logs.sh          # devecocli 多拉些 hilog（默认 40000 行）
#   NODE_TAIL=16777216 sh scripts/gather-logs.sh  # node-output.log 尾部字节上限（默认 8 MiB）
#   HDC=/path/to/hdc sh scripts/gather-logs.sh    # 显式指定 hdc（显式值不会被静默替换）
#
# ⭐ 要看一整段使用会话，必须用流式模式（hilog 环形缓冲只有 ~1MB ≈ 10 秒）：
#   sh scripts/gather-logs.sh --start             # 开始后台流式抓
#   ... 正常用 Motrix（冷启动 / 切系统深浅色 / 开关窗口 / 下载…）...
#   sh scripts/gather-logs.sh --stop              # 停止 + 打包
#   事后 `hilog -x` 只能拿到最后几秒，**复现"切主题没反应"这类问题时必须 --start**。
#
# 采集内容：
#   1) hilog：hilog-full.txt（原始全量）+ hilog-app.txt（只留本应用相关行，先看这个）
#      + 可选 hilog-motrix.txt（devecocli 按 bundle 过滤）
#   2) 启动/状态：boot-stage.json、host-ready.json（脱敏）、host-ready.dev.json（脱敏）、
#      host-failed.json、spawn-probe.json、cli-probe.json、wx-probe.json、window-geometry.json
#   3) 日志：ability-diag.log、arkts-diag.log、node-output.log（大文件只取尾部）
#   4) 主题/外观取证：settings.json（脱敏）+ theme-trace.txt（把 theme/colorMode 相关行抽出来）
#   5) 托盘/通知/深链队列：tray-state.json、tray-cmd.jsonl、deeplink-cmd.jsonl、notify-queue.jsonl
#   6) 设备信息、进程表、manifest（目录清单）、主机侧构建标识
#   7) 整个目录打 tar.gz，路径最后打印
#
# 安全边界（重要）：
#   · **默认不导出活凭据**：host-ready*.json 的 token/cookie、settings.json 的 password
#     一律替换成 <redacted>。确需原样时显式 --include-credentials。
#   · 拉文件前先 `test -f`，失败细节写进 `_hdc-errors.txt`（只靠 [skip] 分不清没权限/路径错）。
#   · 每次拉取先删本地旧文件 —— hdc 失败时旧文件会被误当成"刚拉下来的"（r57 踩过）。
#   · 脚本**不用 `set -e`**：单文件拉取失败不能把整段导出截断（历史教训）。
# ═══════════════════════════════════════════════════════════════════════════════

BUNDLE=com.lyldeer.motrix
PROJECT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
MODE=once
INCLUDE_CREDENTIALS=0
OUT=""

usage() {
  sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --start) MODE=start ;;
    --stop) MODE=stop ;;
    --include-credentials) INCLUDE_CREDENTIALS=1 ;;
    -h|--help) usage ;;
    -*) echo "!! 未知参数：$1（-h 看用法）" >&2; exit 2 ;;
    *) OUT=$1 ;;
  esac
  shift
done

OUT=${OUT:-"$PROJECT/logs/export-$(date +%Y%m%d-%H%M%S)"}
TAIL=${TAIL:-40000}
HOST_TAIL=${NODE_TAIL:-8388608}          # node-output.log 尾部上限：8 MiB
DIAG_TAIL=${DIAG_TAIL:-8388608}          # arkts/ability-diag.log 尾部上限：8 MiB
LIVE_DIR="$PROJECT/logs/.live"

# ── hdc 定位 ─────────────────────────────────────────────────────────────────
# 【显式指定必须被尊重】不能无条件 fallback：主人写 HDC=/wrong/path 时若被静默换掉，
# 会掩盖"你指定的那份不对"这个事实，卡在超时、排查方向全错。
HDC_EXPLICIT=0
if [ -n "${HDC:-}" ]; then HDC_EXPLICIT=1; fi
if [ "$HDC_EXPLICIT" = 0 ]; then
  HDC=$(command -v hdc 2>/dev/null || true)
  if [ -z "$HDC" ] || [ ! -x "$HDC" ]; then
    for c in "$HOME/.harmonybrew/bin/hdc" \
             /data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/sdk/default/openharmony/toolchains/hdc; do
      if [ -x "$c" ]; then HDC=$c; break; fi
    done
  fi
fi
if [ -z "${HDC:-}" ] || [ ! -x "$HDC" ]; then
  echo "!! 找不到 hdc${HDC_EXPLICIT:+（你显式指定的 $HDC 不可执行）}。请显式指定：" >&2
  echo "   HDC=<命令行工具>/sdk/default/openharmony/toolchains/hdc sh scripts/gather-logs.sh" >&2
  exit 2
fi

# ── 流式模式：--start ────────────────────────────────────────────────────────
if [ "$MODE" = start ]; then
  mkdir -p "$LIVE_DIR" || exit 2
  if [ -f "$LIVE_DIR/pid" ] && kill -0 "$(cat "$LIVE_DIR/pid")" 2>/dev/null; then
    echo "!! 已经在抓取中（PID $(cat "$LIVE_DIR/pid")）。结束请先跑： sh scripts/gather-logs.sh --stop" >&2
    exit 1
  fi
  : >"$LIVE_DIR/hilog-live.txt"
  # setsid：脱离当前终端会话，关掉终端也不断（没有 setsid 就用 nohup 兜底）
  if command -v setsid >/dev/null 2>&1; then
    setsid nohup "$HDC" shell "hilog" >>"$LIVE_DIR/hilog-live.txt" 2>&1 &
  else
    nohup "$HDC" shell "hilog" >>"$LIVE_DIR/hilog-live.txt" 2>&1 &
  fi
  echo $! >"$LIVE_DIR/pid"
  date '+%Y-%m-%d %H:%M:%S %z' >"$LIVE_DIR/started"
  echo "✅ 已开始流式抓取（PID $(cat "$LIVE_DIR/pid")）"
  echo "   设备日志 -> $LIVE_DIR/hilog-live.txt"
  echo "   现在去复现问题；结束后跑： sh scripts/gather-logs.sh --stop"
  echo "   ⚠ 主题问题建议顺手记录：当时系统是深还是浅、设置里选的是「跟随系统」还是显式深浅。"
  exit 0
fi

# ── 流式模式：--stop ─────────────────────────────────────────────────────────
SKIP_HILOG=0
if [ "$MODE" = stop ]; then
  if [ -f "$LIVE_DIR/pid" ]; then
    LPID=$(cat "$LIVE_DIR/pid")
    kill "$LPID" 2>/dev/null || true
    for _i in 1 2 3 4 5; do kill -0 "$LPID" 2>/dev/null || break; sleep 1; done
    kill -9 "$LPID" 2>/dev/null || true
    rm -f "$LIVE_DIR/pid"
    echo "== 已停止流式抓取（PID $LPID） =="
  else
    echo "!! 没找到正在进行的抓取（$LIVE_DIR/pid 不存在），回退到事后抓取" >&2
  fi
fi

mkdir -p "$OUT" || exit 2
: >"$OUT/_hdc-errors.txt"
PULL_OK=0
PULL_FAIL=0

say() { echo ""; echo "== $* =="; }
note_err() {
  printf -- '--- %s\n%s\n' "$1" "${2:-（无输出）}" >>"$OUT/_hdc-errors.txt"
}
is_shell_error() {
  # 设备端 shell 的报错会被并入 stdout，不能当文件内容
  head -c 400 "$1" 2>/dev/null | grep -qiE 'No such file|Permission denied|not found|^/bin/sh:|cannot open|Operation not permitted'
}

if [ "$MODE" = stop ] && [ -s "$LIVE_DIR/hilog-live.txt" ]; then
  cp "$LIVE_DIR/hilog-live.txt" "$OUT/hilog-full.txt"
  echo "   [live] 流式 hilog $(wc -l <"$OUT/hilog-full.txt") 行 -> hilog-full.txt"
  PULL_OK=$((PULL_OK + 1))
  SKIP_HILOG=1
fi

# ── 设备在不在 ───────────────────────────────────────────────────────────────
say "设备"
"$HDC" list targets 2>/dev/null | sed -n '1,5p' | tee "$OUT/devices.txt"
DEVICE_COUNT=$("$HDC" list targets 2>/dev/null | grep -c . || true)
if [ "${DEVICE_COUNT:-0}" = 0 ]; then
  echo "!! hdc 没有发现设备：请确认设备已连接、hdc server 正常（本脚本不负责启动 hdc server）。" >&2
  echo "   仍会继续尝试采集，但很可能全部 [skip]。" >&2
fi

# ── hilog ────────────────────────────────────────────────────────────────────
say "hilog"
if [ "$SKIP_HILOG" = 1 ]; then
  echo "   跳过事后 dump（已用 --start/--stop 的流式日志）"
else
  echo "   抓全量 hdc shell hilog -x"
  if "$HDC" shell "hilog -x" >"$OUT/hilog-full.txt" 2>"$OUT/hilog.err"; then
    [ -s "$OUT/hilog-full.txt" ] && echo "   [ok] hilog-full.txt（$(wc -l <"$OUT/hilog-full.txt") 行）"
  fi
  # devecocli：按 bundle 过滤 + level D。退化了也没关系，hilog-full 是安全网。
  NODE=$(command -v node 2>/dev/null || true)
  if [ -z "$NODE" ] && [ -x "$HOME/.harmonybrew/bin/node" ]; then NODE="$HOME/.harmonybrew/bin/node"; fi
  if [ -z "$NODE" ] && [ -x /data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/node/bin/node ]; then
    NODE=/data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/node/bin/node
  fi
  CLI=${DEVECO_CLI:-"$HOME/.harmonybrew/lib/node_modules/@deveco/deveco-code/node_modules/@deveco/deveco-cli/cli.js"}
  if [ -n "$NODE" ] && [ -f "$CLI" ]; then
    echo "   devecocli log --bundle-name $BUNDLE --level D --tail $TAIL"
    if "$NODE" "$CLI" log --bundle-name "$BUNDLE" --level D --tail "$TAIL" \
        >"$OUT/hilog-motrix.txt" 2>>"$OUT/hilog.err" && [ -s "$OUT/hilog-motrix.txt" ]; then
      echo "   [ok] hilog-motrix.txt（$(wc -l <"$OUT/hilog-motrix.txt") 行）"
    else
      rm -f "$OUT/hilog-motrix.txt"
      echo "   [skip] devecocli 没拿到（不致命，hilog-full.txt 兜底）"
    fi
  else
    echo "   [info] 没找到 node/devecocli，只靠 hilog-full.txt"
  fi
fi

# 应用相关行单独抽一份：全量 hilog 里绝大多数是系统噪音，排查先看这个
if [ -s "$OUT/hilog-full.txt" ]; then
  grep -iE 'MOTRIX-|motrix|aria2|finalize-fs|com\.lyldeer\.motrix' \
    "$OUT/hilog-full.txt" >"$OUT/hilog-app.txt" 2>/dev/null || true
  if [ -s "$OUT/hilog-app.txt" ]; then
    echo "   [ok] hilog-app.txt（应用相关 $(wc -l <"$OUT/hilog-app.txt") 行）"
  else
    echo "   [warn] hilog-app.txt 为空：这段窗口里应用没打日志（或已被缓冲冲掉）"
  fi
fi

# ── 定位设备数据根 ───────────────────────────────────────────────────────────
# App 视角 /data/storage/el2/base → hdc 视角 /data/app/el2/100/base/<bundle>
ROOT="/data/app/el2/100/base/$BUNDLE"
FILES="$ROOT/haps/entry/files"
DATA="$FILES/motrix"            # MOTRIX_DATA_DIR（宿主/原生侧）
HOME_DIR="$FILES"               # 动态沙箱时两者一起搬

# 【教训】只看 `test -d <目录>` 会误判：CUSTOM_SANDBOX 下 appdata 下可能是**空壳目录**，
# 真正文件仍在 /data/app/el2/100/base/...。以"该候选下真有 boot-stage.json / node-output.log"
# 为准来挑根目录，而不是"目录存在"。
say "数据目录"
FOUND=0
for candidate in \
  "$FILES" \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix/haps/entry/files \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix/files \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix ; do
  if "$HDC" shell "test -f $candidate/boot-stage.json || test -f $candidate/node-output.log" >/dev/null 2>&1; then
    FILES="$candidate"
    DATA="$FILES/motrix"
    HOME_DIR="$FILES"
    FOUND=1
    echo "[sandbox] 使用数据目录（已确认含状态文件）: $FILES"
    break
  fi
done
if [ "$FOUND" = 0 ]; then
  echo "[warn] 所有候选路径都没找到 boot-stage.json / node-output.log，仍按默认路径尝试" >&2
  echo "       （状态文件可能 [skip]，但 hilog 仍会导出）" >&2
fi
echo "FILES=$FILES"
echo "DATA=$DATA"

# ── 拉取原语 ─────────────────────────────────────────────────────────────────
# pull <远端> <本地名>：删旧 → test -f → file recv → cat 兜底 → 校验不是 shell 报错
pull() {
  remote=$1; name=$2
  rm -f "$OUT/$name" "$OUT/.probe.tmp"
  if ! "$HDC" shell "test -f $remote" >"$OUT/.probe.tmp" 2>&1; then
    note_err "$name:test" "$(head -3 "$OUT/.probe.tmp" 2>/dev/null)"
    rm -f "$OUT/.probe.tmp"
    echo "   [skip] $name（设备上不存在 / 无权限）"
    PULL_FAIL=$((PULL_FAIL + 1))
    return 1
  fi
  rm -f "$OUT/.probe.tmp"
  if "$HDC" file recv "$remote" "$OUT/$name" >"$OUT/.probe.tmp" 2>&1 && [ -s "$OUT/$name" ]; then
    rm -f "$OUT/.probe.tmp"
    echo "   [ok]   $name"
    PULL_OK=$((PULL_OK + 1))
    return 0
  fi
  note_err "$name:file-recv" "$(head -3 "$OUT/.probe.tmp" 2>/dev/null)"
  if "$HDC" shell "cat $remote" >"$OUT/$name" 2>"$OUT/.probe.tmp" && [ -s "$OUT/$name" ]; then
    if is_shell_error "$OUT/$name"; then
      note_err "$name:cat" "$(head -2 "$OUT/$name" 2>/dev/null)"
      rm -f "$OUT/$name"
      echo "   [skip] $name（cat 只拿回 shell 报错）"
      PULL_FAIL=$((PULL_FAIL + 1))
      return 1
    fi
    rm -f "$OUT/.probe.tmp"
    echo "   [cat]  $name"
    PULL_OK=$((PULL_OK + 1))
    return 0
  fi
  note_err "$name:cat" "$(head -3 "$OUT/.probe.tmp" 2>/dev/null)"
  rm -f "$OUT/.probe.tmp" "$OUT/$name"
  echo "   [skip] $name"
  PULL_FAIL=$((PULL_FAIL + 1))
  return 1
}

# pull_tail <远端> <本地名> <字节上限>：大文件只取尾部
pull_tail() {
  remote=$1; name=$2; bytes=$3
  rm -f "$OUT/$name"
  if ! "$HDC" shell "test -f $remote" >/dev/null 2>&1; then
    echo "   [skip] $name（设备上不存在 / 无权限）"
    note_err "$name:test" "test -f 未通过"
    PULL_FAIL=$((PULL_FAIL + 1))
    return 1
  fi
  SIZE=$("$HDC" shell "stat -c %s $remote 2>/dev/null" 2>/dev/null | tr -d '\r' \
          | sed -n 's/^\([0-9][0-9]*\)$/\1/p' | head -1)
  case "$SIZE" in ''|*[!0-9]*) SIZE=0 ;; esac
  if [ "$SIZE" -gt "$bytes" ]; then
    if "$HDC" shell "tail -c $bytes $remote" >"$OUT/$name" 2>"$OUT/.probe.tmp" && [ -s "$OUT/$name" ] \
       && ! is_shell_error "$OUT/$name"; then
      rm -f "$OUT/.probe.tmp"
      echo "   [tail] $name（$SIZE B → 最后 $bytes B）"
      PULL_OK=$((PULL_OK + 1))
      return 0
    fi
    # 尾部策略失败就退回普通 pull（下面会重新 test -f / 记录错误）
    rm -f "$OUT/$name" "$OUT/.probe.tmp"
  fi
  if pull "$remote" "$name"; then return 0; fi
  return 1
}

# read_remote <远端>：把内容打到 stdout（不走 file recv，供脱敏管道用）
# 通道：普通 cat → hdc shell -b <bundle> cat（应用身份）→ hdc file recv -b
read_remote() {
  remote=$1
  rm -f "$OUT/.read.tmp"
  if "$HDC" shell "cat $remote" >"$OUT/.read.tmp" 2>"$OUT/.read.err" && [ -s "$OUT/.read.tmp" ] \
     && ! is_shell_error "$OUT/.read.tmp"; then
    cat "$OUT/.read.tmp"; rm -f "$OUT/.read.tmp" "$OUT/.read.err"; return 0
  fi
  if "$HDC" shell -b "$BUNDLE" "cat $remote" >"$OUT/.read.tmp" 2>"$OUT/.read.err" && [ -s "$OUT/.read.tmp" ] \
     && ! is_shell_error "$OUT/.read.tmp"; then
    cat "$OUT/.read.tmp"; rm -f "$OUT/.read.tmp" "$OUT/.read.err"; return 0
  fi
  if "$HDC" file recv -b "$BUNDLE" "$remote" "$OUT/.read.tmp" >"$OUT/.read.err" 2>&1 && [ -s "$OUT/.read.tmp" ]; then
    cat "$OUT/.read.tmp"; rm -f "$OUT/.read.tmp" "$OUT/.read.err"; return 0
  fi
  note_err "$(basename "$remote"):read" "$(head -3 "$OUT/.read.err" 2>/dev/null)"
  rm -f "$OUT/.read.tmp" "$OUT/.read.err"
  return 1
}

# 脱敏：token/cookie/password/secret 的值一律打码（键名保留，结构不变）
redact_stream() {
  sed -E 's/("(token|cookie|password|secret|credential|accessToken|refreshToken)"[[:space:]]*:[[:space:]]*")[^"]*"/\1<redacted>"/g'
}

# pull_redacted <远端> <本地名>：先取回再脱敏；取不到就 [skip]
pull_redacted() {
  remote=$1; name=$2
  rm -f "$OUT/$name"
  if read_remote "$remote" 2>/dev/null | redact_stream >"$OUT/.redacted.tmp" && [ -s "$OUT/.redacted.tmp" ]; then
    mv "$OUT/.redacted.tmp" "$OUT/$name"
    echo "   [redacted] $name（token/cookie/password 已打码）"
    PULL_OK=$((PULL_OK + 1))
    return 0
  fi
  rm -f "$OUT/.redacted.tmp"
  echo "   [skip] $name"
  PULL_FAIL=$((PULL_FAIL + 1))
  return 1
}

# ── 启动 / 状态文件 ─────────────────────────────────────────────────────────
say "启动与状态文件"
for name in boot-stage.json host-failed.json spawn-probe.json cli-probe.json window-geometry.json; do
  pull "$FILES/$name" "$name" || true
done
# host-ready*.json 含活凭据 ⇒ 默认脱敏；--include-credentials 才原样
if [ "$INCLUDE_CREDENTIALS" = 1 ]; then
  pull "$FILES/host-ready.json" "host-ready.json" || true
  pull "$FILES/host-ready.dev.json" "host-ready.dev.json" || true
else
  pull_redacted "$FILES/host-ready.json" "host-ready.json" || true
  pull_redacted "$FILES/host-ready.dev.json" "host-ready.dev.json" || true
fi
pull "$DATA/wx-probe.json" "wx-probe.json" || true

# ── 应用日志（大文件只取尾部）────────────────────────────────────────────────
say "应用日志"
pull_tail "$FILES/node-output.log" "node-output.log" "$HOST_TAIL" || true
pull_tail "$FILES/arkts-diag.log" "arkts-diag.log" "$DIAG_TAIL" || true
pull_tail "$FILES/ability-diag.log" "ability-diag.log" "$DIAG_TAIL" || true

# ── 崩溃/冻屏取证（faultlog）────────────────────────────────────────────────
# 【为什么必须有】hilog 只是实时流水，进程被 kill 或信号打死时**通常不留痕**；
# 真正的死因在 `/data/log/faultlog/` 下（JSCrash / CppCrash / AppFreeze），
# 由 faultloggerd 落盘。r70 之前本脚本完全没采这块 —— 2026-12-06 那次"闪退"
# 导出里就找不到任何崩溃证据，只能靠 hilog 侧推（结论是"正常退出 exit 0"）。
# 路径按 OHOS 顺序尝试；设备侧可能需要 shell 权限，失败只记 _hdc-errors.txt。
say "崩溃/冻屏取证（faultlog）"
# ★ 文件名**不一定是** "包名"，OHOS 的真实命名是：
#     cppcrash-<pid>-<ts>.json / jscrash-<包名>-<ts>.log / appfreeze-<包名>-<ts>.log
# r70 第一版按 "*包名*" 过滤，结果 cppcrash-14537-... 因为不含包名被**整个漏掉**
# （2026-12-06 那次真崩就是这么丢的）。现在改成两段式：
#   ① 名字里带包名 → 直接收；
#   ② 否则按 "<类型>-<pid>-" 取出 pid，再用 `ls -l /proc/<pid>` 校验已消失
#      （崩溃进程必然已不在），并且在 hilog 里见过该 pid → 收。
# 宁可多收几个也别漏，反正都是本机同一时段的小文本。
FAULT_DIRS="/data/log/faultlog/faultlogger /data/log/faultlog/temp /data/log/faultlog"
FAULT_FOUND=0
for d in $FAULT_DIRS; do
  NAMES=$("$HDC" shell "ls -1t $d 2>/dev/null | head -40" 2>/dev/null | tr -d '\r' || true)
  [ -n "$NAMES" ] || continue
  for n in $NAMES; do
    KEEP=0
    case "$n" in
      *com.lyldeer.motrix*) KEEP=1 ;;
      cppcrash-*|jscrash-*|appfreeze-*|*.dmp)
        # 取 "类型-<pid>-" 或 "类型-<pid>." 里的 pid
        FPID=$(printf '%s' "$n" | sed -n 's/^[a-z]*-\{0,1\}\([0-9][0-9]*\).*/\1/p')
        if [ -n "$FPID" ]; then
          # 崩溃进程已消失（/proc/<pid> 不存在）或 hicollie 里见过它
          if ! "$HDC" shell "test -d /proc/$FPID" >/dev/null 2>&1; then KEEP=1; fi
          if [ "$KEEP" = 0 ] && grep -q " $FPID " "$OUT/hilog-full.txt" 2>/dev/null; then KEEP=1; fi
        fi
        ;;
    esac
    [ "$KEEP" = 1 ] || continue
    pull "$d/$n" "faultlog_$(echo "$d" | tr '/' '_')_$n" || true
    FAULT_FOUND=$((FAULT_FOUND + 1))
  done
done
# 顺带把目录清单也留下：能看到还有哪些（含别的应用的）以及时间
{
  echo "## /data/log/faultlog 目录清单"
  for d in $FAULT_DIRS; do
    echo "### $d"
    "$HDC" shell "ls -lat $d 2>/dev/null | head -20" 2>&1 | tr -d '\r' || true
    echo
  done
} >"$OUT/faultlog-manifest.txt" 2>&1 || true
if [ "$FAULT_FOUND" = 0 ]; then
  echo "   [info] 没采到本应用 faultlog 条目（看 faultlog-manifest.txt 判断是'没崩过'还是'读不到目录'）"
else
  echo "   [ok] faultlog 条目 $FAULT_FOUND 个"
fi

# ── 崩溃/冻屏线索汇总（hilog 侧）─────────────────────────────────────────────
# 把"进程异常结束"的痕迹抽成一份小文件，避免在 1MB+ 的 hilog 里翻。
CRASH_TRACE="$OUT/crash-trace.txt"
if [ -s "$OUT/hilog-full.txt" ]; then
  {
    echo "### 采集时间：$(date '+%Y-%m-%d %H:%M:%S %z')"
    echo
    echo "## 0) 结论速览（先看这一段）"
    # exit code:0 = 正常退出；signal:N = 被杀/崩（6=SIGABRT, 9=SIGKILL, 11=SIGSEGV）
    ABORT_LINE=$(grep -iE 'Unexpected call: exit\(' "$OUT/hilog-full.txt" 2>/dev/null | tail -1)
    # 注意：`grep -c` 无匹配时会**输出 0 并返回 1**，再 `|| echo 0` 就变成 "0\n0"。
    # 统一走同一条 `tr -cd 0-9` 只留数字，空则补 0。
    num() { printf '%s' "${1:-}" | tr -cd '0-9'; }
    CPPCRASH=$(num "$(grep -icE 'reason=Cpp Crash|cppcrash-' "$OUT/hilog-full.txt" 2>/dev/null)")
    SING6=$(num "$(grep -cE 'exit with signal:6' "$OUT/hilog-full.txt" 2>/dev/null)")
    CPPCRASH=${CPPCRASH:-0}
    SING6=${SING6:-0}
    if [ -n "$ABORT_LINE" ]; then
      echo "!! 检测到 exit() 被 appspawn 拦截 → SIGABRT："
      echo "   $ABORT_LINE"
      echo "   含义：进程里有人调了 exit()/abort()，而 appspawn 只允许 _exit，于是 abort。"
      echo "   这不是 Java/ArkTS 异常，也不会有 host-failed.json（绕过 JS 层）。"
    fi
    [ "${CPPCRASH:-0}" -gt 0 ] && echo "!! CppCrash 事件 $CPPCRASH 条（见下方 faultlog 条目里的堆栈）"
    [ "${SING6:-0}" -gt 0 ] && echo "!! exit with signal:6（SIGABRT）$SING6 次"
    [ -z "$ABORT_LINE" ] && [ "${CPPCRASH:-0}" -eq 0 ] && [ "${SING6:-0}" -eq 0 ] \
      && echo "（未发现 abort/crash 迹象；若进程消失请对照下面的 exit code）"
    echo
    echo "## 1) 进程退出 / 被杀（exit code 是判据：0=正常退出，非 0=异常）"
    grep -iE 'appspawn.*(com\.lyldeer\.motrix|motrix).*(exit with code|signal)' "$OUT/hilog-full.txt" 2>/dev/null | tail -20 \
      || echo "（没找到 appspawn 退出记录）"
    echo
    echo "## 2) PROCESS_KILL / PROCESS_CRASH / 崩溃相关 hisysevent"
    grep -iE 'PROCESS_KILL|PROCESS_CRASH|APP_CRASH|APP_FREEZE|JSCRASH|CPPCRASH|AppRecovery' "$OUT/hilog-full.txt" 2>/dev/null \
      | grep -iE 'motrix' | tail -20 || echo "（没有本应用的 kill/crash 事件）"
    echo
    echo "## 3) 崩溃/冻屏关键字"
    grep -inE 'jscrash|cppcrash|appfreeze|faultlog|Fault thread|Reason:Signal|Reason:Error|Stacktrace|SIGSEGV|SIGABRT|SIGSYS|SIGILL|SIGBUS|wait timeout|THREAD_BLOCK' "$OUT/hilog-full.txt" 2>/dev/null \
      | grep -iE 'motrix|lyldeer' | tail -30 || echo "（没有崩溃/冻屏关键字）"
    echo
    echo "## 4) 预退出检查（PREPARE_APP_TERMINATE 被拒 ⇒ 曾发起过一次退出流程）"
    grep -iE 'PREPARE_APP_TERMINATE|CheckPrepareTerminateTokens' "$OUT/hilog-full.txt" 2>/dev/null | tail -10 \
      || echo "（无）"
  } >> "$CRASH_TRACE" 2>&1
  if [ -s "$CRASH_TRACE" ]; then
    echo "   [ok] crash-trace.txt（$(wc -l <"$CRASH_TRACE") 行；判闪退还是正常退出先看它）"
  fi
fi

# ── 托盘 / 通知 / 深链队列 ──────────────────────────────────────────────────
say "托盘与通知状态"
for pair in \
  "$DATA/tray-state.json:tray-state.json" \
  "$DATA/tray-cmd.jsonl:tray-cmd.jsonl" \
  "$DATA/deeplink-cmd.jsonl:deeplink-cmd.jsonl" \
  "$DATA/notify-queue.jsonl:notify-queue.jsonl" \
  "$DATA/.port-platform-defaults:.port-platform-defaults"; do
  pull "${pair%%:*}" "${pair##*:}" || true
done

# ── 设置（主题问题必看）────────────────────────────────────────────────────
say "设置（脱敏）"
if [ "$INCLUDE_CREDENTIALS" = 1 ]; then
  pull "$DATA/settings.json" "settings.json" || true
else
  pull_redacted "$DATA/settings.json" "settings.json" || true
fi

# ── 主题/外观取证：把关键行抽成一份小文件 ───────────────────────────────────
say "主题/外观取证"
THEME_TRACE="$OUT/theme-trace.txt"
: >"$THEME_TRACE"
{
  echo "### 采集时间：$(date '+%Y-%m-%d %H:%M:%S %z')"
  echo
  echo "## settings.json 里的外观设置"
  if [ -s "$OUT/settings.json" ]; then
    grep -E '"(theme|language|reduceMotion|colorMode)"' "$OUT/settings.json" 2>/dev/null | head -20 \
      || echo "（settings.json 里没找到外观键）"
  else
    echo "（settings.json 没拉到）"
  fi
  echo
  echo "## arkts-diag.log：颜色模式/主题相关行（时间顺序）"
  if [ -s "$OUT/arkts-diag.log" ]; then
    grep -iE 'colorMode|color-scheme|theme|platform|onSystemConfigurationUpdated|publishSystemAppearance|MOTRIX-BOOT|mtx-booting' \
      "$OUT/arkts-diag.log" 2>/dev/null | tail -400 || true
  else
    echo "（arkts-diag.log 没拉到）"
  fi
  echo
  echo "## ability-diag.log：颜色模式相关行"
  if [ -s "$OUT/ability-diag.log" ]; then
    grep -iE 'colorMode|theme|appearance|onSystemConfigurationUpdated' "$OUT/ability-diag.log" 2>/dev/null | tail -200 || true
  else
    echo "（ability-diag.log 没拉到）"
  fi
  echo
  echo "## hilog-app.txt：颜色模式/主题相关行"
  if [ -s "$OUT/hilog-app.txt" ]; then
    grep -iE 'colorMode|color-scheme|theme|appearance' "$OUT/hilog-app.txt" 2>/dev/null | tail -300 || true
  else
    echo "（hilog-app.txt 没拉到）"
  fi
} >>"$THEME_TRACE" 2>&1
if [ -s "$THEME_TRACE" ]; then
  echo "   [ok] theme-trace.txt（$(wc -l <"$THEME_TRACE") 行；排查主题问题先看它）"
fi

# ── 目录清单 / 进程 / 设备信息 ──────────────────────────────────────────────
say "目录清单与进程"
{
  echo "## $FILES"
  "$HDC" shell "ls -la $FILES" 2>&1 | tr -d '\r' || true
  echo
  echo "## $DATA"
  "$HDC" shell "ls -la $DATA" 2>&1 | tr -d '\r' || true
  echo
  echo "## $DATA/plugins"
  "$HDC" shell "ls -la $DATA/plugins" 2>&1 | tr -d '\r' || true
} >"$OUT/manifest.txt" 2>&1 || true
echo "   [ok] manifest.txt"

{
  echo "## ps -A（只看本应用/引擎）"
  "$HDC" shell "ps -A 2>/dev/null | grep -E 'motrix|aria2|finalize'" 2>&1 | tr -d '\r' || true
} >"$OUT/processes.txt" 2>&1 || true
echo "   [ok] processes.txt"

say "设备信息"
{
  for p in const.product.model const.product.brand const.product.software.version \
           const.product.name const.ohos.fullname const.ohos.apiversion; do
    printf '%s=' "$p"
    "$HDC" shell "param get $p" 2>/dev/null | tr -d '\r\n'
    echo
  done
  echo "bundle=$BUNDLE"
  echo "collected_at=$(date '+%Y-%m-%d %H:%M:%S %z')"
} >"$OUT/device-info.txt" 2>&1 || true
echo "   [ok] device-info.txt"

# 已安装包信息（versionCode/versionName，核对日志属于哪个包）
"$HDC" shell "bm dump -n $BUNDLE" 2>/dev/null | tr -d '\r' | head -c 200000 >"$OUT/bundle-info.txt" || true
if [ -s "$OUT/bundle-info.txt" ] && ! grep -qiE 'error|not found' "$OUT/bundle-info.txt"; then
  echo "   [ok] bundle-info.txt"
else
  rm -f "$OUT/bundle-info.txt"
  echo "   [skip] bundle-info.txt（bm dump 不可用）"
fi

# ── 主机侧构建标识 ──────────────────────────────────────────────────────────
say "主机侧构建标识"
{
  echo "project=$PROJECT"
  echo "collect_script=gather-logs.sh"
  if [ -f "$PROJECT/AppScope/app.json5" ]; then
    grep -E '"(versionCode|versionName|bundleName)"' "$PROJECT/AppScope/app.json5" 2>/dev/null || true
  fi
  HAP="$PROJECT/entry/build/default/outputs/default/entry-default-signed.hap"
  if [ -f "$HAP" ]; then
    echo "local_hap=$(basename "$HAP")"
    echo "local_hap_size=$(wc -c <"$HAP" 2>/dev/null | tr -d ' ')"
    md5sum "$HAP" 2>/dev/null || md5 "$HAP" 2>/dev/null || true
  else
    echo "local_hap=（未构建）"
  fi
} >"$OUT/build-info.txt" 2>&1 || true
echo "   [ok] build-info.txt"

# ── 收尾 ────────────────────────────────────────────────────────────────────
rm -f "$OUT"/.probe.tmp "$OUT"/.read.tmp "$OUT"/.read.err "$OUT"/.redacted.tmp
[ -s "$OUT/_hdc-errors.txt" ] || rm -f "$OUT/_hdc-errors.txt"
[ -s "$OUT/hilog.err" ] || rm -f "$OUT/hilog.err"

if [ "$MODE" = stop ] && [ -d "$LIVE_DIR" ]; then
  rm -f "$LIVE_DIR/hilog-live.txt" "$LIVE_DIR/started"
fi

echo
echo "== 汇总 =="
echo "   成功拉取：$PULL_OK 个文件；跳过/失败：$PULL_FAIL 个"
if [ -f "$OUT/_hdc-errors.txt" ]; then
  echo "   失败细节见 _hdc-errors.txt（发日志时一起带上）"
fi

ARCHIVE="${OUT%/}.tar.gz"
if tar -czf "$ARCHIVE" -C "$OUT" . 2>/dev/null; then
  echo ""
  echo "✅ 日志已导出：$ARCHIVE"
  echo "   目录：$OUT"
  echo "   先看：theme-trace.txt（主题/颜色模式）→ hilog-app.txt（应用行）→ node-output.log 末尾"
  echo "   下次要抓整段会话：先 --start，复现完再 --stop（事后 dump 只有 ~10 秒）。"
else
  echo ""
  echo "✅ 日志已导出到目录：$OUT（tar 打包失败，直接发目录也行）"
fi

if [ "$PULL_OK" = 0 ]; then
  echo "!! 一个文件都没拉到 —— 大概率 hdc 连不上设备，或数据目录不对。" >&2
  exit 3
fi
exit 0