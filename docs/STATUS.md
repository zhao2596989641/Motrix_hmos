# 项目状态（从这里继续）

> **本文件是唯一权威的"当前状态"**。任何对话接手先读这里，再读
> [worklog/](worklog/) 对应的分工日志。
>
> 规矩（2026-12-01 维护者定）：**改完就更新，更新就提交**。
> 对话可能丢失，但 git 里的记录不会 —— 所以状态必须落在仓库里，不能只存在对话上下文里。

**最后更新**：2026-12-23 14:50（bug 修复对话：r78 托盘颜色恢复「跟随白黑彩」）

---

## 一、当前基线

| 项 | 值 |
|---|---|
| 仓库 HEAD | 以 `git log -1` 为准 |
| 工作区状态 | 见第三节 |
| 当前版本 | `2.4.5.78` / `versionCode 240500078` / 徽章 `r78` |
| 最新产物 | `Download/com.lyldeer.dshdesktop/Motrix/com.lyldeer.motrix-2.4.5.78-debug-signed-r78.hap`<br>196,696,012 B（187.6 MiB） · MD5 `f26f57e69cabf6c7930a77d2de593c6c` |
| 产物状态 | ✅ `verify-hap` 全绿 · ⏳ **待真机验证** |
| 上一版（回退点） | r77：`f85c0596fe15f9dc9a5508557c43685a`；r76：`74a6f43b556a3e5eb784a3b945fe7a86`（有左键切换 bug）；r75：`bb0b002aa8834af154938d52cad353a3`；r74：`e5d55c284a2d585f9498725b34ac57a0`；r73：`ff886fde54b0b6296440924973768f49`；r72：`f31e4cc9b7b9d3252ecebe7ca1a02c8f`；r71：`3c50327f954831a4104946f38834a2c9`；r69：`b959e75ee253a44a23a99bc3b9b52be7`（维护者已真机验证 r67/r69） |

**主人验收总目录**：[ACCEPTANCE-UPSTREAM-v2.5.2.md](ACCEPTANCE-UPSTREAM-v2.5.2.md) —— 逐项查验用。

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
| **后端未就绪时关窗 → 应用 SIGABRT 退出** | ✅ r71 修复（启动清理残留 `host-stop-request`），⏳ 待真机验证 |
| **托盘图标颜色设置（外观弹窗缺项）** | ✅ r74 适配（鸿蒙壳显示设置项；ArkTS `updateStatusBarIcon` 强制浅/深色）<br>✅ r75 加「彩色图标」（上游彩色托盘图直接填 white/black 两槽）<br>r76 曾改 auto 为跟随应用主题；<br>✅ r78 按维护者要求恢复 r75 语义：auto 跟随系统（白/黑自动挑），light/dark/colorful 共 4 项，⏳ 待真机验证 |
| **托盘左键单击行为设置（鸿蒙专属新增）** | ✅ r76 新增 `app.trayClickAction`：打开托盘面板（默认）/ 直接打开 Motrix（abilityName 空串 + statusBarIconClick）<br>✅ r77 修切换失效（removeFromStatusBar 需前台窗口 1010710004）：前台才重挂 + 失败保留旧态 + 面板自愈，⏳ 待真机验证 |

## 五、还没做 / 待验

### 高优先级

0. ~~确认"闪退"是不是用户主动退出~~ → **已定性**：2026-12-06 23:14 那次是 **SIGABRT**
   （libc `exit()` 被 appspawn 拦成 abort），不是正常退出；已修残留 `host-stop-request`
   触发路径（r71）。注意 r70 里"单进程模型"的说法**是错的**：
   `BackGroundAbility` / `statusBarView` 都是独立进程。

1. **r78 真机验证**（清单见 [testplans/r78.md](testplans/r78.md)）——重点：
   「托盘图标颜色」第一项回到「跟随系统」（auto 白/黑由系统按面板明暗自动挑）；
   浅色/深色/彩色图标正常；r77 左键切换修复回归（面板 ↔ 直接打开 Motrix）；
   冷启动保留；托盘/面板/关窗收托盘/Dock 回归。
   上一版 r77 的清单仍适用（[testplans/r77.md](testplans/r77.md)）。
2. **r71 真机验证**（清单见 [testplans/r71.md](testplans/r71.md)）——重点：
   **后端没就绪时点关闭**应收进托盘而不是退出；反复"关闭→唤回"5 次稳定。
   同时带走 r69（托盘「打开文件位置」不弹主窗口）、r68（三键配色 + 托盘图表配色）、
   r66 遗留项。
3. **上游 v2.5.2 同步**：**实施已全部完成**（r72 + r73），详见下方"上游同步"小节。
    产物 r73 MD5 `ff886fde54b0b6296440924973768f49`。
    - ⏳ **bug 对话独立查验未完成**（验收目录第 8 节全 ⏳）；
    - ⏳ **主人真机验收未完成**（按 [ACCEPTANCE-UPSTREAM-v2.5.2.md](ACCEPTANCE-UPSTREAM-v2.5.2.md) 逐项查）；
    - 查完无问题后再打 tag `v0.2.0-harmonyos`。
4. **打 tag** `v0.2.0-harmonyos`，与现有 `v0.1.x` 对齐。

### 中优先级

5. **逐项点验**：限速档位、任务详情、批量操作、创建种子、Tracker、代理、GeoIP、
   单实例、reveal/open/外链、NAT 显示、从剪贴板填充、拖 `.torrent` 入窗、非 ASCII 输入法。
6. **插件系统实测**（JIT ACL 已到位，`WebAssembly` 可用，理论上能跑）。
7. **HLS/DASH 端到端**（ffmpeg 已随包，还没有用扩展抓过真实分离流）。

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
| **上游评估** | ✅ 2026-12-06，见 [UPSTREAM-EVAL-v2.5.2.md](UPSTREAM-EVAL-v2.5.2.md) |
| **实施方案交接** | ✅ 2026-12-07，见 [HANDOVER-UPSTREAM-v2.5.2.md](HANDOVER-UPSTREAM-v2.5.2.md) |
| **核验** | ✅ 2026-12-07，bug 对话产出 [VERIFY-UPSTREAM-v2.5.2.md](VERIFY-UPSTREAM-v2.5.2.md)（3 项阻塞全通过 + 7 条修正，均已复核采纳） |
| 落后量 | 26 个提交 / 300 个文件（基线 `e17aed07` → v2.5.2） |
| 维护者定调 | **不是鸿蒙硬限制的能跟就跟**；yt-dlp 只做入口隐藏 |

**进度**（按核验后重排的批次）：

| 批次 | 内容 | 归属 | 状态 |
|---|---|---|---|
| **B1a** | gzip / dns-fallback / 签名重定向 | 上游对话 | ✅ **r73 完成** |
| **B1c** | 引擎 `motrix.27` | 上游对话 | ✅ **r72 完成** |
| **B2a（端口部分）** | BT/DHT 端口 6881→21301/26701 + 迁移 v13→v14 | 上游对话 | ✅ **r72 完成** |
| **B1b** | 磁力无子目录（`server/index.ts` 逐 hunk） | 上游对话 | ✅ **r73 完成**（最高风险，待 bug 复核） |
| **B2a（探针重试）** | `aria2-process-manager.ts` 逐 hunk | 上游对话 | ✅ **r73 完成** |
| **B2b** | DNS 刷新（纯 Node） | 上游对话 | ✅ **r73 完成** |
| B3 | yt-dlp 入口隐藏 | — | ✅ **无需代码**（渲染层从未同步，入口天然不存在） |
| B4 | 依赖升级 | — | ⏸ **延后**（pnpm 12 装不上；旧依赖下已验证全绿） |
| ~~B2c~~ | ~~canonicalize-save-dir~~ | — | ❌ 核验后取消（下载目录非符号链接） |

**总验收目录**：[ACCEPTANCE-UPSTREAM-v2.5.2.md](ACCEPTANCE-UPSTREAM-v2.5.2.md)（bug 对话填查验结论）。

## 六、有意的取舍（不是遗漏）

- 插件依赖 JIT；**坚盾守护模式**下 ACL 失效会自动回退 `--jitless`，插件链 fail-open。
- FFmpeg 没编 x264/lame ⇒ 转码 H.264、导出 MP3 不可用；`-c copy` 合流正常。
- BT 默认监听端口 **r72 起已改为 21301 / 26701**（带设置迁移 v13→v14）。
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
