# 写操作线缆形状核对（cmux `v0.65.2.2`）

日期：2026-12-29。只读方法已在真实 cmux 上实测过（见 `docs/protocol.md` §6）；写操作无法碰真实 Mac，本文全部以 tag `v0.65.2.2` 的 Swift 源码为准逐项核对，并与 `docs/protocol.md`、两端客户端（ArkTS `CmuxApi.ets`、Web `app.js`）和测试替身（`gateway/internal/cmuxtest/demo.go`）对照。

先说结论：**我们两个客户端发送的每一种写操作的参数名、参数形状、枚举取值都与源码一致，没有需要修的线缆不匹配。** 有出入的全部在测试替身 `demo.go` 的**响应**侧（模拟返回的字段和错误码与真机不同），以及 `docs/protocol.md` 两处可以写得更准确的描述——都不影响现有客户端（它们只读 `ok` 与少量字段），修法另开票。

## 0. 路由背景（影响"哪个 handler 接住我们发的请求"）

网关连的是 cmux 的**本地 v2 控制插座**（newline JSON，`{"id",method,params}` → `{"id",ok,result}` / `{"id",ok,false,error:{code,message,data}}`，编码器见 `Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Wire/ControlResponseEncoder.swift:26-56`）。这条路上有两条分发线：

- 控制插座自身：`processV2Command` → `ControlCommandCoordinator.handle(_:)`（`Coordinator/ControlCommandCoordinator.swift:70-99`），`mobile.*` 动词由 `handleMobileHost`/`handleMobileHostAsync` 用别名接住（`Coordinator/MobileHost/ControlCommandCoordinator+MobileHost.swift:38-85`：`mobile.terminal.input`≡`terminal.input`、`mobile.terminal.paste`≡`terminal.paste` 等），最终调用与手机数据面**同一批 `v2Mobile*` 函数体**。
- 手机数据面（`mobileHostHandleRPC`，`Sources/TerminalController.swift:15463` 起的巨型 switch）：官方 iOS 通道。`workspace.select`/`workspace.rename` **不在这个 switch 里**，会在手机数据面上得到 `method_not_found`（`Sources/TerminalController.swift:15659-15663`，"Unknown mobile method"）——我们不走这条路，无影响。

## 1. 逐项对照表

### 1.1 `mobile.terminal.input`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController.swift:16437-16514`（`v2MobileTerminalInput`） | |
| 参数 | 同上：16438（`text`，非空字符串，否则 `invalid_params` "Missing text"）；16441-16449（可选 `workspace_id` 校验；终端寻址 `surface_id` 或 `terminal_id` 或 `tab_id`，三者同时出现必须一致，见 `mobileTerminalAliasUUID` `Sources/TerminalController.swift:15941-15961`） | `{surface_id, text}` ✓（我们只发 `surface_id`） |
| 返回 ok | 16497-16513：`{workspace_id, surface_id, queued:bool, terminal_seq?}`（`input_ack` 只在带 `input_sequence` 的 exactly-once 输入时附加，见 `Sources/TerminalController+MobileInputDelivery.swift:34-37`；我们不发） | |
| 错误码 | `invalid_params`；终端不存在 → `not_found`（`Sources/TerminalController+MobileInputDelivery.swift:60-67`）；写失败 → `input_queue_full` / `surface_unavailable` / `process_exited`（16485-16489，识别输入时改为 ok 携带 `error` 字段） | |
| 我们发送 | ArkTS `entry/src/main/ets/core/cmux/CmuxApi.ets:121-124`；Web `gateway/internal/web/static/app.js:1286-1290` | **match** |

### 1.2 `mobile.terminal.paste`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController.swift:16596-16764`（`v2MobileTerminalPaste`） | |
| 参数 | `text` 非空（16597）；`submit_key` 可选，默认 `"return"`，合法值 `""`、`return`、`enter`、`ctrl+enter`、`none`（大小写不敏感；16505-16617），越界 → `invalid_params` data `{"submit_key":…}`。注意 `return` 只是"提交意图"：Mac 端会在终端是 Claude 且文本多行时升级为 `ctrl+enter`（16648-16653） | `submit_key ∈ {return, enter, ctrl+enter, none}` ✓（我们只用 `return`/`none`：`CmuxApi.ets:130-133`、`app.js:1270-1275`） |
| 返回 ok | 16751-16763：`{workspace_id, surface_id, delivery:"delivered"\|"queued", submitted:bool, submit_error?, terminal_seq?}`；提交键失败**不是** RPC 错误而是 `submitted:false`+`submit_error`（16680-16735：`input_queue_full`/`surface_unavailable`/`process_exited`/`unknown_key`/`cancelled`/`surface_changed`） | 我们文档"返回 `{submitted,…}`" ✓ |
| 错误码 | `invalid_params`、`busy`（同 surface 已有提交在途，16636-16638）、`not_found`、`input_queue_full`/`surface_unavailable`/`process_exited` | |
| 我们发送 | `CmuxApi.ets:130-133`；`app.js:1270-1275` | **match** |

### 1.3 `feed.permission.reply`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController.swift:6843-6865`（`v2FeedPermissionReply`；控制插座分发在 1838-1839，手机数据面在 15629-15630，共用同一函数体，最终都走 `FeedCoordinator.deliverReply`，`Sources/Feed/FeedCoordinator.swift:511`） | |
| 参数 | `request_id:string` 必填；`mode:string` 必须 ∈ `WorkstreamPermissionMode` 的 raw value：`once\|always\|all\|bypass\|deny`（枚举定义 `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamPayload.swift:5-10`；错误信息原文列出同样五个） | ✓ |
| 返回 ok | 6864：`{"delivered": true}`；**未知 request_id 也返回 ok**（函数体不查注册表，只投递） | 文档 ✓（`docs/protocol.md:117`） |
| 错误码 | `invalid_params` ×2（缺 request_id / 非法 mode） | |
| 我们发送 | `CmuxApi.ets:142-145`；`app.js:1310-1315` | **match** |

### 1.4 `feed.question.reply`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController.swift:6867-6887`（`v2FeedQuestionReply`） | |
| 参数 | `request_id:string`；`selections:[string]`（6875 强制字符串数组）——是**选项 id**（`WorkstreamDecision.question(selections: [String])`，`WorkstreamItem.swift:11`），不是序号 | ✓（我们发选项 id：`CmuxApi.ets:147-150`、`app.js:1327-1331`） |
| 返回 ok | 6886：`{"delivered": true}`（未知 request_id 同样 ok） | |
| 错误码 | `invalid_params` ×2 | |
| 我们发送 | 同上 | **match** |

### 1.5 `feed.exit_plan.reply`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController.swift:6889-6912`（`v2FeedExitPlanReply`） | |
| 参数 | `request_id:string`；`mode` ∈ `WorkstreamExitPlanMode`：`ultraplan\|bypassPermissions\|autoAccept\|manual\|deny`（枚举 `WorkstreamPayload.swift:14-19`，错误信息同）；`feedback:string` 可选（6906，缺省 nil） | ✓（ArkTS 总是带 `feedback`（含空串）；Web 固定 `feedback:""`——空串被当作"有反馈文本"传给 hook 翻译成 block+reason，见 `WorkstreamItem.swift:6-9` 注释。官方 iOS 客户端在用户不给反馈时发的是**不带 feedback 字段**的请求；空串与缺省在语义上可能不同，实测无法验证，列入待办） |
| 返回 ok | 6911：`{"delivered": true}` | |
| 错误码 | `invalid_params` ×2 | |
| 我们发送 | `CmuxApi.ets:152-156`；`app.js:1310-1315` | **match**（见上注） |

### 1.6 `workspace.create`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Sources/TerminalController+WorkspaceCreate.swift:27-75`（`v2WorkspaceCreate`，控制插座经 `Coordinator/Workspace/ControlCommandCoordinator+Workspace.swift:26-27,169-172` 进入；手机数据面走 315 行起的 `v2MobileWorkspaceCreate`，强制 `focus=false` 等，我们不走） | |
| 参数 | `title`（可选，空则自动命名，`Sources/TerminalController+WorkspaceCreateExecutionPreparation.swift:73-74`）；目录：`working_directory` 优先，`cwd` 为回退别名（同文件 61-71；两者都做 `~` 展开，`Sources/TerminalController+WorkspaceCreate.swift:15-22`）；`focus` 可选默认 false（ExecutionPreparation 187）；另有 `operation_id`、`initial_command`、`initial_input`、`initial_env`、`workspace_env`、`group_id`、`group_placement`/`placement`、`group_reference_workspace_id`/`reference_workspace_id`、`layout`、`description`、`title_source` 等（我们不发） | `{title, working_directory, focus:false}` ✓；"cwd 同义" 的说法 ✓（`docs/protocol.md:101` 措辞正确：仅当未给 `working_directory` 时 `cwd` 才生效，且 `cwd` 非字符串报 `invalid_params`） |
| 返回 ok | `Sources/TerminalController+WorkspaceCreate.swift:160-177`：`{window_id\|null, window_ref, workspace_id, workspace_ref, group_id\|null, group_ref, surface_id\|null, surface_ref}` | 文档"返回 `{workspace_id}`"是子集 ✓ |
| 错误码 | `invalid_params`、`unavailable`、`internal_error`、`already_completed`（幂等 operation_id 已完成）、`persistence_failed`（`WorkspaceCreatePreparation.swift:29-41`、`TerminalController+WorkspaceCreate.swift:48-53,97-101`） | |
| 我们发送 | `CmuxApi.ets:164-171`；`app.js:1198` | **match** |

### 1.7 `workspace.rename`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Coordinator/Workspace/ControlCommandCoordinator+Workspace.swift:666-702`（`workspaceRename`） | |
| 参数 | `workspace_id`（UUID 或 `kind:N` ref，解析器 `Coordinator/ControlCommandCoordinator.swift:273-279`）；`title`（trim 后非空） | `{workspace_id, title}` ✓ |
| 返回 ok | 694-700：`{workspace_id, workspace_ref, window_id\|null, window_ref, title}` | |
| 错误码 | `unavailable`（TabManager 不可用，先于参数校验）、`invalid_params` ×2、`not_found` | |
| 我们发送 | `CmuxApi.ets:179-182`；`app.js:1206` | **match** |

### 1.8 `workspace.action`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | 控制插座：`Sources/TerminalController+ControlSystemContext2.swift:16-27` 桥接到 `Sources/TerminalController.swift:5491-5720`（`v2WorkspaceAction`） | |
| 参数 | `workspace_id`（**可选**，缺省为当前选中工作区，5541）；`action`（缺 → `invalid_params` "Missing action"） | `{workspace_id, action}` ✓ |
| 合法 action | 5498-5505：`pin, unpin, rename, clear_name, set_description, clear_description, move_up, move_down, move_top, close_others, close_above, close_below, mark_read, mark_unread, set_color, clear_color, mobile_connect`；未知 action → `invalid_params`，data 含 `{action, supported_actions}`（5507-5510）。手机数据面另有白名单子集（`pin, unpin, rename, set_description, clear_description, set_color, clear_color, mark_read, mark_unread`，`Sources/TerminalController+MobileNotificationSync.swift:358-366`），越界返回 `method_not_found`（`TerminalController.swift:15829-15838`）——我们只用 `pin/unpin/mark_read`，两个列表都在内 | ✓ |
| 返回 ok | 5578-5589：`{action, workspace_id, workspace_ref, window_id\|null, window_ref, …动作附加字段}`（`pinned`/`title`/`description`/`index`/`closed`/`color`） | |
| 错误码 | `invalid_params`（缺 action / 未知 action / rename 缺 title / set_color 缺 color 等）、`not_found`、`unavailable`、`confirmation_required`（close 系动作，5557）、`conflict`（仅手机面长描述，15858-15862） | |
| 我们发送 | `CmuxApi.ets:184-188`；`app.js:1595` | **match** |

### 1.9 `workspace.close`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | 控制插座：`Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Coordinator/Workspace/ControlCommandCoordinator+WorkspaceClose.swift:5-63`（`workspaceClose`）；手机数据面是另一个函数 `v2MobileWorkspaceClose`（`Sources/TerminalController+MobileWorkspaceList.swift:320-372`）——**两条路返回形状不同** | |
| 参数 | `workspace_id`（必填，UUID/ref）；`force` 可选默认 false（15 行） | `{workspace_id}` ✓ |
| 返回 ok | 控制插座 56-61：`{window_id\|null, window_ref, workspace_id, workspace_ref}`（无 `closed` 字段）；手机面 366-371：`{closed:true, workspace_id, workspace_ref, window_id\|null, window_ref}`。我们走控制插座 | |
| 错误码 | `unavailable`、`invalid_params`、`not_found`、`protected`（置顶工作区）、`confirmation_required`（有运行中进程，提示 force）、`internal_error`；手机面同码但 `not_found` 带 `data.workspace_id` | |
| 我们发送 | `CmuxApi.ets:173-177`；`app.js:1210` | **match** |

### 1.10 `workspace.select`

| 项 | 源码 | 内容 |
| --- | --- | --- |
| 函数体 | `Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Coordinator/Workspace/ControlCommandCoordinator+Workspace.swift:176-207`（`workspaceSelect`；**仅控制插座**，手机数据面无此方法） | |
| 参数 | `workspace_id` 必填（UUID/ref）；可选路由选择器 `window_id`/`group_id`/`surface_id`/`terminal_id`/`tab_id`/`pane_id`（`ControlCommandCoordinator.swift:292-305`） | `{workspace_id}` ✓ |
| 返回 ok | 199-205：`{window_id\|null, window_ref, workspace_id, workspace_ref}` | |
| 错误码 | `unavailable`、`invalid_params`、`not_found`（data 带 `workspace_id`+`workspace_ref`） | |
| 我们发送 | `CmuxApi.ets:158-161`；`app.js:1238` | **match** |

### 1.11 错误码拼法

| 码 | 源码出处 |
| --- | --- |
| `method_not_found` | 控制插座：`Sources/Surfaces/SurfaceSocketCommands.swift:118`（"Unknown method"）、`Sources/TerminalController+ControlSocketAsync.swift:279-286`；手机数据面：`Sources/TerminalController.swift:15659-15663`（"Unknown mobile method"，data `{"method":…}`）。与实测一致 ✓ |
| 信封 | 成功 `{"id","ok":true,"result"}`、失败 `{"id","ok":false,"error":{"code","message","data"?}}`（`data` 为 nil 时整个省略）、编码失败兜底 `{"ok":false,"error":{"code":"encode_error",…}}`（`Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Wire/ControlResponseEncoder.swift:26-56,16-18`） |
| `invalid_params` | 所有写方法的参数校验（上表各行） |
| `not_found` | 终端/工作区/feed 目标不存在（上表各行） |
| `unauthorized` | 手机数据面 Stack 授权失败（`Sources/Mobile/MobileHostService.swift:1325-1331`）；本地插座密码模式是 `auth_unconfigured` / `auth_failed`（`Sources/TerminalController+SocketClientCapability.swift:886-898`），另有 `account_mismatch`（`MobileHostService.swift:1315-1324`） |
| 其它见过的写路径错误码 | `busy`、`input_queue_full`、`surface_unavailable`、`process_exited`、`protected`、`confirmation_required`、`unavailable`、`internal_error`、`timeout`、`already_completed`、`persistence_failed`、`conflict`、`viewport_transition` |

## 2. Mismatches（都不需要改客户端发送侧）

1. **测试替身 `gateway/internal/cmuxtest/demo.go` 的响应形状与真机不同**（客户端只判 `ok`，不受影响，但用替身测不到真机形状）：
   - `workspace.close`：demo 返回 `{"closed":true}`（demo.go:542，抄的是手机面形状）；本地插座真机返回 `{window_id|null, window_ref, workspace_id, workspace_ref}`（无 `closed`）。
   - `workspace.select`：demo 返回 `{"selected":true}`（demo.go:470）；真机返回 `{window_id|null, window_ref, workspace_id, workspace_ref}`。
   - `workspace.create`：demo 返回 `{workspace_id, title}`（demo.go:506）；真机返回 `{window_id, window_ref, workspace_id, workspace_ref, group_id, group_ref, surface_id, surface_ref}`（无 `title`）。
   - `workspace.rename`/`workspace.action`：demo 返回 `{workspace_id, title|action}`（demo.go:567,603），真机额外带 `workspace_ref`/`window_id|null`/`window_ref`（action 还带动作附加字段）——键值子集，无冲突。
   - `feed.*.reply` 对**未知 request_id**：真机仍返回 `{"delivered":true}`（投递函数不校验注册表，`TerminalController.swift:6843-6912`）；demo 返回 `not_found`（demo.go:449-451）。网页端"回复后从列表删除"的逻辑若在真机上遇到过期 request_id，行为会与 demo 不同（真机不报错）。
   - 未知 `workspace.action` 动作：demo 返回自造错误码 `unknown_action`（demo.go:599）；真机是 `invalid_params` + `data.supported_actions`。
   - `mobile.terminal.paste`：demo 不校验 `submit_key`（任意值都收）；真机越界返回 `invalid_params`。demo `input` 不要求 `text` 非空；真机返回 `invalid_params` "Missing text"。demo `input` 返回 `{"input_ack":{"status":1}}`（demo.go:831）；真机（不带 `input_sequence` 时）返回 `{workspace_id, surface_id, queued, terminal_seq?}`。
2. **`docs/protocol.md` 两处可以更准**（非错误）：§2 `workspace.create` "返回 `{workspace_id}`" —— 实际还返回 `workspace_ref`、`window_id/null`、`group_id/null`、`surface_id/null` 及各自 ref；§2 `workspace.close` 未写返回形状（真机无 `closed` 字段，若未来客户端想确认关闭结果应判 `ok` 而不是找 `closed`）。
3. **`feed.exit_plan.reply` 的 `feedback` 空串**：ArkTS/Web 固定发 `feedback:""`，源码把它当"用户要求修改计划"的反馈文本（`WorkstreamItem.swift:6-9`：非 nil 时 hook 翻译成 `{decision:block, reason:feedback}`）；官方 iOS 在"不改计划"时不带该字段。空串是否与 nil 同义无法从源码确认（`String?` 判 nil，空串非 nil）——列入待办。

## 3. Open questions

- `feedback:""` 与不传 `feedback` 在 hook 语义上是否等价——源码看不透（在 hook 翻译层，`Packages/macOS/CMUXAgentLaunch` 之外），等能碰真实 Mac 时实测。稳妥做法（可另开票）：仅在用户输入了文字时携带 `feedback`。
- demo.go 是否值得改成真机形状（补 ref 字段、去掉 `closed`/`selected`/`input_ack`、校验 `submit_key`）——属于测试保真度改进，不在本票修。
- `mobile.terminal.paste` 的 `submit_error` 取值（`input_queue_full`/`surface_unavailable`/`process_exited`/`unknown_key`/`cancelled`/`surface_changed`）两端客户端目前完全没读；若以后要提示"已粘贴但未提交"，以 `TerminalController.swift:16680-16735` 为准。

## 4. 来源清单（cmux tag `v0.65.2.2`）

- `Sources/TerminalController.swift`：16437（input）、16596（paste）、6843/6867/6889（三个 feed reply）、5491（workspace.action）、15829（v2MobileWorkspaceAction）、15941（终端别名）、15463/15659（手机面分发与 method_not_found）
- `Sources/TerminalController+WorkspaceCreate.swift`：27、160、315；`Sources/TerminalController+WorkspaceCreateExecutionPreparation.swift`：47-74、187
- `Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Coordinator/Workspace/ControlCommandCoordinator+Workspace.swift`：26-50、169-207、666-702；`…+WorkspaceClose.swift`：5-63
- `Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Coordinator/MobileHost/ControlCommandCoordinator+MobileHost.swift`：38-85；`Coordinator/ControlCommandCoordinator.swift`：70-99、127-184、265-305
- `Packages/macOS/CmuxAgentLaunch/…`（实际路径 `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/`）：`WorkstreamItem.swift:4-12`、`WorkstreamPayload.swift:5-19`
- `Sources/TerminalController+MobileWorkspaceList.swift:320`（v2MobileWorkspaceClose）、`Sources/TerminalController+MobileInputDelivery.swift:60-75`、`Sources/TerminalController+ControlSystemContext2.swift:16-27`、`Sources/TerminalController+MobileNotificationSync.swift:358-373`、`Sources/TerminalController+SocketClientCapability.swift:886-898`、`Sources/Mobile/MobileHostService.swift:1321-1331`、`Sources/Mobile/MobileHostOrderedRequestQueue.swift:37-55`、`Sources/Surfaces/SurfaceSocketCommands.swift:118`、`Sources/TerminalController+ControlSocketAsync.swift:279-286`
- 信封：`Packages/macOS/CmuxControlSocket/Sources/CmuxControlSocket/Wire/ControlResponseEncoder.swift:16-56`

我们侧：`docs/protocol.md:87-117,141`、`entry/src/main/ets/core/cmux/CmuxApi.ets:121-188`、`entry/src/main/ets/model/CmuxProtocol.ets:446-468`（只读白名单未含任何写方法 ✓）、`gateway/internal/web/static/app.js:1198,1206,1210,1238,1270,1286,1310-1315,1327,1595`、`gateway/internal/cmuxtest/demo.go:203-213,417-455,458-473,478-510,514-546,549-571,574-607,747-834,836-856`
