# 真实 cmux 连接测试清单

对着用户 Mac 上真实的 cmux 做连接测试时照着这份清单走。它分两步：**只读**那一步随时可以做，不会改变 Mac 上的任何东西；**写操作**那一步会在 Mac 上新建、改名、关闭工作区、向终端发输入，必须用户在场、并由用户指定一个可以随便动的工作区（通常是新建一个测试工作区）。每一步写清操作、预期、怎么确认、怎么恢复。

参数与返回形状以 `docs/protocol.md` 为准（2026-12-29 对照 cmux v0.65.2.2 源码与真实 Mac 核对过；`research/write-method-shapes`、`research/feed-item-shapes` 分支有逐项对照表）。

## 0. 前置条件

- [ ] Mac 上的网关是 **v0.2.0 或更新**：`cmux-harmony-gateway status` 显示版本。不是就重跑安装脚本再重启网关（见 Release 说明）。
- [ ] cmux：设置 → Automation → Socket control mode = **Automation mode**。
- [ ] 这台电脑与 Mac 在同一局域网；手机（或模拟器）也能到达 Mac。
- [ ] 先跑只读探针，确认链路和形状：`CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<令牌> node tools/live-probe.js --seconds 15 --capture /tmp/capture.json`，结尾必须是 `no problems`。把 capture 过一遍原生解码器：`node tools/run-native-tests.js --capture /tmp/capture.json`。**capture 含真实终端内容，看完即删。**
- [ ] 用户决定写操作用哪个工作区（见票「连接测试时可以动哪个工作区、按什么顺序做哪些写操作」）。没有指定就只做第 1 步。
- [ ] 网关以 debug 级别运行，出问题时日志才有细节：`cmux-harmony-gateway run --log-level debug`。

## 1. 只读（不改 Mac 上的任何东西）

两端都用**只读配对**连上（配对链接加 `&ro=1`，或配对页打开"只读连接"）。头部应显示"只读"徽标。

| # | 操作 | 预期 | 确认 |
| --- | --- | --- | --- |
| 1.1 | 网页版与原生 App 各配对一次 | 几秒内显示"已连接"和 Mac 名字；没有 ⋯ 菜单、没有"新建工作区" | 截图 |
| 1.2 | 看工作区列表 | 按分组分段：分组头代表锚点工作区、成员行缩进其下、未分组行穿插其间，顺序与 Mac 侧栏一致；空分组不显示；标题、组的 pin 与行的置顶标签、未读数、时间合理；同名工作区的行带目录末段 | 与 Mac 侧栏并排截图 |
| 1.3 | 点一个分组头的箭头折叠再展开；点组名 | 折叠时分组头的徽标是整组未读之和；点组名打开锚点工作区的终端；**Mac 上的选中与折叠都不变**（本机折叠不回写）。杀掉 App 再开，折叠保留 | 截图；Mac 屏幕前后对比 |
| 1.4 | 打开一个**非当前选中**的工作区 | 手机上显示该工作区**聚焦的那个**终端；**Mac 上的选中不变** | Mac 屏幕前后对比 |
| 1.5 | 在宽终端（≥ 100 列）上看终端页 | 提示"太宽"改用固定字号；左右能滑动；画面每隔零点几秒刷新，静止后放慢（网关 debug 日志里 replay 的间隔变长） | 网关日志 |
| 1.6 | 打开一个正在输出的终端 | 画面持续更新，光标在正确位置，中文/emoji 对齐 | 截图 |
| 1.7 | 打开审批页 | 待处理项与 Mac 一致（没有就显示空）；所有按钮禁用，卡片带"只读" | 截图 |
| 1.8 | 把 App 切后台 10 秒再回来 | 断开后重连，列表与审批刷新，终端页恢复轮询 | hilog |
| 1.9 | 保持连接 5 分钟 | 网关日志无错误；Mac 上 cmux 不卡（每次 replay 只取屏幕，`max_scrollback_rows: 0`） | 网关日志 |
| 1.10 | App 留在前台，重启 Mac 上的网关（Ctrl-C 再 `run`；不碰 cmux） | 1 s 内显示"未连接，正在重试"，之后按退避重试（1 s 起、最长 15 s）；网关回来后**不用碰 App**，下一次重试就连上（模拟器上约 5 s）。这是 2026-12-30 修掉的"连接失败只报 error 不报 close、卡死在连接中"的路径，要在真机对真实网关再确认一次 | hilog（`websocket error` → `reconnect attempt failed` → 连上） |
| 1.11 | 打开一个**分屏的工作区**（多个终端），用「切换终端」切到另一个终端；再从一张审批卡进入 | 手机显示切过去的那个终端；**Mac 上的焦点不变**（切换只是换一个 `surface_id` 去 replay）；从审批卡进入打开的是该卡所属的终端 | 截图；Mac 屏幕前后对比 |

## 2. 写操作（用户在场；只动用户指定的工作区）

按风险从低到高。每一步做完在 Mac 上确认后再做下一步。

| # | 操作（从手机） | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.1 | 在指定工作区的 ⋯ 菜单里置顶 → 取消置顶 | 列表里置顶标签出现/消失，行随 Mac 侧栏移到置顶层再回来（客户端不再本地重排，等事件触发的刷新）；网关日志里 `workspace.action` 返回 `{action, workspace_id, workspace_ref, …}` | 侧栏置顶状态与位置变化 | 已是原状 |
| 2.2 | 重命名为「cmux-Harmony 测试」 | 标题更新；事件流推来 `workspace.renamed` | 侧栏标题 | 改回原名 |
| 2.3 | 打开指定工作区 | **Mac 上选中它**（`workspace.select`；只读模式下不会） | 侧栏选中 | 打开原来选中的工作区 |
| 2.4 | 新建工作区「cmux-Harmony 测试」（不聚焦） | 列表末尾出现；返回 8 个字段（`workspace_id`、`surface_id`、各 `*_ref`），没有 `title` | 侧栏出现新工作区，焦点不变 | 2.8 关闭 |
| 2.5 | 在新工作区的终端页输入 `echo hello from harmony` 并发送 | 返回 `{delivery, submitted: true, terminal_seq}`；终端显示该行和输出 | Mac 上该终端出现命令与输出 | — |
| 2.6 | 按键：↑、Ctrl-C、Esc、Tab | 返回 `{workspace_id, surface_id, queued, terminal_seq}`；终端行为与在 Mac 上按键一致（↑ 调出上一条命令，Ctrl-C 换新提示符） | 终端画面 | — |
| 2.7 | 「仅粘贴」一段多行文字，不提交 | `submitted: false`，文字留在输入行 | 终端上出现文字但未执行 | Ctrl-C |
| 2.8 | 关闭「cmux-Harmony 测试」 | 列表里消失；返回 `{window_id, window_ref, workspace_id, workspace_ref}` | 侧栏消失 | — |
| 2.9 | 审批：用户在指定工作区里让 agent 执行一个需要批准的命令（例如会写文件的 Bash） | 手机审批页在 1.5 s 内出现权限请求（`tool_name`、`tool_input` JSON 文本）；点「允许一次」或「拒绝」；返回 `{"delivered":true}`，卡片消失 | Mac 上 agent 继续/被拒 | — |
| 2.10 | 提问：让 agent 问一个单选/多选问题 | 卡片显示问题与选项；选择后提交；返回 `{"delivered":true}` | agent 收到回答 | — |
| 2.11 | 退出计划：让 agent 进入计划模式并给出计划 | 卡片显示 `plan_summary`；选一个模式；返回 `{"delivered":true}`，**不带空 `feedback`** | agent 按该模式继续 | — |
| 2.12 | 在分屏工作区里切到**非聚焦**的那个终端，输入 `echo split from harmony` 并发送 | 返回 `{delivery, submitted: true, terminal_seq}`；文字发到那个终端，不是聚焦的那个 | 对应的 pane 出现该行，聚焦的 pane 不变 | — |
| 2.13 | 在分屏工作区的一个 pane 上打开「按手机宽度」 | 手机上整行可见；Mac 上那个 pane 被 cmux 标出边框、按手机宽度重排；关掉后约 5 秒恢复原来的尺寸与换行（分屏布局里的行为只在源码里看过，没实测） | pane 的边框出现又消失 | 关掉开关，等 5 秒 |

## 3. 出问题时抓什么

- 网关日志（`--log-level debug`）：方法名、错误码、`host_elapsed_ms`。
- 探针 capture（只读方法的原始应答）和 `tools/run-native-tests.js --capture` 的输出。
- 手机日志：`scripts/device.sh log`（hilog），或 DevEco 的 Log 窗口。
- 任何一端报的 `code: message` 原文（例如 `invalid_params: …`、`not_found: …`）。
- 在 Mac 上用 `cmux` 命令行对照同一操作的结果（`docs/cli-contract.md`）。

## 4. 结束

- [ ] 恢复：取消置顶、改回原名、关闭测试工作区、把 Mac 的选中切回用户原来的工作区。
- [ ] 删除所有 capture 文件。
- [ ] 把结果（哪一步通过、哪一步失败、抓到的帧）写进票「连接测试时可以动哪个工作区、按什么顺序做哪些写操作」的评论里，并更新 README 的状态表。
- [ ] 如果令牌在过程中出现在截图或日志里，`cmux-harmony-gateway token --rotate` 换一个，重新配对。
