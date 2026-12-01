# 项目状态（从这里继续）

> **本文件是唯一权威的"当前状态"**。任何对话接手先读这里，再读
> [worklog/](worklog/) 对应的分工日志。
>
> 规矩（2026-12-01 维护者定）：**改完就更新，更新就提交**。
> 对话可能丢失，但 git 里的记录不会 —— 所以状态必须落在仓库里，不能只存在对话上下文里。

**最后更新**：2026-12-01 18:20（bug 修复对话：日志导出脚本重写；r66 已提交）

---

## 一、当前基线

| 项 | 值 |
|---|---|
| 仓库 HEAD | `f3f9ca1`（r66：含 r65+r66 全部代码与文档） |
| 工作区状态 | 干净（除本对话正在改的日志脚本/docs） |
| 当前版本 | `2.4.5.66` / `versionCode 240500066` / 徽章 `r66` |
| 最新产物 | `entry/build/default/outputs/default/entry-default-signed.hap`<br>196,721,393 B · MD5 `b8728467a4e1b61dae3e7a5ce849b938` |
| 产物状态 | ✅ `verify-hap` 全绿 · ⏳ **待真机验证** |
| 上一版（回退点） | r65：MD5 `fa0cb206397a88e61ba66dd85164d680`（维护者已验证） |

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

## 五、还没做 / 待验

### 高优先级

1. **r66 真机验证**（清单见 [testplans/r66.md](testplans/r66.md)）——8 项，重点是
   托盘文件夹按钮、下载页右键「在文件夹中显示」、出错态仍为重试。
2. **跟随系统颜色模式问题**（维护者 2026-12-01 反馈，尚未定性）——
   先用新日志脚本按 [worklog/bugfix.md](worklog/bugfix.md) 的步骤取证，再改代码。
3. **打 tag** `v0.2.0-harmonyos`，与现有 `v0.1.x` 对齐。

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

## 六、有意的取舍（不是遗漏）

- 插件依赖 JIT；**坚盾守护模式**下 ACL 失效会自动回退 `--jitless`，插件链 fail-open。
- FFmpeg 没编 x264/lame ⇒ 转码 H.264、导出 MP3 不可用；`-c copy` 合流正常。
- BT 默认监听端口仍沿用上游 r64 的 6881（上游 2.4.6 才改 21301/26701，见 upstream 日志）。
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
