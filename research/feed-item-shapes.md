# feed.list 条目真实形状 vs 两端解码器（cmux v0.65.2.2）

核对 wayfinder 票 #3。所有"真实形状"均逐字读自 [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux) tag **`v0.65.2.2`** 的源码（2026-12-29，经 GitHub API 按文件读取；未 clone）。行号是该 tag 下的行号。

**结论先行：两端解码器读取的每一个字段都与真实形状吻合，未发现会导致解码错误的字段名/类型不一致。** 不一致都在"注释/文档与真实不符"和"模拟 cmux（fake）缺字段"这两类，不影响功能；另有若干真实字段我们没读（属能力缺口，不是 bug）。修法另开票。

关键源文件（tag v0.65.2.2）：

| 文件 | 作用 |
| --- | --- |
| `Sources/TerminalController+MobileFeed.swift` | `feed.list` 处理器 `v2MobileFeedList` + 移动端行增强（即本票所指的"编码器"） |
| `Sources/Feed/FeedCoordinator.swift` | `FeedSocketEncoding.itemDict`（控制口条目基础编码）、`isMobileFeedRenderable`、回复结果编码 |
| `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamKind.swift` | `kind` 枚举与 rawValue |
| `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamPayload.swift` | payload 结构、权限/退出计划模式的合法值 |
| `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamItem.swift` | 条目字段与 `status` 语义 |
| `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamStore.swift` | hook 事件 → 条目（`decode(event:source:)`） |
| `Packages/macOS/CMUXAgentLaunch/Sources/CMUXAgentLaunch/Workstream/WorkstreamEvent.swift` | hook 帧的 `tool_input` 归一化为 JSON 字符串 |
| `Packages/iOS/CmuxMobileRPC/Sources/CmuxMobileRPC/MobileAgentFeedListResponse.swift` | 官方 iOS 客户端解码器（交叉印证） |

我们这端：`entry/src/main/ets/model/CmuxProtocol.ets`、`gateway/internal/web/static/proto.js`（两者字段集完全一致）、`gateway/internal/cmuxtest/demo.go`、`docs/protocol.md`。

注意：仓库里没有名为 `TerminalController+MobileFeed.swift` 之外的单体"FeedItem"模型；条目编码分两层——控制口基础编码 `FeedSocketEncoding.itemDict`（`Sources/Feed/FeedCoordinator.swift:1993-2077`）加上移动端增强（`Sources/TerminalController+MobileFeed.swift:122-216`）。

## 1. 信封与列表行为

| 事实 | 真实形状（出处） | 我们的解码器 | 判定 |
| --- | --- | --- | --- |
| 响应信封 | `{"revision": <Int>, "items": [<row>…]}`（`Sources/TerminalController+MobileFeed.swift:114-117`） | 只读 `items`（`CmuxProtocol.ets:385`、`proto.js:1015`） | **部分**：能解码；`revision` 被忽略（`docs/protocol.md:109` 也写成 `{"items":[…]}`） |
| `pending_only` 参数 | 被尊重：`params["pending_only"] as? Bool ?? false`（`MobileFeed.swift:59`）→ `snapshot(pendingOnly:)`（`FeedCoordinator.swift:1189-1203`）→ `store.pending = items.filter { $0.status.isPending }`（`WorkstreamStore.swift:37-39`） | 我们总发 `pending_only:true`（`CmuxApi.ets:137`） | 吻合 |
| `pending_only:true` 时返回什么 | 只有 `status=="pending"` 的行。遥测 kind 在条目构造时被强制 `status=.telemetry`（`WorkstreamItem.swift:99-100`），因此不会混入 | 解码器注释"only pending, actionable items are returned"（`CmuxProtocol.ets:378`） | 吻合 |
| 行序与上限 | 新→旧排序（`MobileFeed.swift:103-106`），最多 200 行（`:49,:107`），再按帧字节预算截断（`:109-113,218-275`）——**返回条数可能少于实际** | 未依赖条数/顺序语义 | 吻合 |
| 可见性门 | `isMobileFeedRenderable`：三种可操作 kind 要求 `request_id` 非空（permissionRequest 还要求 `tool_name`）（`FeedCoordinator.swift:1873-1906`） | 解码器丢弃 `request_id==''` 的行（`CmuxProtocol.ets:409-411`、`proto.js:1039-1041`） | 吻合（与 cmux 自己的门一致，不会丢真实待审行） |

## 2. 每行公共字段

`FeedSocketEncoding.itemDict`（`Sources/Feed/FeedCoordinator.swift:1993-2077`）+ 移动端增强（`Sources/TerminalController+MobileFeed.swift:122-216`）：

| 字段 | 真实形状（出处） | 我们读取 | 判定 |
| --- | --- | --- | --- |
| `id` | UUID 字符串，恒有（`FeedCoordinator.swift:1996`） | `id` | 吻合 |
| `event_id` | 移动端别名，与 `id` 同值（`MobileFeed.swift:130`） | 未读 | 吻合（未用） |
| `workstream_id` | 字符串，恒有，形如 `claude-<sessionId>`（`FeedCoordinator.swift:1997`；`WorkstreamItem.swift:45-46`） | 未读 | 吻合（未用） |
| `source` | 字符串，恒有；合法值 `claude, codex, pi, amp, cursor, opencode, gemini, grok, hermes-agent, copilot, codebuddy, factory, qoder`（`FeedCoordinator.swift:1998`；`WorkstreamSource.swift:6-20`） | 未读 | 吻合（未用） |
| `kind` | 字符串 rawValue（见 §4）（`FeedCoordinator.swift:1999`） | 白名单三种 | 吻合 |
| `created_at` | ISO 8601 字符串；`ISO8601DateFormatter()` 默认格式 = UTC `Z`、秒精度、无小数秒（`FeedCoordinator.swift:1994,2000`）。官方 iOS 客户端另容忍小数秒/epoch 秒（`MobileAgentFeedListResponse.swift:265-289`） | `created_at` 原样字符串（`CmuxProtocol.ets:407`） | 吻合 |
| `updated_at` | 同上格式，恒有（`:2001`） | 未读 | 吻合（未用） |
| `status` | `"pending"` / `"resolved"`（+`decision`、`resolved_at`）/ `"expired"`（+`resolved_at`）/ `"telemetry"`（`:2005-2017`）。待审项恒为 `"pending"` | 读入 `status`，不按它过滤（靠 kind 白名单 + `pending_only:true`） | 吻合 |
| `cwd` | 可选字符串（`:2003`） | 未读 | 吻合（未用） |
| `title` | 可选字符串；缺省标题=工具名（工具类事件）或 provider 派生（`WorkstreamStore.swift:453-458`；`FeedCoordinator.swift:2004`）。**不是** permissionRequest 专用字段，任何 kind 都可能有 | 读入 `title` | 吻合 |
| `workspace_id` / `surface_id` | 仅当 `FeedJumpResolver.resolve(workstreamId)` 命中时成对出现（`MobileFeed.swift:150-159`） | 读入，缺省 `''` | 吻合 |
| `workspace_title` / `surface_title` | 命中且 UUID 可解析时才有，各限 512 字节（`MobileFeed.swift:160-175`） | 读入，缺省 `''` | 吻合 |
| `context` | 可选对象 `{last_user_message, assistant_preamble, plan_summary, tool_summary, permission_mode}`，各限 2048/512 字节（`MobileFeed.swift:178-208`） | 未读 | 吻合（未用；注意 `context.plan_summary` 与 exitPlan 的顶层 `plan_summary` 是两个字段） |
| `reply_text` / `replied_at` | 该事件已有终端回复时才有；`replied_at` 是 ISO8601（`MobileFeed.swift:131-137`） | 未读 | 吻合（未用） |
| `full_text_preview` / `full_text_truncated` | 恒有，≤8000 UTF-8 字节 / bool（`MobileFeed.swift:211-214`） | 未读 | 吻合（未用） |

## 3. 三种可操作 kind 的 payload 字段

### `permissionRequest`（`FeedCoordinator.swift:2019-2029`）

| 字段 | 真实形状 | 我们读取 | 判定 |
| --- | --- | --- | --- |
| `request_id` | 字符串，恒有；hook 未带时回退为 `session_id`（`WorkstreamStore.swift:384`） | `request_id` | 吻合 |
| `tool_name` | 字符串，恒有；缺省 `"unknown"`（`WorkstreamStore.swift:385`） | `tool_name` | 吻合 |
| `tool_input` | **恒为 JSON 字符串**（不是对象）：hook 帧里 `tool_input` 可为任意 JSON 形状，进条目前统一转成 JSON 文本（`WorkstreamEvent.swift:137-144`），编码时走 `assignLimitedText(toolInputJSON…)`（`FeedCoordinator.swift:2028`）；超 8000 **字符**截断加 `"..."` 并置 `tool_input_truncated:true`（`:1952-1969`）。可选伴随 `tool_input_capabilities`（仅 codex，`:2022-2027`）和 `pattern`（`:2029`；hook 路径恒传 nil，`WorkstreamStore.swift:387`） | `toolInputText()`：字符串原样、对象则 `JSON.stringify`（`CmuxProtocol.ets:363-376`、`proto.js:992-1005`） | 吻合（字符串路径命中；但**注释错了**，见 M1） |
| `title` | 见 §2，通常即工具名 | 读入 | 吻合 |

### `question`（`FeedCoordinator.swift:2037-2053`，`questionDict :1971-1991`；解析 `WorkstreamQuestionPrompt+Parsing.swift:8-51`）

| 字段 | 真实形状 | 我们读取 | 判定 |
| --- | --- | --- | --- |
| `request_id` | 字符串，恒有（回退 `session_id`，`WorkstreamStore.swift:395`） | `request_id` | 吻合 |
| `questions[]` | 数组，每项 `{id: string（缺省 "q<i>"/"q0"）, multi_select: bool（缺省 false）, header: string?（≤2000 字符，可来自 `header`/`title`）, prompt: string（≤8000 字符，可来自 `question`/`prompt`）, options: [{id: string（缺省 "opt<i>"）, label: string（≤2000 字符，可来自 `label`/`title`）, description: string?（≤2000 字符，可来自 `description`/`detail`）}]}` | `decodeQuestions` 逐字段读，缺省 `''`/`false`（`CmuxProtocol.ets:339-361`、`proto.js:980-990`） | 吻合 |
| `question_prompt` / `question_multi_select` / `question_options` | **仅第一题**的拍平副本，存在条件是 `questions` 非空（`FeedCoordinator.swift:2040-2052`） | 读前两个；`question_options` 未读（`questions[].options` 已含同数据） | 吻合（`question_options` 冗余未用） |

### `exitPlan`（`FeedCoordinator.swift:2030-2036`；移动端替换 `MobileFeed.swift:142-148`）

| 字段 | 真实形状 | 我们读取 | 判定 |
| --- | --- | --- | --- |
| `request_id` | 字符串，恒有 | `request_id` | 吻合 |
| `plan` | 恒有。基础编码=hook 的 tool_input JSON 原文（≤8000 字符 + `plan_truncated`）；**移动端行会把 `plan` 替换为解析后的计划正文**（若原文是含 `"plan"` 键的 JSON 对象则取该字符串，否则原文），限 8000 UTF-8 字节，并删掉 `plan_truncated`（`MobileFeed.swift:142-148`；`WorkstreamContext.swift:104-132`） | **未读 `plan`**（UI 只显示 `plan_summary`，`FeedItemCard.ets:261-262`） | 吻合（字段存在但我们未用，见 G1） |
| `plan_summary` | 原始 plan 文本按行拆分、去空白后的**第一个非空行**，无长度限制（`FeedCoordinator.swift:2033-2035`） | `plan_summary` | 吻合 |
| `default_mode` | `WorkstreamExitPlanMode` rawValue：`ultraplan` / `bypassPermissions` / `autoAccept` / `manual` / `deny`（`WorkstreamPayload.swift:14-20`）。**当前 hook 摄入路径恒建 `manual`**（`WorkstreamStore.swift:399-407`）；其余值见于回复/决策方向 | `default_mode` 原样透传 | 吻合（别假设恒为 manual） |

## 4. `kind` 全集

`WorkstreamKind` rawValue（`WorkstreamKind.swift:6-30`）：

- 可操作（App 需处理，camelCase 拼写正确）：`permissionRequest`、`exitPlan`、`question`。
- 遥测（存储但默认隐藏；`pending_only:true` 下因 `status=="telemetry"` 全部被滤掉）：`toolUse`、`toolResult`、`userPrompt`、`assistantMessage`、`sessionStart`、`sessionEnd`、`stop`、`todos`。
- 但 `pending_only:false`（或缺省）时，移动端行会包含部分遥测：`assistantMessage`、`stop`、`todos`、**仅出错的 `toolResult`**（`MobileFeed.swift:79-93`）。我们的 kind 白名单会把这些丢掉——行为正确。

## 5. 回复方法（附带核对）

- 参数与 cmux 自带 TUI 完全一致：`feed.permission.reply {request_id, mode}`、`feed.question.reply {request_id, selections}`、`feed.exit_plan.reply {request_id, mode, feedback?}`（`Resources/feed-tui/index.ts:622-658`）；我们 `CmuxApi.ets:141-156` 同形。
- `mode` 合法值：权限 `once|always|all|bypass|deny`（`WorkstreamPayload.swift:5-11`）；退出计划同 `default_mode` 五值。
- **回复结果**：`FeedSocketEncoding.payload(for:)` = `{"status": "acknowledged"|"resolved"|"timed_out"|"not_found"|"unavailable", "item_id"?, "decision"?}`，`decision` = `{"kind":"permission","mode"}` / `{"kind":"exit_plan","mode","feedback"?}` / `{"kind":"question","selections"}`（`FeedCoordinator.swift:1913-1950`）。**不是** `{"delivered":true}`（见 M4）。我们两端都只看 ok/error、不读 payload，无功能影响。

## 6. 不一致（Mismatches）

解码功能层面：**无**。以下为注释/文档/fake 与真实形状的不符：

- **M1（注释/文档错，代码无害）**"`tool_input` 可能是对象或字符串"——真实 `feed.list` 恒为 JSON 字符串。`entry/src/main/ets/model/CmuxProtocol.ets:363`、`gateway/internal/web/static/proto.js:992`、`docs/protocol.md:113`。
- **M2（文档/fake 缺字段）**信封是 `{"revision": Int, "items": […]}`；`docs/protocol.md:109` 写成 `{"items":[…]}`，两端解码器忽略 `revision`（可接受：我们每次全量轮询），`demo.go` 的 `feedList()`（`gateway/internal/cmuxtest/demo.go:304-312`）也不发 `revision`。
- **M3（fake 未镜像真实形状）**`demo.go:129-157` 的条目缺真实恒有字段：`workstream_id`、`source`、`updated_at`、`event_id`；`id` 不是 UUID；exitPlan 条目**完全没有 `plan`**（真实行恒有，≤8000 字节计划正文）；question 条目缺拍平的 `question_options`；permissionRequest 的 `tool_input` 是裸命令字符串（真实是工具输入的 JSON 文本，如 `{"command":"…"}`）；`feedList()` 忽略 `pending_only`（现因 fake 只存 pending 项而行为等价）。
- **M4（文档/fake 回复形状错）**`demo.go:335` 与 `docs/protocol.md:117` 说回复成功返回 `{"delivered":true}`；真实是 `{"status":…, "item_id"?, "decision"?}`（§5）。
- **M5（producer 现状备注，非错）**`default_mode` 摄入路径当前恒为 `manual`；五值枚举仍合法，解码/界面不得假设只有 manual。

解码器未读的真实字段（能力缺口，非 bug）：`plan`（完整计划正文，UI 现只显示 `plan_summary`）、`revision`、`workstream_id`/`source`（来源与路由）、`event_id`、`context{…}`、`full_text_preview`、`tool_input_capabilities`、`pattern`。

## 7. 待解问题（Open questions）

- `feed.list` 方法名到 `v2MobileFeedList` 的分发表不在单个明显文件里（GitHub code search 索引不全，仅命中定义文件）；方法名由处理器默认 `responseID`（`MobileFeed.swift:57`）与能力清单（`Sources/TerminalController+Capabilities.swift:287-292`）确证。
- `pattern` 与 `tool_input_capabilities` 在真实 Mac 上是否出现未能实测（编码器支持；hook 摄入路径分别传 nil / 仅 codex）。
- `created_at` 是否可能带小数秒：本 tag 编码器不会（默认 formatter），但官方 iOS 解码器专门容忍小数秒/epoch 秒，提示其它 host 构建可能变体；我们把 `created_at` 当不透明字符串，不受影响。
