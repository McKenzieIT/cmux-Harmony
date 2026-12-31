# 真实 cmux 连接测试清单

对着用户 Mac 上真实的 cmux 做连接测试时照着这份清单走。它分两步：**只读**那一步随时可以做，不会改变 Mac 上的任何东西；**写操作**那一步会在 Mac 上新建、改名、关闭工作区、向终端发输入，必须用户在场。写操作只碰两个工作区（2026-12-30 用户定）：Mac 上现有的 **cmux-Harmony 工作区**（在 cmux-Harmony 分组下）只做可逆的事——置顶、改名、打开、回复审批；其余全部在从手机新建的 **「cmux-Harmony 测试」**里做——输入、按键、粘贴、分屏、按手机宽度、关闭。别的工作区一律不动（只读步骤里打开看不算动）。每一步写清操作、预期、怎么确认、怎么恢复。

参数与返回形状以 `docs/protocol.md` 为准（2026-12-29 对照 cmux v0.65.2.2 源码与真实 Mac 核对过；`research/write-method-shapes`、`research/feed-item-shapes` 分支有逐项对照表）。

## 0. 前置条件

- [ ] Mac 上的网关是 **v0.3.0 或更新**：`cmux-harmony-gateway status` 显示版本。不是就重跑安装脚本再重启网关（见 Release 说明）。网页版是编译进网关的：v0.2.0 里没有分组列表、对齐 iOS 版的那批功能和提问回复形状的修复（2.12），拿它测网页版测到的是旧代码；原生 App 不依赖网关版本。
- [ ] cmux：设置 → Automation → Socket control mode = **Automation mode**。
- [ ] 这台电脑与 Mac 在同一局域网；手机（或模拟器）也能到达 Mac。
- [ ] 先跑只读探针，确认链路和形状：`CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<令牌> node tools/live-probe.js --seconds 15 --capture /tmp/capture.json --scrollback 600`，结尾必须是 `no problems`。`--scrollback 600` 顺手抓一帧"屏幕上方最新 600 行"的回看帧（纯只读），记下它报的字节数与 Mac 侧耗时，给以后的「回看历史」用。把 capture 过一遍原生解码器：`node tools/run-native-tests.js --capture /tmp/capture.json`。**capture 含真实终端内容，看完即删。**
- [ ] 写操作只碰 cmux-Harmony 工作区和临时新建的「cmux-Harmony 测试」（见上文）。Mac 上当天不方便动 cmux-Harmony 工作区，就只做第 1 步。
- [ ] 审批三项（2.11–2.13）要 cmux-Harmony 工作区里有一个**在 cmux 终端里启动的 Claude Code 会话**，权限模式不是 bypass：可回复的卡片只来自 Claude Code 的 hook（由 cmux 的 wrapper 注入）；Codex 等在普通 TUI 下只产生遥测，不出可回复的卡片（经 `cmux codex-teams` 启动的除外）。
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
| 1.7 | 打开审批页 | 待处理项与 Mac 一致（没有就显示空）；所有按钮禁用，卡片带"只读"。**时间线**：已处理的行留在原位并注明结果（允许一次 / 始终允许 / 已拒绝 / 已批准 / 已退回修改 / 已回答，过期的显示沙漏），与 Mac 上 Feed 面板里各条的结论一致；「仅待处理」只剩还要回答的 | 截图；与 Mac 的 Feed 面板并排 |
| 1.8 | 把 App 切后台 10 秒再回来 | 断开后重连，列表与审批刷新，终端页恢复轮询 | hilog |
| 1.9 | 保持连接 5 分钟 | 网关日志无错误；Mac 上 cmux 不卡（每次 replay 只取屏幕，`max_scrollback_rows: 0`） | 网关日志 |
| 1.10 | App 留在前台，重启 Mac 上的网关（Ctrl-C 再 `run`；不碰 cmux） | 1 s 内显示"未连接，正在重试"，之后按退避重试（1 s 起、最长 15 s）；网关回来后**不用碰 App**，下一次重试就连上（模拟器上约 5 s）。这是 2026-12-30 修掉的"连接失败只报 error 不报 close、卡死在连接中"的路径，要在真机对真实网关再确认一次 | hilog（`websocket error` → `reconnect attempt failed` → 连上） |
| 1.11 | 打开一个**分屏的工作区**（多个终端），用「终端」菜单切到另一个终端；再从一张审批卡进入 | 菜单里「终端」段每个终端一行、当前那个带 ✓；手机显示切过去的那个终端；**Mac 上的焦点不变**（切换只是换一个 `surface_id` 去 replay）；从审批卡进入打开的是该卡所属的终端 | 截图；Mac 屏幕前后对比 |
| 1.12 | 终端菜单里点「以文本查看」 | 弹出「终端文本」：当前画面的纯文本，可长按选择，「全部复制」可用；网关日志里是 `surface.read_text`，**Mac 上什么都不变**（只读白名单放行它） | 截图；网关日志 |
| 1.13 | 打开一个有**非终端表面**的工作区（Mac 上带浏览器面板或待办清单的） | 菜单里多一段「Mac 表面」，列出这些表面；选一个后终端区换成卡片（是什么、叫什么、「返回终端」）；**只读下没有「在 Mac 上打开」**；返回键回到原来的终端 | 截图 |
| 1.14 | 在一个**输出比较多**的终端里点工具栏的「↑」回看历史；滚到顶再继续往上两三次；再向下滚回末尾（或点「回到底部」） | 屏幕上方出现更早的输出，**屏幕那一部分留在原位不跳**；每次到顶历史再往前翻（网关日志里是不带 `client_id` 的 `mobile.terminal.replay`，`max_scrollback_rows` 依次 500 → 1000 → 2000 → 4000），记下每次的字节数与 `host_elapsed_ms`；回看期间画面静止不动（实时轮询暂停）；回到底部后画面立刻追上 Mac 上的当前内容。**Mac 上的视口与选中都不动**（纯只读）。alternate 屏幕的终端（Claude Code、codex）没有「↑」。核对探针那帧回看帧的 `scrollback_spans` 行号是 `0..<scrollback_rows`、旧→新 | 截图；网关日志；Mac 屏幕前后对比 |

## 2. 写操作（用户在场；只动 cmux-Harmony 工作区和临时新建的「cmux-Harmony 测试」）

按风险从低到高，按工作区分成三段：先在 cmux-Harmony 工作区做可逆的三件事，再在新建的测试工作区里做所有会留下痕迹的事，最后回到 cmux-Harmony 工作区回复审批。每一步做完在 Mac 上确认后再做下一步。

### 2A. cmux-Harmony 工作区：置顶、改名、打开（从手机做，都是可逆的）

| # | 操作（从手机） | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.1 | 在 cmux-Harmony 工作区的 ⋯ 菜单里置顶 → 取消置顶 | 列表里置顶标签出现/消失，行随 Mac 侧栏移到置顶层再回来（客户端不再本地重排，等事件触发的刷新）；网关日志里 `workspace.action` 返回 `{action, workspace_id, workspace_ref, …}`。它是分组的锚点工作区时，变化体现在分组头上；是成员时体现在它那一行 | 侧栏置顶状态与位置变化 | 已是原状 |
| 2.2 | 重命名为「cmux-Harmony 测试」 | 标题更新；事件流推来 `workspace.renamed` | 侧栏标题 | 确认后**立刻改回原名**（2.4 要新建一个同名的工作区，别让列表里同时出现两个） |
| 2.3 | 打开 cmux-Harmony 工作区 | **Mac 上选中它**（`workspace.select`；只读模式下不会） | 侧栏选中 | 结束时把选中切回用户原来的工作区（第 4 节） |

### 2B. 「cmux-Harmony 测试」：新建、输入、分屏、关闭

| # | 操作（从手机） | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.4 | 新建工作区「cmux-Harmony 测试」（不聚焦） | 列表末尾出现，不属于任何分组（两端建工作区不带 `group_id`）；返回 8 个字段（`workspace_id`、`surface_id`、各 `*_ref`），没有 `title` | 侧栏末尾出现新工作区，焦点不变 | 2.10 关闭 |
| 2.5 | 在新工作区的终端页输入 `echo hello from harmony` 并发送 | 返回 `{delivery, submitted: true, terminal_seq}`；终端显示该行和输出 | Mac 上该终端出现命令与输出 | — |
| 2.6 | 按键：↑、Ctrl-C、Esc、Tab | 返回 `{workspace_id, surface_id, queued, terminal_seq}`；终端行为与在 Mac 上按键一致（↑ 调出上一条命令，Ctrl-C 换新提示符） | 终端画面 | — |
| 2.7 | 「仅粘贴」一段多行文字，不提交 | `submitted: false`，文字留在输入行 | 终端上出现文字但未执行 | Ctrl-C |
| 2.8 | 从手机在「cmux-Harmony 测试」里点「终端」→「新建终端」 | 返回 `{window_id, workspace_id, pane_id, surface_id, surface_ref, …}`，`surface_id` 是新终端；Mac 上该工作区向右分屏出一个终端、**焦点不变**（`focus: false`）；手机自动切到新终端，菜单里多一行。然后切到**非聚焦**的那个终端，输入 `echo split from harmony` 并发送 | 对应的 pane 出现该行，聚焦的 pane 不变 | 2.10 关闭（连终端一起） |
| 2.8a | 用户在 Mac 上给「cmux-Harmony 测试」开一个浏览器面板；从手机「终端」→「Mac 表面」选它，点「在 Mac 上打开」 | 卡片显示"浏览器 · 标题"；返回 `{workspace_id, surface_id, window_id, …}`；Mac 上该工作区被选中、浏览器面板调到前面；手机提示"已在 Mac 上打开" | 侧栏选中 + 面板在前 | 结束时把选中切回（第 4 节） |
| 2.9 | 在分屏的一个 pane 上打开「按手机宽度」 | 手机上整行可见；Mac 上那个 pane 被 cmux 标出边框、按手机宽度重排；关掉后约 5 秒恢复原来的尺寸与换行（分屏布局里的行为只在源码里看过，没实测） | pane 的边框出现又消失 | 关掉开关，等 5 秒 |
| 2.10 | 关闭「cmux-Harmony 测试」 | 列表里消失；返回 `{window_id, window_ref, workspace_id, workspace_ref}` | 侧栏消失 | — |

### 2C. cmux-Harmony 工作区：回复审批（用户在 Mac 上发一条提示词）

用户把 cmux-Harmony 工作区里的 Claude Code 会话切到计划模式，发一条提示词，连出三张卡：「给我一个计划：先用 AskUserQuestion 问我一个单选题，然后运行 `touch /tmp/cmux-harmony-test`」。命令要换成这个会话**没有放行过**的，权限卡才会出。三张卡出现的先后由 agent 决定（计划模式下它可能先问再给计划），照出现的顺序回。

| # | 操作 | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.11 | 退出计划：agent 给出计划时 | 卡片显示 `plan_summary`；选 `manual`；返回 `{"delivered":true}`，**不带空 `feedback`** | agent 按该模式继续 | 会话的模式若被改动，测完切回 |
| 2.12 | 提问：agent 问单选题时 | 卡片显示问题与选项；选择后提交；返回 `{"delivered":true}`。**在 Mac 上看 agent 实际收到的回答**：应是选项的标签（多选用 `", "` 连起来）或"其他"里输入的自由文本——每题一个字符串。本地接口不校验 `selections` 的内容，所以只有 agent 那头的输出能证明形状对（此前两端发的是选项 id）。再让 agent 问一个带"其他"的题，在手机上填自由文本提交，看 agent 收到的文字 | agent 收到回答，内容与所选一致 | — |
| 2.13 | 权限：agent 要运行那条命令时 | 手机审批页在 1.5 s 内出现权限请求（`tool_name`、`tool_input` JSON 文本）；点「允许一次」或「拒绝」；返回 `{"delivered":true}`，卡片**原地变成已解决的行**并显示「已允许一次」/「已拒绝」，角标减一。下一次时间线刷新后这行的结论应不变（Mac 自己的记录到了）——若变成了别的结论，说明 Mac 收到的决定和发出去的不同，记下来 | Mac 上 agent 继续/被拒；Mac 的 Feed 面板里这条的结论；允许时 `/tmp/cmux-harmony-test` 出现 | 删掉那个文件 |

**每张卡出现后约 120 秒内回复。** cmux 的 hook 最多等这么久，超时它回 `{}`，agent 退回自己终端里的提示。万一超时了，记下这时卡片的 `status`。

### 2D. 分组管理（用户在场；只动「cmux-Harmony 测试」与临时新建的分组）

在 2B 的测试工作区还在时做。所有操作都发生在 Mac 的侧栏上，结束时恢复原状。

| # | 操作 | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.14 | 「cmux-Harmony 测试」的 ⋯ →「移到分组…」→「新建分组…」，命名「Harmony 测试组」 | 返回 `{group, created: true}`，工作区成为该组锚点；列表出现分组头「Harmony 测试组」，原行消失（分组头就是它） | Mac 侧栏出现新分组，成员紧随锚点 | 2.18 删除 |
| 2.15 | 再建一个测试工作区，⋯ →「移到分组…」→ 选「Harmony 测试组」 | 返回 `{group_id, workspace_id}`；该行缩进到分组头下；选择器里列出 Mac 上**每个分组，包括空的** | Mac 侧栏成员 +1 | 2.18 删除（连工作区） |
| 2.16 | 组内成员行的 ⋯ →「设为分组头」 | 返回 `{group_id, anchor_workspace_id}`；分组头换成该工作区（组名不变），原锚点变成成员行 | Mac 上锚点变了 | — |
| 2.17 | 分组头的 ⋯ →「置顶分组」→「取消置顶分组」 | 返回 `{group_id, is_pinned}`；组块随 Mac 侧栏移到置顶层再回来 | 侧栏置顶层 | — |
| 2.18 | 分组头的 ⋯ →「删除分组（关闭工作区）」→ 确认 | 确认框文案出现；确认后组与成员工作区一起消失，返回 `{operation: "closed_workspaces", closed_workspace_count}` | 侧栏分组消失、工作区关闭 | — |

解散分组（保留工作区）与删除的区别在模拟 cmux 上已验（`TestDemoWorkspaceGroups`）；真实 Mac 上若某个动词报了 `invalid_state` / `invalid_request`，把原文记下来——那是模拟器对不上的地方。

### 2E. 待办清单与通知（用户在场；只动测试工作区与临时通知）

| # | 操作 | 预期 | Mac 侧确认 | 恢复 |
| --- | --- | --- | --- | --- |
| 2.19 | 给「cmux-Harmony 测试」的工作区开一个待办清单（Mac 上 `workspace.todo.add` 或面板里手动加）；手机终端菜单 →「Mac 表面」段选「待办清单」 | 终端区是清单本身：状态通道、进度、条目、添加框；条目与 Mac 一致 | Mac 上清单内容 | 关掉面板 |
| 2.20 | 点一条的状态圈循环到 completed；再点一次文字行内编辑改一字；✕ 删一条；末尾添加一条 | 每次改动后清单跟着刷新（改动走 `workspace.todo.*`，快照随列表回来）；Mac 上同步可见 | Mac 的清单面板 | 删掉测试条目 |
| 2.21 | 状态通道菜单选一个通道，再选 Automatic | 通道胶囊与 Mac 的 `workspace.status.get` 一致（`effective`/`override`） | Mac 的状态通道 | 切回原状 |
| 2.22 | 让 Mac 产生一条通知（agent 提示或 `notification.create`）；手机首页「通知」→ 行里「标为已读」→「忽略」 | 角标减一；行变已读样式；忽略后行消失；`notification.list` 与页面一致 | Mac 的通知中心 | — |
| 2.23 | 「全部已读」（确认后）与「清除已读」 | 全部已读后角标消失；清除已读把已读行都清掉（`dismissed: N`） | Mac 的通知中心 | — |

## 3. 出问题时抓什么

- 网关日志（`--log-level debug`）：方法名、错误码、`host_elapsed_ms`。
- 探针 capture（只读方法的原始应答）和 `tools/run-native-tests.js --capture` 的输出。
- 手机日志：`scripts/device.sh log`（hilog），或 DevEco 的 Log 窗口。
- 任何一端报的 `code: message` 原文（例如 `invalid_params: …`、`not_found: …`）。
- 在 Mac 上用 `cmux` 命令行对照同一操作的结果（`docs/cli-contract.md`）。

## 4. 结束

- [ ] 恢复：取消置顶、改回原名、关闭测试工作区、删掉 `/tmp/cmux-harmony-test`、把 Mac 的选中切回用户原来的工作区。
- [ ] 删除所有 capture 文件。
- [ ] 把结果（哪一步通过、哪一步失败、抓到的帧）写进下一张图（真实 Mac 的连接测试）的票里，并更新 README 的状态表。
- [ ] 如果令牌在过程中出现在截图或日志里，`cmux-harmony-gateway token --rotate` 换一个，重新配对。
