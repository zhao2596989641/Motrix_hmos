#!/bin/sh
# 从真机把 Motrix 的诊断日志拉到本机（在**用户自己的系统终端**里跑；沙箱内 hdc 连不上设备，
# 会报 usb/uds 相关错误——hdc 服务必须跑在用户域）。
#
# 用法（cd 到本仓库 codes/MotrixOHOS）：
#   hdc 已在 PATH 上时：
#     sh scripts/gather-logs.sh /storage/Users/currentUser/Documents/codes/Motrix/logs
#   或显式指定 hdc（CLT 里那份）：
#     HDC=/data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/sdk/default/openharmony/toolchains/hdc \
#       sh scripts/gather-logs.sh /storage/Users/currentUser/Documents/codes/Motrix/logs
#   输出目录省略时默认 ./logs。
set -eu
OUT=${1:-./logs}
# 没显式给就用 PATH 里的 hdc（本机 harmonybrew 也装了一份）
HDC=${HDC:-$(command -v hdc || true)}
if [ -z "$HDC" ] || [ ! -x "$HDC" ]; then
  echo "!! 找不到 hdc：请导出 HDC=<命令行工具>/sdk/default/openharmony/toolchains/hdc" >&2
  exit 2
fi

FILES=/data/app/el2/100/base/com.lyldeer.motrix/haps/entry/files
# r62：CUSTOM_SANDBOX（动态沙箱）若生效，数据根目录会搬到用户目录下。
# 探测一下备用路径，存在就用它（不破坏旧行为）。
set +e
for candidate in \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix/haps/entry/files \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix/files \
  /storage/Users/currentUser/appdata/com.lyldeer.motrix ; do
  if [ -d "$candidate" ]; then
    FILES="$candidate"
    echo "[sandbox] 使用动态沙箱数据目录: $FILES"
    break
  fi
done
set -e
DATA="$FILES/motrix"   # 宿主/原生侧数据目录（MOTRIX_DATA_DIR）
mkdir -p "$OUT"

# 「设备上的相对路径 : 本机文件名」——左边相对 FILES/$DATA 二选一
pull() {
  remote="$1"
  local_name="$2"
  # 先删本地旧文件：hdc 连不上时 file recv 会失败但旧文件还在，
  # 原来的 [ -s ] 判断会把旧文件当成“刚拉下来的”，造成假成功（r57 踩过）。
  rm -f "$OUT/$local_name"
  # ★ r65：先问设备端文件到底在不在。以前不做这一步，任何缺失文件都会走 cat 兜底，
  # 而 hdc 会把设备 shell 的报错（"No such file or directory"）并进 stdout ⇒
  # 落盘成一个"非空但内容是报错"的假文件，脚本还打印 [cat] 返回成功。
  # 真机上 logs/host-failed.json 里存的正是那句 cat 报错，把排查带偏过。
  if ! "$HDC" shell "test -f $remote" >/dev/null 2>&1; then
    echo "[skip] $local_name（设备上不存在）"
    return 1
  fi
  if "$HDC" file recv "$remote" "$OUT/$local_name" >/dev/null 2>&1 && [ -s "$OUT/$local_name" ]; then
    echo "[ok]   $local_name"
    return 0
  fi
  # 有的文件权限受限：退化成 shell cat 再落盘
  if "$HDC" shell "cat $remote" > "$OUT/$local_name" 2>/dev/null && [ -s "$OUT/$local_name" ]; then
    # 再核一遍：内容像"设备端 shell 报错"就不算成功
    if head -c 400 "$OUT/$local_name" 2>/dev/null | grep -qiE 'No such file|Permission denied|not found|^/bin/sh:|cannot open'; then
      rm -f "$OUT/$local_name"
      echo "[skip] $local_name（cat 只拿回 shell 报错）"
      return 1
    fi
    echo "[cat]  $local_name"
    return 0
  fi
  rm -f "$OUT/$local_name"
  echo "[skip] $local_name"
  return 1
}

# ★ r65：含活凭据的文件默认**不导出**。
#   host-ready.dev.json 里有 operator token 与 session cookie（debug 包才生成），
#   而这个脚本的用途恰恰是"打日志发给别人排障" ⇒ 默认排除，需要时显式 --include-credentials。
redact_credentials() {
  if "$HDC" shell "cat $1" 2>/dev/null | sed -E 's/("(cookie|token)"[[:space:]]*:[[:space:]]*")[^"]*"/\1<redacted>"/g' > "$OUT/$2" 2>/dev/null && [ -s "$OUT/$2" ]; then
    echo "[redacted] $2（已脱敏 cookie/token）"
    return 0
  fi
  rm -f "$OUT/$2"
  echo "[skip] $2"
  return 1
}

# 沙箱根（ArkTS / 宿主写在这里）
pull "$FILES/host-failed.json" "host-failed.json" || true
for name in ability-diag.log arkts-diag.log node-output.log boot-stage.json \
            spawn-probe.json cli-probe.json window-geometry.json; do
  pull "$FILES/$name" "$name" || true
done

# 含活凭据：默认脱敏；显式 --include-credentials 才原样导出
case " $* " in
  *" --include-credentials "*)
    pull "$FILES/host-ready.dev.json" "host-ready.dev.json" || true
    ;;
  *)
    redact_credentials "$FILES/host-ready.dev.json" "host-ready.dev.json" || true
    ;;
esac

# 数据目录（原生探针 / 宿主状态）
pull "$DATA/wx-probe.json" "wx-probe.json" || true
pull "$DATA/tray-state.json" "tray-state.json" || true

echo "日志已保存到 $OUT/"
if [ -f "$OUT/wx-probe.json" ]; then
  echo "wx-probe.json: $(cat "$OUT/wx-probe.json")"
else
  echo "!! 没有 wx-probe.json —— 装的是 r47 及之后的包吗？（r47 起才会写这个探针）" >&2
fi
