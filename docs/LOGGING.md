# 文档与协作规矩

> 维护者 2026-12-01 定：**对话会丢，git 不会**。
> 所以工作状态必须落在仓库里，不能只存在对话上下文里。

---

## 一、为什么有这个规矩

这个项目由**多个对话并行推进**（上游跟进 / bug 修复 / 主线功能），
而且上下文压缩、对话丢失都真实发生过 —— 之前为此丢过整轮的工作记忆。

代价很直接：接手的人得靠读代码和猜来恢复状态，容易重复劳动、重复踩坑。
所以把「当前状态」「分工日志」「实践经验」全部写成仓库里的文件，并且**改完就提交**。

## 二、文件怎么分工

| 文件 | 写什么 | 谁来写 |
|---|---|---|
| **[STATUS.md](STATUS.md)** | 唯一权威"当前状态"：基线、未提交改动、已做/未做、待决策、排障入口 | 谁改了状态谁改（改前重读，避免覆盖别人） |
| [worklog/upstream.md](worklog/upstream.md) | 上游跟进对话的日志 | 上游跟进对话**独占** |
| [worklog/bugfix.md](worklog/bugfix.md) | bug 修复对话的日志 | bug 修复对话**独占** |
| [worklog/main.md](worklog/main.md) | 主线功能对话的日志 | 主线对话**独占** |
| [CHANGELOG.md](CHANGELOG.md) | 每轮改了什么、踩了什么坑 | 出包的那一轮 |
| [testplans/rNN.md](testplans/) | 每轮真机验证清单与结果 | 出包的那一轮 |
| [FEATURE-MATRIX.md](FEATURE-MATRIX.md) | 逐项能力清单与验收状态 | 能力状态变化时 |
| [PLAN.md](PLAN.md) | 路线、里程碑、待决策（长期） | 路线变化时 |
| [UPSTREAM-PATCHES.md](UPSTREAM-PATCHES.md) | 对下游 vendor 快照打过的补丁清单 | 改 vendor 源码时 |

### 边界要点

- **`STATUS.md` 只放"现在"**，不放历史；历史进 worklog 和 CHANGELOG。
- **`PLAN.md` 只放"长期"**（路线、里程碑）；易变的当前状态不要写进去。
- **worklog 只追加**，不重排、不删历史条目。

## 三、多对话并行时的写文件纪律

多对话共用同一个工作目录，写冲突是真实风险：

1. **各自的 worklog 独占** —— 一个对话只写自己那份，冲突面为零。
2. **`STATUS.md` 是共享的** —— 改之前先重读一遍当前内容，只改你确实知道的字段，
   不要把整段重写掉（别人的更新可能刚写进去）。
3. **`CHANGELOG.md` 只追加**，按轮次顺序插在顶部，不要重排已有条目。
4. **动手前先读 `STATUS.md`**，确认当前基线和你以为的一致（版本号、HEAD、未提交改动）。

## 四、什么时候必须写

| 时机 | 写什么 |
|---|---|
| 接手一个对话 | 读 `STATUS.md` + 自己那份 worklog |
| 开工前 | 在 worklog 记一条「要做什么」 |
| 做完一件事 | worklog 追加「做了什么 / 结论 / 证据」 |
| 出包 | CHANGELOG + testplans/rNN + 更新 STATUS 的基线与产物 |
| 改变了状态 | 更新 `STATUS.md` |
| 踩到坑 | 当场记进 worklog（**这是最值钱的部分**） |
| 收工 / 上下文快满了 | 把"下一步"写进 STATUS，然后**提交 + 推送** |

## 五、提交纪律

```sh
export HOME=/storage/Users/currentUser
GIT=/storage/Users/currentUser/.harmonybrew/bin/git
cd codes/MotrixOHOS

# ⚠️ 提交前必做：还原签名配置（构建脚本会把本机真实口令写进去）
"$GIT" checkout -- build-profile.json5
"$GIT" status --short          # 确认没有签名物料、没有 HAP、没有日志

"$GIT" add docs/ AppScope/ entry/ scripts/ vendor/
"$GIT" commit -m "docs(r66): ..."
"$GIT" push origin main
"$GIT" push gitcode main
```

- **代码与文档分开提交**，`docs(...)` / `feat(rNN)` / `fix(rNN)` 前缀。
- 真机验证通过后再打 tag（现有 `v0.1.x-harmonyos`，下一版建议 `v0.2.0-harmonyos`）。
- 端侧 git 是 harmonybrew 那份；**PATH 里的 `git` 是坏的**（Alpine shim，execve 被拒）。
- 远端连不上时先确认代理已关（fake-IP 会把 22 端口劫持成不可达）。

## 六、不许进仓库的东西

- `build-profile.json5` 的真实签名口令与路径（提交时必须是占位符）；
- `build-profile.local.json5`（已 gitignore）；
- HAP 产物、`logs/`、`build/`、`entry/libs/`、`vendor/motrix/dist/`；
- 绝对的本机路径不要写进面向用户的公共文档（`docs/`），写在 `CLAUDE.local.md` 或本目录的 worklog 里。
