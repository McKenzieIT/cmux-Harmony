# cmux 本地控制接口使用说明

本项目依赖 cmux 的 **v2 本地控制接口**（Unix socket，按行分隔的 JSON）。本文记录我们实际使用的方法、参数和返回格式，供维护和跟进 cmux 更新时对照。

> 来源：阅读 [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux) 的源码，以 tag **`v0.65.2.2`**（2026-10 的最新稳定版）为准；**2026-12-29 已对着真实的 cmux（经网关）逐项核对**，下文标注"实测"的数字和形状来自那次核对（工具：`tools/live-probe.js`）。cmux 没有对这些方法做线缆级别的稳定性承诺（`docs/cli-contract.md` 只是尽力而为的 CLI 契约），所以 App 在运行时通过 `mobile.host.status` 的 `capabilities` 做能力检测。

## 1. 传输

| 项目 | 内容 |
| --- | --- |
| 位置 | `~/.local/state/cmux/cmux.sock`（稳定版）；备用 `cmux-<uid>.sock`、`last-socket-path` 标记文件、旧版 `/tmp/cmux.sock`、各通道 `/tmp/cmux-{debug,nightly,rc,staging}.sock`；可用环境变量 `CMUX_SOCKET_PATH` 覆盖 |
| 编码 | 一行一个 JSON 对象。请求 `{"id":1,"method":"…","params":{…}}`，响应 `{"id":1,"ok":true,"result":…}` 或 `{"id":1,"ok":false,"error":{"code","message","data"}}`；不带 `id` 的请求没有响应 |
| 访问模式 | 设置 → Automation → Socket control mode：`off` / `cmux processes only`（默认，只允许 cmux 自己终端里启动的进程）/ `Automation mode`（同一用户的所有进程）/ `Password mode` / `Full open access` |
| 密码模式握手 | 连接后先发 `{"id":1,"method":"auth.login","params":{"password":"…"}}`，成功返回 `{"authenticated":true}`；失败码 `auth_unconfigured`、`auth_failed` |
| 并发 | 每条连接最多 32 个并发任务、64 个排队；`events.stream` 会独占它所在的连接 |
| 限流 | 每连接令牌桶（突发 9，每 100 ms 补 1）只作用于 `surface.read_text`、`system.top`、`system.memory`，**不影响** `mobile.terminal.replay` |

网关因此保持两条连接：一条发请求（多条手机请求按 id 复用），一条专门订阅事件。

## 2. 本项目使用的方法

### `mobile.host.status`
无参数。本地接口返回 `mac_device_id`、`mac_display_name`（实测是主机名，如 `U-4QQMVKY3-0216`，不是友好名字）、`workspace_count`、`terminal_fidelity`（值为 `render_grid`）、`capabilities: string[]`（实测 57 项），以及一个我们不用的 `host_service` 对象。**本地接口不返回 `mac_app_version`**——它只在官方通道里有，`cmux --version` 也是不经 socket 的；网关的 `status` 命令因此显示 `unknown`。网关每次连上都会调用一次，用来判断 socket 模式和 cmux 的能力。

常用能力：`terminal.replay.v1`、`terminal.render_grid.v1`、`terminal.render_grid.screen_anchor.v1`、`terminal.shared_sizing.v1`、`feed.v1`、`events.v1`、`workspace.actions.v1`、`workspace.metadata.v1`、`workspace.close.v1`、`workspace.groups.v1`、`todo.v1`、`notification.feed.v1`。

### `mobile.workspace.list`
参数全部可选：`workspace_id`、`terminal_id`、`window_id`。返回 `{"workspaces":[…],"groups":[…]}`——**本地接口不带 `host_status`**（实测；hello 帧里有）。每个工作区（实测 11 个工作区的形状，与 v0.65.2.2 的 `TerminalController+MobileWorkspaceList.swift` 一致）：

```json
{
  "id": "UUID", "window_id": "UUID", "title": "…", "group_id": "UUID 或 null",
  "description": null, "description_truncated": false, "custom_color": null,
  "current_directory": "/Users/…", "is_selected": false, "is_pinned": false,
  "has_unread": false, "unread_count": 0,
  "preview": null, "preview_at": null,
  "last_activity_at": 1798264457.089252,
  "terminals": [{ "id": "UUID", "title": "…", "current_directory": "/Users/…", "is_ready": true,
                  "is_focused": true, "agent_source": null, "agent_state": null }],
  "surfaces": [{ "surface_id": "UUID", "kind": "terminal", "title": "…", "is_focused": true, "file_path": null }],
  "simulators": []
}
```

要点：
- **`terminals[]` 里终端的 id 字段叫 `id`**，它就是 `mobile.terminal.replay` 的 `surface_id`；`surfaces[]` 才叫 `surface_id`，且带 `kind`（`terminal`、`browser`…）。每个工作区恰有一个 `is_focused: true` 的终端，App 打开工作区时优先打开它。
- `preview` 是最近一条通知的一行摘要，**没有活动时为 `null`**；`last_activity_at` 是浮点秒（最近通知时间，没有则取创建时间）。
- **`groups[]`**（v0.65.2.2 源码 `Sources/TerminalController+MobileWorkspaceList.swift:36-184, 482-527`；2026-12-29 真实 Mac 上的形状与之吻合）：`{id, name, is_collapsed, is_pinned, icon_symbol, is_empty, anchor_workspace_id, member_workspace_ids, anchor_workspace_provenance, anchor_workspace_is_generated}`，可选 `external_id` + `idempotency_key`；mobile 版没有 `custom_color`。要点：
  - `is_collapsed` = Mac 侧栏的折叠状态。客户端只把它当**本机折叠**的初值（第一次见到该分组时），之后本机说了算，**不回写**。
  - `anchor_workspace_id` 是分组头所代表的**锚点工作区**；**空分组（`is_empty: true`）时是占位 id，等于分组 id，不能当工作区 id 用**。
  - `member_workspace_ids` 按 `tabs`（即侧栏顺序）列出成员，含锚点与 pinned 成员；锚点不保证在首位。
  - `groups[]` 的顺序 = 侧栏顺序（同步为各组锚点在 `tabs` 中的位置），置顶的组在前；`workspaces[]` 的顺序 = `tabManager.tabs`：组员连续成段、锚点在前、pinned 顶层行（组锚点 + 未分组工作区）在 unpinned 之上。成员的 pin 跟组走，但载荷里的 `is_pinned` 是工作区**自身**的原始标志。多窗口时两者按窗口顺序拍平一致；带 `workspace_id` / `terminal_id` 的定向查询不带 `groups`。
  - 两端解码器读取除 `icon_symbol`、`external_id`、`idempotency_key` 外的全部字段，并据此按分组显示列表（规则见 [architecture.md「工作区列表」](architecture.md#工作区列表)）；`tools/live-probe.js` 检查锚点与成员都能在工作区列表里找到、空分组的锚点只是占位。
- `is_ready: false` 的终端没有活动 surface，replay 会返回没有 `render_grid` 的结果（见下）。

### `mobile.terminal.replay`
取终端当前画面。

| 参数 | 说明 |
| --- | --- |
| `surface_id` 或 `terminal_id` | 目标终端（`terminals[].id`） |
| `workspace_id` | 可选 |
| `anchor` | `"screen"`（实时屏幕，不随 Mac 滚动，需要 `terminal.render_grid.screen_anchor.v1`）或 `"viewport"`（镜像 Mac 的滚动位置，默认） |
| `max_scrollback_rows` | **轮询时必须发 `0`**（实测见下）：回答里带多少行屏幕上方的回滚历史。`anchor: "screen"` 时是**最新的 N 行**（旧→新，放在 `scrollback_spans`）；省略时默认 4000，上限 20000（v0.65.2.2 `MobileTerminalScrollbackPreference.swift`） |
| `client_id` + `viewport_columns` + `viewport_rows` (+ `device_kind`、`device_name`) | 可选的视口上报，**会参与共享尺寸协商**（改变 Mac 上终端的大小）。没有视口时**整体省略这些字段**（官方客户端如此；不要发空串和 0） |

返回 `surface_id`、`workspace_id`、`render_grid`、`columns`、`rows`、`seq`（实测 0）、`host_elapsed_ms`（Mac 侧抓取耗时），另有兜底的 `data_b64`（原始字节尾部）和 `snapshot_data_b64`；带 `client_id` 时才有 `size_state` 和 `self_participant_id`。可重试的错误：`viewport_transition`（终端正在改变大小）。**`ok: true` 但没有 `render_grid`**（实测）：终端暂时没有活动 surface（`is_ready: false`，例如工作区正在恢复），客户端应显示"未就绪"并稍后再试，而不是当作错误。

**实测的代价（2026-12-29，真实 Mac）**：不带 `max_scrollback_rows` 时 cmux 把整个回滚缓冲都放进 `scrollback_spans`（上限 4000 行，实测一个终端 1.5 MB、Mac 主线程同步抓取 144 ms、往返 474 ms）；带 `max_scrollback_rows: 0` 只返回屏幕内容（同一终端 29 KB、6 ms、往返 23 ms），小 52 倍。实时轮询不绘制回滚历史，所以每次轮询都带 0。「回看历史」按需再发一次 `mobile.terminal.replay`，带 `anchor: "screen"` + `max_scrollback_rows: N`：返回屏幕上方最新的 N 行，纯只读、不动 Mac（v0.65.2.2 源码注释写明这条路径就是给手机的本地回看用的；按手机宽度重排时历史行也跟着重排）。客户端第一次拉 500 行，到顶再翻倍到 1000、2000、4000（`HISTORY_MAX_ROWS`，照官方 iOS 版的默认深度 `screenAnchorScrollbackRowBudget`），拉回的帧连同屏幕冻结成一幅画面、实时轮询暂停，回到底部再恢复。**`scrollback_spans` 的行号是 `0..<scrollback_rows`、旧→新**，排在 `row_spans`（屏幕自己的行号）上方（v0.65.2.2 `MobileTerminalRenderGrid.swift` 的字段注释）；alternate 屏幕没有 scrollback。**不要用 `mobile.terminal.scroll` 取历史**：它会让 Mac 上的真实视口滚动（`ghostty_surface_mouse_scroll`），Mac 用户看得见，只读配对下也会被拦；它应答里附带的 `render_grid` 预取上限 600 行，与 replay 无关。

`render_grid`（格式 `cmux.render-grid.v1`，实测字段；`scrollback_spans` 仅在不限行数时出现）：

```json
{
  "surface_id": "UUID", "state_seq": 0, "row_space_revision": 11, "terminal_theme_revision": 1,
  "render_epoch": "UUID", "render_revision": 6,
  "columns": 153, "rows": 52,
  "cursor": { "row": 5, "column": 12, "visible": true, "style": "block", "blinking": false },
  "full": true, "cleared_rows": [],
  "styles": [{ "id": 3, "foreground": "#rrggbb", "background": null, "bold": true, "faint": false,
               "italic": false, "underline": false, "blink": false, "inverse": false,
               "invisible": false, "strikethrough": false, "overline": false }],
  "row_spans": [{ "row": 0, "column": 0, "style_id": 3, "text": "plain UTF-8" }],
  "active_screen": "primary", "terminal_foreground": "#…", "terminal_background": "#…",
  "scrollback_rows": 0, "scrollback_spans": [], "anchor": "screen",
  "scrolled_rows": 0, "history_rows": 3321
}
```

要点：`row_spans` 是放在 `(row, column)` 上的连续文本段，文本是普通 UTF-8（不需要 base64 解码，也不需要 VT 解析）；`full: true` 整屏替换，增量帧只替换列出的行、`cleared_rows` 清空；`render_epoch` 变化表示 cmux 重启过，应丢弃旧状态。**本地接口只返回全量帧**（增量推送只存在于官方通道）。**`render_revision` 是抓取计数器，不是内容版本**（实测：同一个静止终端连续两次抓取返回 1、2；每个 surface 从 1 开始），所以"画面没变"要靠比较内容（两端 `GridModel` 用帧内容的签名判断）。

### `mobile.terminal.input` / `mobile.terminal.paste`
- `input`：`{"surface_id","text"}`，`text` 原样写入 PTY（如 `"\u001b"`、`"\u0003"`）；空 `text` → `invalid_params`。返回 `{workspace_id, surface_id, queued, terminal_seq?}`。
- `paste`：`{"surface_id","text","submit_key"}`，以 bracketed paste 粘贴。`submit_key` ∈ `""` / `return`（默认）/ `enter` / `ctrl+enter` / `none`，其它 → `invalid_params`；cmux 会根据终端里运行的 agent 自行选择提交键。返回 `{workspace_id, surface_id, delivery:"delivered"|"queued", submitted, submit_error?, terminal_seq?}`——**提交键失败不是 RPC 错误**，而是 `ok:true` + `submitted:false` + `submit_error`（`input_queue_full` / `surface_unavailable` / `process_exited` / `unknown_key` / `cancelled` / `surface_changed`）。客户端目前只看 `ok`。

输入类方法（`input`/`paste`/`scroll`/`mouse`）在同一连接上按顺序执行。

### `workspace.select`
`{"workspace_id"}`。App 打开工作区时调用——**只读配对不调用**。只读模式在连接层按白名单放行（`gateway.*`、`mobile.host.status`、`mobile.workspace.list`、`feed.list`、`surface.read_text`、不带 `client_id` 的 `mobile.terminal.replay`），其余请求在手机上就被拒绝（错误码 `read_only`），根本不会发给网关。

### `workspace.create` / `workspace.rename` / `workspace.action` / `workspace.close`
管理 Mac 上的工作区。客户端按 `mobile.host.status` 的能力显示入口，判定与官方 iOS 版一致：置顶需要 `workspace.actions.v1`，重命名还需要 `workspace.metadata.v1`，关闭需要 `workspace.close.v1`。

| 方法 | 参数 | 说明与返回（v0.65.2.2 源码核对） |
| --- | --- | --- |
| `workspace.create` | `{"title":"…","working_directory":"~","focus":false}` | `working_directory` 支持 `~` 前缀（旧参数 `cwd` 同义）；`focus:true` 会在 Mac 上选中它。返回 `{window_id, window_ref, workspace_id, workspace_ref, group_id, group_ref, surface_id, surface_ref}`（**没有 `title`**）；缺 `title` → `invalid_params` |
| `workspace.rename` | `{"workspace_id","title"}` | 返回 `{workspace_id, workspace_ref, window_id, window_ref, title}` |
| `workspace.action` | `{"workspace_id","action":"pin"}` | 合法动作：`pin`、`unpin`、`rename`、`clear_name`、`set_description`、`clear_description`、`move_up`、`move_down`、`move_top`、`close_others`、`close_above`、`close_below`、`mark_read`、`mark_unread`、`set_color`、`clear_color`、`mobile_connect`；未知动作 → `invalid_params` + `data.supported_actions`。返回 `{action, workspace_id, workspace_ref, window_id, window_ref, …}` |
| `workspace.close` | `{"workspace_id","force"?}` | 关闭工作区及其终端。返回 `{window_id, window_ref, workspace_id, workspace_ref}`（**没有 `closed`**） |

`workspace_id` 也可以传 `kind:N` 形式的 ref；`*_ref` 就是这种字符串（如 `workspace:3`、`window:1`）。`workspace.select` 的返回与 `close` 同形。找不到工作区 → `not_found`。

### `surface.split` / `surface.read_text` / `surface.focus`

终端菜单的「新建终端」「以文本查看」「在 Mac 上打开」（v0.65.2.2 源码核对：`ControlCommandCoordinator+Surface.swift:291-410`、`+SurfaceJumpToLastPrompt.swift` 的 `surfaceFocusResult`、`Sources/TerminalController.swift` 的 `v2SurfaceReadText`）：

| 方法 | 参数 | 返回 |
| --- | --- | --- |
| `surface.split` | `{"workspace_id","direction":"right","focus":false}`；`direction` ∈ `left/l`、`right/r`、`up/u`、`down/d`（其它 → `invalid_params`）；可选 `surface_id`（要分屏的终端，省略时用该工作区在 Mac 上聚焦的终端）、`working_directory`、`initial_command`、`type`（`agentsession` 只允许 `surface.create`） | `{window_id, window_ref, workspace_id, workspace_ref, pane_id, pane_ref, surface_id, surface_ref, type}`，`surface_id` 是新终端 |
| `surface.read_text` | `{"surface_id"}`（或 `terminal_id`）；可选 `scrollback: bool`、`lines: int`（>0，给了就连回滚一起读） | `{text, base64, workspace_id, workspace_ref, surface_id, surface_ref, window_id, window_ref}`；`base64` 是 `text` 的同一份字节 |
| `surface.focus` | `{"workspace_id","surface_id"}`（官方客户端发 `mobile.surface.focus`，参数相同）；`surface_id` 可以是终端或其它表面 | `{workspace_id, workspace_ref, surface_id, surface_ref, window_id, window_ref}`；Mac 上该工作区被选中、该表面获得焦点 |

要点：官方 iOS 版的「新建终端」走官方通道的 `mobile.terminal.create`（返回 `created_terminal_id`），本地 socket 上没有它，`surface.split` 是等价物；`focus: false` 时 Mac 自己选中的终端不变，手机自行切到新终端。`surface.read_text` 在 socket 的 worker 通道上执行、不占主 actor，受每连接令牌桶限流（突发 9、每 100 ms 补 1），超限返回 `rate_limited`（带 `retry_after_ms`）；它是纯读，所以在只读白名单里。找不到终端 → `not_found`；`surface_id` 指向非终端表面 → `invalid_params`。`surface.focus` 改变 Mac，不在只读白名单里；能力 `surface.focus.v1`（官方客户端按它显示「在 Mac 上打开」）；缺 `surface_id` → `invalid_params`，工作区或表面不存在 → `not_found`。

官方版的「以文本查看」读的是手机本地的 libghostty 表面（含回滚），我们只读屏幕内容；要带历史时再传 `scrollback` / `lines`（代价见上面 replay 一节的实测）。

### `workspace.group.*`（分组管理）

分组管理在本地接口上是一组细粒度动词——coordinator `handleWorkspaceGroup` 的真实分发（v0.65.2.2，`Packages/macOS/CmuxControlSocket/.../ControlCommandCoordinator+WorkspaceGroup.swift:15-49`、`Removal.swift:5-107`）：

`workspace.group.list / create / rename / collapse / expand / pin / unpin / ungroup / delete / add / remove / set_anchor / new_workspace / set_color / set_icon / move / focus`

客户端用了其中 9 个（能力 `workspace.groups.v1`，只读配对全都没有；每次变更后重拉 `mobile.workspace.list`，界面永远跟着 Mac 侧栏走）：

| 方法 | 参数 | 返回 | 备注 |
|---|---|---|---|
| `rename` | `{group_id, name}` | `{group_id, name}` | 组名；事件 `workspace.renamed` |
| `pin` / `unpin` | `{group_id}` | `{group_id, is_pinned}` | 整组的置顶；Mac 侧栏把置顶的组排到置顶层 |
| `create` | `{name, child_workspace_ids?, external_id?/idempotency_key?}` | `{group, created}` | 新建分组；第一个不是别的组锚点的 child 成为本组锚点；`external_id`/`idempotency_key` 相同则幂等返回 `{created: false}`；全部 child 都是别组锚点 → `invalid_state` |
| `add` | `{group_id, workspace_id, placement?, reference_workspace_id?}` | `{group_id, workspace_id}` | 加成员；`placement` ∈ `afterCurrent`/`top`/`end`（缺省 = 末尾），`reference_workspace_id` 必须已是本组成员；目标已是别组锚点 → `invalid_state` |
| `remove` | `{workspace_id}` | `{workspace_id}` | 从所在组移出（工作区保留、变未分组）；锚点不行——Mac 上等价于把顺序原样放回，会被拒（iOS 的移动菜单也不给锚点提供它） |
| `set_anchor` | `{group_id, workspace_id}` | `{group_id, anchor_workspace_id}` | 改锚点；workspace 必须已是该组成员。iOS 界面没有这个动作，本地接口有、清单里有，客户端因此提供（行菜单「设为分组头」） |
| `new_workspace` | `{group_id, placement?}` | `{group_id, workspace_id, workspace_ref}` | 在分组里新建工作区（无标题、家目录，与 `workspace.create` 的默认一致） |
| `ungroup` | `{group_id, remove_generated_anchor?}` | `{group_id, operation: "dissolved", kept_workspace_count, removed_anchor_workspace_id?}` | **解散**：组本身消失，成员保留变未分组；`remove_generated_anchor` 且组是生成式、只剩生成锚点时，那个空壳工作区随组关闭；空且置顶的组 → `invalid_request` |
| `delete` | `{group_id, close_workspaces?}` | 带 `close_workspaces: true`：`{group_id, operation: "closed_workspaces", closed_workspace_count}`；不带则等同 `ungroup` | 删除分组并在 Mac 上关闭全部成员工作区（两端界面都带确认） |

界面没用的动词：`list`（客户端读 `mobile.workspace.list` 顺带的 `groups[]`，形状一致、多 `member_workspace_ids/refs`、`member_count`、`anchor_workspace_provenance` 与 `external_id`）、`collapse` / `expand`（`{group_id}` → `{group_id, is_collapsed}`——**手机端的折叠是本机状态，不回写**，见 architecture「本机折叠」）、`move`（`{group_id, to_index?/before_group_id?/after_group_id?}` 调整组在侧栏的次序）、`set_color`（`{group_id, hex}`，六位十六进制，`null` 清除）、`set_icon`（`{group_id, symbol}`）、`focus`（`{group_id}`，在 Mac 上选中该组锚点所在的工作区）。

**官方 iOS 版用的聚合动词 `workspace.group.action` 在本地 socket 上不存在**（`method_not_found`），`workspace.move` 也不存在；`workspace.action` 的合法动作里没有分组动作；裸 `workspace.list` 不带 `groups`（`Sources/TerminalController.swift:15571-15576, 3676`）。错误码沿用通用的 `invalid_params` / `not_found`，状态冲突用 `invalid_state` / `invalid_request`。未核实：经远程 relay 改写路径是否有额外别名。

来源：cmux v0.65.2.2 的 `Sources/TerminalController+WorkspaceCreate.swift`、`ControlCommandCoordinator+Workspace*.swift`、`TerminalController.swift` 的 v2 feed/input 处理函数，以及 `scripts/stress-cli-socket-api.py`（2026-12-29 第二次逐项核对，结果在仓库的 `research/write-method-shapes` 分支）。模拟 cmux 按同一形状实现（`gateway/internal/cmuxtest/demo_groups.go`，`TestDemoWorkspaceGroups` 钉住 17 个动词的参数与侧栏不变式）。

### `feed.list`
`{"pending_only":true}` → `{"revision":Int,"items":[…]}`（新→旧，最多 200 条，再按帧字节预算截断）。`pending_only` 省略或为 `false` 时回**整条时间线**：已解决与过期的行也在，各带它被决定的内容（见下）。客户端两种都用：待办列表（角标、审批页的待办）带 `true`，完整时间线只在审批页打开时不带它拉（v0.65.2.2 `TerminalController+MobileFeed.swift` 的 `v2MobileFeedList`：`FeedCoordinator.snapshot(pendingOnly:)` 取 `store.pending` 或 `store.items`；遥测类条目——`sessionStart`、`toolUse`、成功的 `toolResult`、`userPrompt`——已在这一层滤掉，手机永远收不到）。`kind` 只有三种需要处理（驼峰拼写；2026-12-29 已对照 `TerminalController+MobileFeed.swift` 与 `FeedCoordinator.swift` 逐字段核对）：

| kind | 字段 | 回复方法 |
| --- | --- | --- |
| `permissionRequest` | `request_id`、`tool_name`、`tool_input`（**恒为工具输入的 JSON 文本**，超过 8000 字符截断并置 `tool_input_truncated:true`） | `feed.permission.reply {"request_id","mode"}`，`mode` ∈ `once` / `always` / `all` / `bypass` / `deny` |
| `question` | `request_id`、`questions:[{id, multi_select, header, prompt, options:[{id,label,description}]}]`（另有拍平的 `question_prompt`、`question_multi_select`、`question_options`，只是第一题的副本） | `feed.question.reply {"request_id","selections":[string]}`——**每题一个字符串，按题目顺序**：选了"自己填写"就是去首尾空白的自由文本，否则是所选选项的**标签**（不是 id）按选项自身顺序用 `", "` 拼接（cmux 自己的卡片 `FeedPanelView.composedAnswers` 与 iOS 的 `AgentFeedQuestionAnswerBuilder` 都这样组）。见下文 |
| `exitPlan` | `request_id`、`plan`（完整计划正文，≤8000 字节）、`plan_summary`（计划第一个非空行）、`default_mode`（五个值都合法，不要假设只有 `manual`） | `feed.exit_plan.reply {"request_id","mode","feedback"?}`，`mode` ∈ `ultraplan` / `bypassPermissions` / `autoAccept` / `manual` / `deny`；**`feedback` 只在有文字时带**——非 nil 的反馈在 Mac 上会变成"阻止并说明原因"的决策 |

每条恒有 `id`（UUID，`event_id` 是同值别名）、`workstream_id`、`source`（`claude` / `codex` / …）、`created_at` / `updated_at`（ISO 8601，UTC）、`status`（`pending` / `resolved` / `expired` / `telemetry`）；`workspace_id` 与 `surface_id` 成对出现（能定位到终端时才有）。**已解决的行**（`status: "resolved"`）另带 `resolved_at` 和 `decision`（`FeedCoordinator.swift` 的 `decisionDict`）：权限是 `{kind:"permission", mode}`，计划是 `{kind:"exit_plan", mode, feedback?}`（只有退回修改的文字非空时才有 `feedback`），提问是 `{kind:"question", selections:[string]}`；**过期的行**（`status: "expired"`）只有 `resolved_at`，没有 `decision`。解码器暂未读取的字段：`plan`、`revision`、`context{last_user_message, assistant_preamble, plan_summary, tool_summary, permission_mode}`、`full_text_preview`、`tool_input_capabilities`、`pattern`。

其它 `kind`（`toolUse`、`toolResult`、`userPrompt`、`assistantMessage`、`sessionStart`、`sessionEnd`、`stop`、`todos`）是遥测。**回复成功本地接口返回 `{"delivered":true}`**（`{"status":…, "item_id", "decision"}` 是手机数据面的形状）；参数缺失或非法 → `invalid_params`；**不查注册表**，过期或未知的 `request_id` 也返回 ok。**新的待处理项不会通过事件流通知**（`feed.changed` 只在官方通道），所以 App 轮询 `feed.list`。

**提问的回复形状**（2026-12-31 读源码核对，`Sources/Feed/FeedPanelView.swift` 的 `composedAnswers`、`Packages/iOS/CmuxMobileShellUI/.../AgentFeedQuestionAnswerBuilder.swift`、本地处理函数 `TerminalController.swift` 的 `v2FeedQuestionReply`）：

- `selections` 的长度等于题目数，每题一个字符串。多选题选了几个，就是这几个选项的 `label` 用 `", "` 连起来；单选题是一个 `label`。
- 每题都可以改成"自己填写"：字符串是用户输入的自由文本（去首尾空白），Mac 上的卡片和 iOS 都在选项之外给一个"其他"输入框，输入即选中它并取消已选的选项。自由文本可以是任何内容，所以服务端不校验它是否匹配选项。
- 两端此前发的是选项 id、且把所有题平铺进一个数组——那是错的，agent 收到的是 `["eslint","merge"]` 这样的 id 而不是标签。现在两端用同一个纯函数 `composeQuestionSelections(questions, drafts)`（原生在 `CmuxProtocol.ets`，网页版在 `proto.js`）组 `selections`，任何一题没答就返回空、不发；模拟 cmux 的 `feed.question.reply` 也按这个形状校验，发 id 会被 `invalid_params` 拒绝。
- `v2FeedQuestionReply` 只检查 `request_id` 是字符串、`selections` 是字符串数组，所以形状错了服务端不会报错——这正是不对着真实 Mac 就看不出来的那种问题，连接测试的 2.12 要在 Mac 上看 agent 实际收到的回答。

**条目只由真实 agent 经 cmux 的 hook 产生**（`cmux hooks feed --source <agent>`）；本地 socket 没有注入条目的方法。能从手机回复的三种都来自 Claude Code（权限请求、AskUserQuestion、ExitPlanMode；hook 由 cmux 的 wrapper 注入），Codex 在普通 TUI 下只有遥测、不出可回复的卡片。hook 最多等约 120 秒，超时回 `{}`、agent 退回自己终端里的提示——卡片出现后要尽快回复（来源：cmux 的 `docs/feed.md`，2026-12-30 读）。

### `workspace.todo.*` / `workspace.status.*`（待办清单）

待办清单是一个 **todo 表面**：`surfaces[].kind == "todo"` 的表面在 `mobile.workspace.list` 里自带清单快照（`TerminalController+MobileSurfaces.swift` 的 `mobileTodoPayload`）——`{status, status_hidden, items:[{id, text, state, origin}]}`，`status` 是工作区状态通道的生效值（`todo` / `working` / `needs-attention` / `review` / `done`），`state` ∈ `pending` / `in_progress` / `completed`，`origin` ∈ `user` / `agent`；清单上限 50 条、每条文本 500 字（`MobileTodoSnapshot.maxItems` / `MobileTodoItem.maxTextLength`）。Mac 的存储把完成的条目排在未完成之后，移动被限制在各自的分区里。

改动走本地 socket 的细粒度动词（`ControlCommandCoordinator+WorkspaceTodo.swift`；官方通道的 `mobile.todo.*` / `mobile.status.*` 是它们的别名）：

| 方法 | 参数 | 返回 |
|---|---|---|
| `workspace.todo.list` | `{workspace_id}` | `{workspace_id, workspace_ref, window_id?, window_ref?, items:[{id, text, state, origin, index}], progress:{completed, total, first_unchecked_text?}}` |
| `workspace.todo.add` | `{workspace_id, text, state?, origin?}` | 清单身份 + `item`（带 `index`）+ `progress`；空文本 → `invalid_params`；满了 → `invalid_state "Checklist is full"` |
| `workspace.todo.set_state` | `{workspace_id, id 或 index, state}` | 同上；条目不存在 → `not_found` |
| `workspace.todo.edit` | `{workspace_id, id 或 index, text}` | 同上 |
| `workspace.todo.remove` | `{workspace_id, id 或 index}` | 同上 + `removed_count` |
| `workspace.todo.move` | `{workspace_id, id 或 index, to_index}` | 同上；`to_index` 被钳到该条目所在完成分区内 |
| `workspace.todo.clear` | `{workspace_id}` | 同上（无 `item`） |
| `workspace.status.get` / `set` / `cycle` | `{workspace_id}`（`set` 另带 `status`） | `{workspace_id, workspace_ref, window_id?, window_ref?, effective, inferred, override:{status, inferred_at_override}?, signals:{…}}` |

状态通道的 `set` 接受五个通道值或 `auto`（清除手动覆盖，回到推断值）；`cycle` 把覆盖沿 `todo → working → needs-attention → review → done → todo` 前进一格；非法值 → `invalid_params`（错误信息原文列出六个合法值）。`effective = override ?? inferred`，`inferred` 由 Mac 的信号推断（agent 是否在等输入、在运行、PR 状态等，`signals` 里逐项给出）。官方 iOS 版的清单 surface（`TodoSurfaceView`）提供：状态通道菜单（含 Automatic）、条目打圈切换状态、点文字行内编辑、滑动删除、末尾添加框——两端照此实现；拖拽重排（`workspace.todo.move`）两端都没有接（手机的拖放手势），要动顺序暂时在 Mac 上动。

### `notification.*`（通知）

Mac 侧栏的通知（`ControlCommandCoordinator+Notification.swift`）。`notification.list` 无参数，返回 `{notifications:[{id, workspace_id, workspace_ref, surface_id?, surface_ref?, title, subtitle, body, created_at, tab_title?, is_read}]}`——**`created_at` 是 ISO 8601 字符串**（与 workspace list 的秒数不同）。官方 iOS 版的通知标签页（`NotificationFeedView`）按天分组、最新在前；行的**主标题是工作区标题**（agent 的通知共用一个通用标题，如 "Claude Code"，工作区才分得清行），通知自己的标题退居次行，`body` 做预览；带 未读筛选、「全部已读」（带确认）与逐行的已读/忽略。

| 方法 | 参数 | 返回 | 备注 |
|---|---|---|---|
| `notification.list` | 无 | 见上 | **只读白名单内**，只读配对可用 |
| `notification.mark_read` | `{id}` 或 `{workspace_id`（或 `tab_id`）`, surface_id?}` 或 `{all: true}`——**恰好一个选择器** | `{marked_read: N, id?/workspace_id+ref?/all?}` | 多选一少选都 `invalid_params`；id 不存在 → `not_found` |
| `notification.dismiss` | `{id}` 或 `{all_read: true}`——恰好一个 | 按 id：该行载荷 + `dismissed: 1`；`all_read`：`{dismissed: N, all_read: true}`（只清除已读的行） | 同上 |
| `notification.create` / `create_for_surface` / `create_for_target` / `clear` / `open` / `jump_to_unread` | 未使用 | | Mac 自己与脚本用 |

iOS 的"标为未读"在本地接口上没有对应动词（只有 `mark_read`），两端都没做。

### `events.stream`
`{"method":"events.stream","params":{"after_seq":0,"names":[],"categories":[],"include_heartbeats":true}}`。同一条连接随后变成事件流：先一条 `ack`，再重放保留的事件，然后是实时事件，每 15 s 一个心跳。

```json
{"type":"event","protocol":"cmux-events","version":1,"boot_id":"…","seq":42,"id":"…-42",
 "name":"workspace.renamed","category":"workspace","occurred_at":"…",
 "workspace_id":null,"surface_id":null,"payload":{}}
```

事件名（按类别）：`workspace.renamed/moved/action`、`pane.*`、`surface.moved/reordered/action/input_sent/key_sent`、`notification.requested` 等、`feed.item.resolved`、`agent.message.<state>` 等、`sidebar.*`、`browser.*`、`config.reloaded`、`mobile.rpc.ready`。**没有任何事件表示终端输出了新内容**，终端画面只能轮询。慢消费者会收到 `{"type":"error","error":{"code":"slow_consumer"}}`。

## 3. 本地接口上**没有**的方法（只在官方通道提供）

`mobile.chat.sessions / session / history / answer`、`notification.feed.*`、`mobile.terminal.close / rename / reattach`、`mobile.workspace.changes.*`（变更摘要、diff）、`mobile.events.subscribe`、`mobile.task.attachment.upload`、`feed.text`。`workspace.task_create` 不存在（新建任务 = `workspace.create` + 向终端粘贴提示词）。`mobile.chat.send` / `mobile.chat.interrupt` 虽可调用，但需要的 `session_id` 只能从调试方法 `chat.sessions.dump` 拿到，本项目改用 `mobile.terminal.paste` 和 `mobile.terminal.input` 实现同样的效果。

## 4. 可用但尚未使用

`workspace.move_to_window / reorder`、`workspace.action` 的其余动作（`set_description`、`set_color`、`move_up`…）、`workspace.group` 的 `list / collapse / expand / move / set_color / set_icon / focus`（其余 9 个已在用，见上）、`workspace.todo` 的 `move / clear / set`（其余已在用，见上）、`mobile.terminal.scroll`（滚动 Mac 上的真实视口，不是取历史的方式）/ `viewport` / `mouse`。

## 5. 版本与错误码

- `mobile.*` 方法从 cmux v0.64 起出现在本地接口上；以上内容在 `v0.65.2.2` 逐项核对过，并与 2026-12-29 的真实 Mac 一致（工作区形状、分组、replay 省略行数时的默认深度 4000 行都与该 tag 的源码吻合；本地接口不报告版本号，无法直接读到 Mac 上的版本）。
- 未知方法返回 `method_not_found`（实测），客户端对 `feed.list` 的这一错误码做了兼容。信封是 `{"id","ok", result | error{code,message,data?}}`（`data` 为 nil 时整个省略）。写路径上常见的错误码：`invalid_params`、`not_found`、`unavailable`、`busy`、`input_queue_full`、`surface_unavailable`、`process_exited`、`protected`、`confirmation_required`、`already_completed`、`internal_error`；密码模式的握手失败是 `auth_unconfigured` / `auth_failed`（`unauthorized` / `account_mismatch` 只出现在手机数据面的授权失败）。
- **cmux 2.0（cmux-next）不兼容**：Swift CLI 被删除，旧命令和 `mobile.*` 都不是 2.0 的接口，2.0 的应用控制接口改用 resource API（`cmux.protocol/2`）。跟进 2.0 需要单独写一个适配层。

## 6. 对着真实 cmux 核对

只读核对用探针；写操作的测试清单在 [real-cmux-test.md](real-cmux-test.md)。

Mac 上运行网关后，从局域网内任何装了 Node 的机器（不需要 Mac 以外的东西）：

```sh
CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<令牌> \
  node tools/live-probe.js --seconds 10 --capture /tmp/capture.json --scrollback 600   # 只读探针
node tools/run-native-tests.js --capture /tmp/capture.json            # 原生 ArkTS 解码器过同一批帧
```

探针只发白名单里的只读方法（`send()` 里硬编码），把每个应答过一遍网页版的真实解码器，检查字段类型、span 是否越界、时间戳单位、能力字符串等，并报告回滚限额带来的差别。`--scrollback 600` 另外抓一帧"屏幕上方最新 600 行"的回看（`anchor: "screen"` + `max_scrollback_rows: 600`，纯只读），整帧作为一条 replay 存进 capture，两端解码器因此也过一遍真实的 `scrollback_spans`——这正是「回看历史」拉的那种帧，连接测试时顺手抓一帧就能核对它的行号与代价。capture 含真实终端文本，不要提交进仓库。cmux 更新后重跑这两条命令，就能知道线缆形状有没有变。
