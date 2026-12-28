# cmux 本地控制接口使用说明

本项目依赖 cmux 的 **v2 本地控制接口**（Unix socket，按行分隔的 JSON）。本文记录我们实际使用的方法、参数和返回格式，供维护和跟进 cmux 更新时对照。

> 来源：阅读 [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux) 的源码，以 tag **`v0.65.2.2`**（2026-10 的最新稳定版）为准。cmux 没有对这些方法做线缆级别的稳定性承诺（`docs/cli-contract.md` 只是尽力而为的 CLI 契约），所以 App 在运行时通过 `mobile.host.status` 的 `capabilities` 做能力检测。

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
无参数。返回 `mac_device_id`、`mac_display_name`、`workspace_count`、`terminal_fidelity`（值为 `render_grid`）、`capabilities: string[]`。网关每次连上都会调用一次，用来判断 socket 模式和 cmux 版本。

常用能力：`terminal.replay.v1`、`terminal.render_grid.v1`、`terminal.render_grid.screen_anchor.v1`、`feed.v1`、`workspace.actions.v1`、`workspace.close.v1`。

### `mobile.workspace.list`
参数全部可选：`workspace_id`、`terminal_id`、`window_id`。返回 `{"workspaces":[…],"host_status":{…}}`（`host_status` 即上面的 host status）。每个工作区：

```json
{
  "id": "UUID", "title": "…", "current_directory": "…",
  "is_selected": false, "is_pinned": false,
  "has_unread": false, "unread_count": 0,
  "last_activity_at": 1760000000, "preview": "…",
  "terminals": [{ "surface_id": "UUID", "title": "…" }]
}
```

### `mobile.terminal.replay`
取终端当前画面。

| 参数 | 说明 |
| --- | --- |
| `surface_id` 或 `terminal_id` | 目标终端 |
| `workspace_id` | 可选 |
| `anchor` | `"screen"`（实时屏幕，不随 Mac 滚动，需要 `terminal.render_grid.screen_anchor.v1`）或 `"viewport"`（镜像 Mac 的滚动位置，默认） |
| `client_id` + `viewport_columns` + `viewport_rows` | 可选的视口上报，**会参与共享尺寸协商**（可能改变 Mac 上终端的大小），本项目不发 |
| `max_scrollback_rows` | 仅 screen 锚点 |

返回 `surface_id`、`render_grid`、`columns`、`rows`、`seq`、`host_elapsed_ms`、`size_state`、`self_participant_id`，另有兜底的 `data_b64`（原始字节尾部）和 `snapshot_data_b64`。可重试的错误：`viewport_transition`（终端正在改变大小）。

`render_grid`（格式 `cmux.render-grid.v1`）：

```json
{
  "surface_id": "UUID", "state_seq": 1234, "applied_input_sequence": 9,
  "render_epoch": "…", "render_revision": 57,
  "columns": 120, "rows": 30,
  "cursor": { "row": 5, "column": 12, "visible": true, "style": "block", "blinking": false },
  "full": true, "cleared_rows": [],
  "styles": [{ "id": 3, "foreground": "#rrggbb", "background": null, "bold": true, "faint": false,
               "italic": false, "underline": false, "blink": false, "inverse": false,
               "invisible": false, "strikethrough": false, "overline": false }],
  "row_spans": [{ "row": 0, "column": 0, "style_id": 3, "text": "plain UTF-8" }],
  "active_screen": "primary", "terminal_foreground": "#…", "terminal_background": "#…",
  "scrollback_rows": 0, "scrollback_spans": [], "anchor": "screen",
  "scrolled_rows": 0, "history_rows": 1042
}
```

要点：`row_spans` 是放在 `(row, column)` 上的连续文本段，文本是普通 UTF-8（不需要 base64 解码，也不需要 VT 解析）；`full: true` 整屏替换，增量帧只替换列出的行、`cleared_rows` 清空；`render_epoch` 变化表示 cmux 重启过，应丢弃旧状态。**本地接口只返回全量帧**（增量推送只存在于官方通道）。

### `mobile.terminal.input` / `mobile.terminal.paste`
- `input`：`{"surface_id","text"}`，`text` 原样写入 PTY（如 `"\u001b"`、`"\u0003"`）。
- `paste`：`{"surface_id","text","submit_key":"return|enter|ctrl+enter|none"}`，以 bracketed paste 粘贴；cmux 会根据终端里运行的 agent 自行选择提交键。返回 `{"submitted":bool,…}`。

输入类方法（`input`/`paste`/`scroll`/`mouse`）在同一连接上按顺序执行。

### `workspace.select`
`{"workspace_id"}`。App 打开工作区时调用。

### `workspace.create` / `workspace.rename` / `workspace.action` / `workspace.close`
管理 Mac 上的工作区。客户端按 `mobile.host.status` 的能力显示入口，判定与官方 iOS 版一致：置顶需要 `workspace.actions.v1`，重命名还需要 `workspace.metadata.v1`，关闭需要 `workspace.close.v1`。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `workspace.create` | `{"title":"…","working_directory":"~","focus":false}` | `working_directory` 支持 `~` 前缀（旧参数 `cwd` 同义）；`focus:true` 会在 Mac 上选中它。返回 `{"workspace_id"}` |
| `workspace.rename` | `{"workspace_id","title"}` | |
| `workspace.action` | `{"workspace_id","action":"pin"}` | `pin`、`unpin`、`mark_read`、`set_description`、`set_color`、`move_up`… |
| `workspace.close` | `{"workspace_id"}` | 关闭工作区及其终端 |

来源：cmux v0.65.2.2 的 `scripts/stress-cli-socket-api.py` 与 `Sources/TerminalController+WorkspaceCreate.swift` 逐项核对。

### `feed.list`
`{"pending_only":true}` → `{"items":[…]}`。`kind` 只有三种需要处理（驼峰拼写）：

| kind | 字段 | 回复方法 |
| --- | --- | --- |
| `permissionRequest` | `request_id`、`tool_name`、`tool_input`（可能是字符串或对象） | `feed.permission.reply {"request_id","mode"}`，`mode` ∈ `once` / `always` / `all` / `bypass` / `deny` |
| `question` | `request_id`、`questions:[{id, multi_select, header, prompt, options:[{id,label,description}]}]`（另有拍平的 `question_prompt`、`question_multi_select`、`question_options`） | `feed.question.reply {"request_id","selections":[选项 id]}` |
| `exitPlan` | `request_id`、`plan`、`plan_summary`、`default_mode` | `feed.exit_plan.reply {"request_id","mode","feedback"}`，`mode` ∈ `ultraplan` / `bypassPermissions` / `autoAccept` / `manual` / `deny` |

其它 `kind`（`toolUse`、`toolResult`、`assistantMessage`、`sessionStart`…）是遥测。回复成功返回 `{"delivered":true}`。**新的待处理项不会通过事件流通知**（`feed.changed` 只在官方通道），所以 App 轮询 `feed.list`。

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

`workspace.move_to_window / reorder`、`workspace.action` 的其余动作（`set_description`、`set_color`、`move_up`…）、`workspace.todo.*`、`workspace.status.*`、`notification.list / mark_read / dismiss`、`mobile.terminal.scroll / viewport / mouse`。这些对应路线图里的阶段 4。

## 5. 版本

- `mobile.*` 方法从 cmux v0.64 起出现在本地接口上；以上内容在 `v0.65.2.2` 逐项核对过。
- **cmux 2.0（cmux-next）不兼容**：Swift CLI 被删除，旧命令和 `mobile.*` 都不是 2.0 的接口，2.0 的应用控制接口改用 resource API（`cmux.protocol/2`）。跟进 2.0 需要单独写一个适配层。
