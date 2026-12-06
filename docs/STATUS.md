# 项目状态（从这里继续）

> **本文件是唯一权威的"当前状态"**。任何对话接手先读这里，再读
> [worklog/](worklog/) 对应的分工日志。
>
> 规矩（2026-12-01 维护者定）：**改完就更新，更新就提交**。
> 对话可能丢失，但 git 里的记录不会 —— 所以状态必须落在仓库里，不能只存在对话上下文里。

**最后更新**：2026-12-06 23:15（bug 修复对话：分析闪退日志——结论是正常退出；日志脚本补齐崩溃取证。上游对话同日 17:40 完成 v2.5.2 评估）

---

## 一、当前基线

| 项 | 值 |
|---|---|
| 仓库 HEAD | r69 修复提交 + 其后的文档提交（以 `git log -1` 为准） |
| 工作区状态 | 干净 |
| 当前版本 | `2.4.5.69` / `versionCode 240500069` / 徽章 `r69` |
| 最新产物 | `Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.69-debug-signed-r69.hap`<br>196,567,475 B · MD5 `b959e75ee253a44a23a99bc3b9b52be7` |
| 产物状态 | ✅ `verify-hap` 全绿 · ⏳ **待真机验证** |
| 上一版（回退点） | r68：MD5 `33870f9189532b71e8c094d7260f6b6a`；r67：`6ecaee16ac25a84859982f9d7c06b737`（维护者已真机验证）；r66：`b8728467a4e1b61dae3e7a5ce849b938` |

## 二、对话分工

| 对话 | 职责 | 日志 |
|---|---|---|
| **上游功能跟进**（当前） | 跟踪 Motrix 上游版本、评估移植、维护同步基线 | [worklog/upstream.md](worklog/upstream.md) |
| bug 修复 | 真机验证、缺陷定位与修复 | [worklog/bugfix.md](worklog/bugfix.md) |
| 主线功能 | 新功能开发、界面与系统集成 | [worklog/main.md](worklog/main.md) |

> 多对话并行时的写文件纪律：**只往自己那份 worklog 追加**，
> `STATUS.md` 只在"状态确实变了"时改（改之前重读一遍，避免覆盖别人的更新），
> `CHANGELOG.md` 按轮次追加、不重排。

## 三、未提交改动的处理规则

> r65/r66 已于 2026-12-01 提交进 `f3f9ca1`。以下是**每次提交前**都要注意的：

1. **`build-profile.json5` 可能含本机真实签名口令与路径**（构建脚本会把占位符替换成本机值）。
   提交前先 `git checkout -- build-profile.json5`，再 `git status --short` 确认。
2. 上游基线不是 tag `v2.4.5`，是提交 `e17aed07`，见 [worklog/upstream.md](worklog/upstream.md)。

## 四、已经做完的

| 域 | 状态 |
|---|---|
| HTTP 下载 / 暂停 / 续传 / 删除（含文件） | ✅ 真机验收 |
| 任务与设置持久化、后台下载、引擎就绪 | ✅ |
| 系统通知、中英文、深浅色、沉浸式标题栏 | ✅ |
| 托盘（单色图标 / 左键面板 / 右键菜单 / 关窗收托盘）、Dock 进度 | ✅ |
| 深链 `magnet:` / `.torrent` 文件关联 | ✅ 已实现 |
| 浏览器扩展（MDXP 配对） | ✅ r56 真机联通 |
| 命令行工具 `@motrix/cli` | ✅ r63 真机一键安装 |
| FFmpeg（媒体合流/探测） | ✅ r64 随包自建最小构建 |
| 窗口冷启动居中 + 34 项审查修复 | ✅ r65 真机验证 |
| 托盘「打开文件位置」+ 文件管理器拉起修复 | ✅ r66 已出包，待验 |
| **跟随系统颜色模式运行期不跟随** | ✅ r67 修复，维护者真机确认（Web UI 已跟随） |
| **三键配色不跟随深色 / 托盘速度图配色** | ✅ r68 修复（运行期同步刷三键 + 托盘对齐主界面 chart token），⏳ 待真机验证 |
| **托盘点「打开文件位置」顺带弹主窗口** | ✅ r69 修复（面板只 terminateSelf，不再发"打开主窗口"事件），⏳ 待真机验证 |

## 五、还没做 / 待验

### 高优先级

0. **确认"闪退"是不是用户主动退出**（2026-12-06 那次）——日志显示 exit code 0、
   `Kill Reason:app exit`，**没有崩溃堆栈**；若是托盘右键"退出"触发的就属预期。
   真异常是「后台 Ability 被销毁 → 整进程退出」（单进程模型），待确认后再排期拆独立进程。

1. **r69 真机验证**（清单见 [testplans/r69.md](testplans/r69.md)）——重点：
   托盘面板点「打开文件位置」只开文件管理器、**不弹主窗口**；面板收起后能再次唤出；
   「打开 Motrix」按钮仍正常。同时带走 r68（[testplans/r68.md](testplans/r68.md)，三键配色 +
   托盘速度图配色）与 r66 的 8 项（[testplans/r66.md](testplans/r66.md)）。
2. **打 tag** `v0.2.0-harmonyos`，与现有 `v0.1.x` 对齐。

### 中优先级

4. **逐项点验**：限速档位、任务详情、批量操作、创建种子、Tracker、代理、GeoIP、
   单实例、reveal/open/外链、NAT 显示、从剪贴板填充、拖 `.torrent` 入窗、非 ASCII 输入法。
5. **插件系统实测**（JIT ACL 已到位，`WebAssembly` 可用，理论上能跑）。
6. **HLS/DASH 端到端**（ffmpeg 已随包，还没有用扩展抓过真实分离流）。

### 工程 / 发布

| 项 | 说明 |
|---|---|
| D5 删除废弃 HNP 方案 | ✅ r65 已删 |
| D6 去掉 `resfile/app/bin/*` | 评估中 |
| D7 release 签名 | 只自用，暂不做 |
| D9 clean install 验证 | 发布前必做 |

### 上游同步（上游跟进对话维护）

| 项 | 说明 |
|---|---|
| **上游评估** | ✅ 2026-12-06 完成，见 [UPSTREAM-EVAL-v2.5.2.md](UPSTREAM-EVAL-v2.5.2.md) |
| 落后量 | 26 个提交 / 300 个文件（基线 `e17aed07` → v2.5.2） |
| 当前状态 | ⏸ **等 bug 对话核验**（5 项待核），核验后再定批次动手 |
| 建议批次 | B1 下载正确性 → B2 引擎与设置 → B3 依赖；yt-dlp **不跟** |

## 六、有意的取舍（不是遗漏）

- 插件依赖 JIT；**坚盾守护模式**下 ACL 失效会自动回退 `--jitless`，插件链 fail-open。
- FFmpeg 没编 x264/lame ⇒ 转码 H.264、导出 MP3 不可用；`-c copy` 合流正常。
- BT 默认监听端口仍沿用 6881（上游 2.4.6 起改 21301/26701，**评估中，见 UPSTREAM-EVAL**）。
- 上游 yt-dlp 网页视频功能**不跟**（需 Python 版 yt-dlp，鸿蒙无平台资产），只做入口隐藏。
- 代理/TUN 未排除 loopback 时前端会报"无法连接服务器"（环境问题，需用户自己在代理里加例外）。

## 七、紧急排障

| 现象 | 先看 |
|---|---|
| 启动卡住 | `boot-stage.json` 的 `stages[]`、`node-output.log` 末尾 |
| 引擎起不来 | `node-output.log` 的 `libs 可执行：aria2c = …`、`spawn-probe.json` |
| 托盘/面板异常 | `ability-diag.log` 的 `tray` / `MOTRIX-TRAY` / `quick bar` |
| 文件动作没反应 | `arkts-diag.log` 搜 `action url=motrix-action://`；hilog 搜 `MOTRIX-FILE` |
| 深链没反应 | `ability-diag.log` 的 `deep link (…)`、`node-output.log` 的 `深链磁力链` |

日志导出：`sh scripts/gather-logs.sh`（**必须在用户自己的系统终端跑**）。
- 事后抓 → `logs/export-<时间戳>/`；要抓整段会话用 `--start` → 复现 → `--stop`（hilog 缓冲只有 ~10 秒）。
- 颜色模式/主题问题先看导出目录里的 `theme-trace.txt`。
- 改过脚本后跑 `node scripts/check-gather-logs.mjs` 门禁。
