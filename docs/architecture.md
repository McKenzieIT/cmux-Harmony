# 架构

## 组成

```
手机                                      局域网               Mac
┌──────────────────────────┐  WebSocket + 令牌  ┌──────────────────────┐  Unix socket   ┌──────────────┐
│ 网页版（任意手机浏览器）   │ ─────────────────► │ cmux-harmony-gateway │ ─────────────► │     cmux     │
│ 鸿蒙原生 App（ArkTS）     │ ◄───────────────── │ Go，单文件           │ ◄───────────── │ 本地控制接口  │
│                          │  http:// 网页      │ gateway/             │  JSON 行协议   │ ~/.local/state/cmux/cmux.sock
└──────────────────────────┘                    └──────────────────────┘                 └──────────────┘
```

| 部分 | 位置 | 职责 |
| --- | --- | --- |
| 网页版 | `gateway/internal/web/static/`（编译进网关） | 任意手机浏览器里的界面、配对、轮询与渲染 |
| 鸿蒙 App | 仓库根目录（`entry/`） | 原生界面、配对、轮询与渲染 |
| 网关 | `gateway/` | 托管网页版，并把 cmux 的本地接口转发到局域网 |
| 文档 | `docs/` | 架构、cmux 接口说明 |

仓库根目录就是 DevEco 工程；`gateway/` 是独立的 Go module，DevEco 会忽略它。

两种客户端功能相同、设计一致：都轮询同样的方法、用同样的字符宽度规则画网格、用同样的方式回答审批。网页版零安装，适合先用起来，也是在 Mac 以外验证网关和协议的手段；原生 App 体验更接近系统应用。

## 为什么要有网关

cmux 对外只有两种接口：

1. **官方移动通道**（iOS 版使用）：QUIC（Iroh），要求手机和 Mac 登录同一个 cmux 账号，配对凭证由 cmux 云端签发，默认经过 cmux 的中继服务器。鸿蒙上没有 Iroh 实现，而且离不开 cmux 云服务。
2. **本地控制接口**：Mac 本机的 Unix socket，`cmux` 命令行就是它的客户端。移动端用到的方法在这里同样可用，但它只接受本机进程。

所以手机必须经由 Mac 上的一个程序。网关只做转发，不修改 cmux，也不依赖 cmux 的云端。现有第三方客户端（cmux-pocket、Telecmux）走的是同一条路。

网关同时托管网页版：`GET /` 返回内嵌的静态页面，配对二维码就是这个页面的地址（`http://<mac>:9477/#v=1&t=<令牌>&n=<名字>`）。令牌放在 URL 的片段部分，浏览器请求页面时不会把它发给服务器；页面读到后存进 `localStorage`，并把它从地址栏里去掉。

网关与 cmux 之间保持两条连接：一条发请求（多台手机的请求按 id 复用），一条订阅 `events.stream`（它会独占连接）。两条都会在断开后自动重连，事件流从上次看到的 `seq` 续订。每次连上网关会调用 `mobile.host.status`，据此判断 cmux 的 socket 模式——如果是默认的 "cmux processes only"，cmux 会拒绝连接，网关会把原因和修改方法写进日志和发给手机的通知帧。

## 手机与网关之间的协议

文本帧，一帧一个 JSON 对象，详见 [gateway/README.md](../gateway/README.md)。

- 请求原样转发给 cmux，响应把 id 换回手机自己的 id。
- 网关自己的帧带 `type: "gateway"`：连接后的第一帧是 `hello`（含版本和 cmux 状态），之后 cmux 状态变化时发 `upstream_state`。
- `events.stream` 的每一行原样转发（`type: "event"` / `"ack"` / 心跳）。
- cmux 断开期间到达的请求立即返回 `gateway_upstream_down`，不会挂起。

鉴权：原生 App 用 `Authorization: Bearer <256 位随机令牌>` 请求头；浏览器的 WebSocket 不能带请求头，所以网页版把令牌放在 socket 地址的 `?token=` 查询参数里。两种方式等价。第一版局域网内是明文 `ws://`，详见 README 的安全说明。

## 网页版

一个静态单页应用，不需要构建步骤，文件直接编译进网关：

```
gateway/internal/web/static
├── index.html   页面结构
├── style.css    移动端优先的样式，跟随系统深浅色
├── proto.js     不依赖 DOM 的逻辑：字符宽度（表由原生 App 的 CharWidth.ets 生成）、字符分组、
│                网格模型、协议解码、配对链接解析、轮询器
└── app.js       界面与交互：连接与重连、各页面、画布绘制、输入
```

`proto.js` 的单元测试在 `js_tests/`，`go test` 会在装有 Node 的机器上自动运行它们。可以用 `go test -count=1 -tags manual -run TestManualServe ./internal/relay` 起一个带演示数据的网关（模拟 cmux、每秒变化的终端画面、一个 153×52 的中文长行终端、一个周期性"未就绪"的终端、待审批项、11 个工作区分成 3 个分组外加一个空分组——置顶的组、与组同名的锚点和一个同名的成员、折叠的组、一个置顶的未分组工作区；`-count=1` 不能省，否则 Go 会复用缓存的结果而不启动），在浏览器里手动验证。模拟器要用宿主机的局域网 IP 连接：`CMUX_DEMO_LISTEN=0.0.0.0:9477`。

## App 的分层

```
entry/src/main/ets
├── common/     日志、JSON 读取助手、资源字符串、运行时入口
├── model/      cmux 数据的类型与解码器（CmuxProtocol.ets）；工作区列表的分段投影（WorkspaceSections.ets）
├── core/
│   ├── cmux/        CmuxConnection（WebSocket、请求复用、重连）、CmuxApi（方法封装）
│   ├── pairing/     配对链接解析、令牌与地址存储
│   ├── terminal/    CharWidth（字符占几格）、Cluster（字符分组定位）、GridModel（网格状态）、DisplayStore（字号等显示设置）
│   ├── GroupCollapseStore.ets   分组的本机折叠表（Preferences）
│   └── Poller.ets   自适应间隔的轮询器
├── store/      AppStore：唯一的状态中心（@ObservedV2）
├── component/  工作区行、分组头、审批卡片
└── view/       配对页、工作区列表、终端页、审批页
```

- **界面**：ArkUI，状态管理 V2（`@ObservedV2` / `@Trace` / `@ComponentV2` / `@Local` / `@Param` / `@Event`），`Navigation` + `NavPathStack` 路由。
- **配对**：扫码（Scan Kit 系统扫码界面）得到 `cmux-harmony://pair?...` 链接，或手动输入。地址存 Preferences，令牌存 Asset Store（系统加密）。同一个链接也可以直接打开 App（`module.json5` 里注册了 `cmux-harmony` scheme）。
- **纯逻辑与系统库分离**：`Json`、`CmuxProtocol`、`WorkspaceSections`、`CharWidth`、`Cluster`、`GridModel`、`PairingLink`、`Poller` 不 import 任何 `@kit.*`，所以能用 hypium 本地单元测试覆盖（`entry/src/test`）。

## 刷新策略

cmux 的本地接口不推送终端内容，也不推送新的待审批项，所以 App 采用"轮询 + 事件触发"：

| 数据 | 方式 | 间隔 |
| --- | --- | --- |
| 终端画面 | `mobile.terminal.replay` 轮询当前打开的终端，**带 `max_scrollback_rows: 0`** | 有变化 0.35 s，连续无变化逐步放慢到 2.5 s；发送输入后立即刷新 |
| 审批列表 | `feed.list {pending_only:true}` | 1.5 s；收到 `feed` / `agent` / `notification` 类事件立即刷新 |
| 工作区列表 | `mobile.workspace.list` | 10 s；收到任何非 `mobile` 类事件立即刷新 |

在真机上对着模拟 cmux 实测（2026-12-29，从网关的请求日志读取）：打开终端页后约 0.1 s 发出第一次拉取；画面每秒变化时约每秒 2 次；画面静止时间隔精确为 2.50 s；终端未就绪时 1.5 s 重试；发送输入后 3 ms 内拉取；离开终端页或进后台后不再请求；连接建立时只刷新一次（工作区列表 +5 ms、审批 +9 ms），之后 1.5 s / 10 s。

每次拉取在 Mac 主线程上是同步的网格捕获。对着真实 cmux 实测（2026-12-29）：不带行数限制时回答里带回滚历史（省略参数时默认 4000 行；1.2–2.4 MB，Mac 主线程 106–222 ms，往返 0.4–1.2 s）；带 `max_scrollback_rows: 0` 只有屏幕内容（8–48 KB，Mac 侧 6 ms，往返 9–23 ms）。客户端不绘制回滚历史，所以一律带 0，并且只拉当前可见的终端、不并发拉多个。以后做"回看历史"时按需带 `anchor: "screen"` + 行数再拉一次即可，纯只读（见 protocol.md）；不走 `mobile.terminal.scroll`，那会滚动 Mac 上的真实视口。

"画面没变"靠比较内容：真实 cmux 的 `render_revision` 每次抓取都加一（它是抓取计数器，不是内容版本），所以 `GridModel` 用帧内容的签名（尺寸、光标、样式、全部 span）判断 `Unchanged`，轮询才会按设计放慢。

终端暂时没有活动 surface 时（`terminals[].is_ready: false`，例如工作区正在恢复），replay 返回 `ok` 但没有 `render_grid`；终端页显示"尚未就绪"并在 1.5 s 后重试，不当错误处理。

## 工作区列表

列表照 Mac 侧栏分组显示：

- 每个**分组**一个**分组头**，代表该分组的**锚点工作区**。锚点不单独成行——分组头就是它那一行：点组名打开锚点的终端（没有终端时与行一样提示），点箭头折叠。
- 其余成员行缩进在分组头下。**未分组工作区**没有分组头，按 Mac 侧栏的位置穿插在各分组之间。空分组（`is_empty: true`）不显示。
- 顺序完全跟 Mac：分组、组内、未分组行都用 `mobile.workspace.list` 里 `workspaces[]` 的顺序，两端都不再本地重排"置顶优先"（Mac 侧栏本来就把置顶的组和置顶的未分组行放在前面）。组的 pin 标在分组头上，行上的"置顶"标签只给工作区自身的 `is_pinned`。
- 分组头显示：折叠箭头、组名（锚点是 Mac 当前选中的工作区就加粗）、组的 pin、未读徽标（展开 = 锚点自己的，折叠 = 整组之和）、锚点的预览与时间。
- 列表里出现同名的工作区（标题，没标题时按目录）时，这些行的标题下显示目录末段；分组头的组名也参与同名计数。

**本机折叠。** 折叠是这台手机自己的状态：按分组 id 记（原生 App 存 Preferences，网页版存 localStorage），第一次见到某个分组时用 Mac 的 `is_collapsed` 当初值，之后本机说了算，**不回写 Mac**；只读配对下也能折叠；取消配对时清空。

这些规则是纯函数 `projectWorkspaceSections(workspaces, groups, collapsed)`（`model/WorkspaceSections.ets`，`proto.js` 里有一份镜像）：输入解码后的列表和本机折叠表，输出要显示的行——分组头（带锚点工作区）或工作区行（带所属分组、是否显示目录）。两端的界面只负责把它画出来。单元测试覆盖锚点不在首位、空分组、未分组穿插、置顶、折叠、同名、`group_id` 指向不存在的分组等情况；`tools/run-native-tests.js --capture` 把同一批帧过两端的投影并比较。

## 多终端工作区

一个工作区可以有多个终端（Mac 上分屏）。终端页工具栏的「终端」按钮（网页版相同）常驻，点开是一个菜单，形状照官方 iOS 版的 `TerminalPickerMenu`：「终端」段每个终端一行、**当前那个带 ✓**，之后是「新建终端」与「以文本查看」。切换只是手机换一个 `surface_id` 去 replay、发输入、回复审批，**不动 Mac**——Mac 上聚焦的终端不变；打开工作区时优先显示上次在这台手机看的终端，其次是 Mac 上聚焦的那个；从审批卡进入打开的是该卡所属的终端。终端名就是 Mac 发来的 `title`，没标题的显示「终端」（官方版不做别的回退）。

- **新建终端** = `surface.split {workspace_id, direction: "right", focus: false}`：把该工作区在 Mac 上聚焦的终端向右分屏，返回里带新终端的 `surface_id`，手机随即切到它；`focus: false` 让 Mac 自己的选中不变。
- **以文本查看** = `surface.read_text {surface_id}`：把终端当前画面当纯文本读回来，在可长按选择的文本层里展示，带「全部复制」——画布上的字选不了，这是手机上从终端复制内容的路。它是只读的，只读配对也能用；cmux 对它限流（突发 9 次、之后每 100 ms 一次），一次性读取不受影响。官方版是从手机本地的 libghostty 表面读（含回滚历史），我们只有屏幕内容。
- **Mac 表面**：工作区里不是终端的表面（`surfaces[].kind` 不是 `terminal`：浏览器面板、待办清单、文件预览…）手机画不出来，菜单里单列一段（照 iOS 在 Mac 不支持浏览器流时的做法——那种情况下它也把这些表面列成行）。选一个就把终端区换成一张卡片：它是什么、叫什么，带「返回终端」，以及「在 Mac 上打开」= `surface.focus {workspace_id, surface_id}`（能力 `surface.focus.v1`，只读配对没有）：Mac 选中该工作区并把这个表面调到前面。看卡片时终端的选择不变，返回键或「返回终端」都回到原来的终端；表面从列表里消失时自动回终端。

## 键位栏

终端下方的键位栏补上软键盘打不出的键，键位和每个键发出的字节都照官方 iOS 版的键盘附属栏（cmux v0.65.2.2 `TerminalInputAccessoryAction.output`、`TerminalKeyEncoder`）。定义与修饰键逻辑是两端各一份的纯逻辑（原生 `core/terminal/KeyBar.ets`，`proto.js` 里有一份镜像），视图只负责画出来。

- **键**：四个修饰键 ⌃ ⌥ ⌘ ⇧、粘贴（读系统剪贴板，不带换行）、Tab、Esc、⏎、^C、^D、清屏（^L）、方向键、Home / End / PgUp / PgDn（`ESC[H` / `ESC[F` / `ESC[5~` / `ESC[6~`）、^Z、`~ | $ / @`、Del。
- **粘滞修饰键**（和 iOS 的 `TerminalInputModifierState` 同一套规则）：同一时间只有一个生效；点一下 = 只给下一个键用；0.4 秒内再点一下 = 粘住，之后的每个键都带着它；点一下粘住的键 = 全部取消。修饰键高亮，粘住时填满。
- **修饰键 + 键**：⌃+字母 = 该字母的控制字节（⌃C 是 `0x03`，另有 ⌃空格 / ⌃2 → NUL、⌃? → DEL 等别名）；⌥+键 = `ESC` 前缀，所以 ⌥← / ⌥→ 是按词移动（`ESC b` / `ESC f`），⌥⌫ 是按词删除；⌘+字母 = Mac 终端的 readline 快捷键（⌘A 行首、⌘E 行尾、⌘K 删到行尾、⌘U 删到行首、⌘W 删前一个词）；⇧ 只改变 Tab（`ESC[Z`）。没有编码的组合（比如 ⌃+方向键）发普通的键。在输入框里打单个字符也会带上修饰键，多个字符则按原样粘贴。
- **可配置**：终端菜单里的「键位设置」列出每个键，可开关、用 ‹ › 调顺序、恢复默认，改动立即生效并保留（原生 Preferences、网页 localStorage）。布局按键的 id 存，新版本加的键排在末尾，旧布局照样可用。

## 只读配对

两种客户端都可以把配对设为**只读**（配对页的开关，或配对链接里的 `ro=1`，或点首页头部的"只读 / 可操作"徽标切换）。只读连接只看不改 Mac 上的任何东西：打开工作区不调用 `workspace.select`，没有按键栏和输入框，审批按钮禁用，没有工作区菜单和新建按钮，终端菜单里没有「新建终端」，"按手机宽度"（会上报视口、让 cmux 重排终端）不可用。这不只是界面门控：连接层按白名单放行（`gateway.*`、`mobile.host.status`、`mobile.workspace.list`、`feed.list`、`surface.read_text`、不带 `client_id` 的 `mobile.terminal.replay`），其余请求在手机上就以 `read_only` 错误拒绝，不会发给网关。适合有人在 Mac 前工作时从手机看进度，也是对着真实 Mac 做验证时该用的模式。选择随配对保存。

## 对着真实的 cmux 核对

`tools/live-probe.js` 是一个只读探针（Node，零依赖）：像手机一样连上网关，只发白名单里的只读方法，把每个应答过一遍网页版的真实解码器并报告不匹配之处（字段类型、span 越界、时间戳单位、能力、回滚限额的差别）。`--capture FILE` 把原始帧存下来，`node tools/run-native-tests.js --capture FILE` 再用 DevEco 的编译器转译原生 App 的 ArkTS 解码器过同一批帧，检查两端一致；`--scrollback N` 另抓一帧屏幕上方最新 N 行的回看帧（纯只读）一并存进去，两端解码器因此也见过真实的 `scrollback_spans`。用法见 [protocol.md 第 6 节](protocol.md)。2026-12-29 第一次对着真实 Mac 跑，抓出并修掉了四个模拟 cmux 看不出来的问题（见下文"真实 cmux 上发现的问题"）。

## 终端渲染

cmux 返回的是**已渲染的字符网格**（`row_spans`：放在行列位置上的带样式文本），不是原始字节流。因此 App 不需要终端模拟器：

1. `layoutSpan` 把每段文本切成字符簇（组合字符、变体选择符、零宽连接符归入前一个字符）。
2. `charWidth` 给出每个字符占 1 格还是 2 格（中日韩、emoji 为 2）。
3. 每个字符簇画在自己的起始列上，用 `maxWidth` 限制在它占的格子内，所以对齐不依赖字体是否等宽。

终端默认"适应宽度"（整行可见）。Mac 上的终端通常有 100 列以上，手机上整行可见时每格不到 5 像素，字小到看不清，所以这种情况下自动改用固定字号并左右滑动查看；"适应宽度"开关仍然可以手动打开。原生 App 可以双指缩放或用 A−/A+ 调整字号。

**按手机宽度显示。** 缩放只能二选一：要么整行可见但字小，要么字大但要左右滑。cmux 的"共享尺寸"（能力 `terminal.shared_sizing.v1`）提供了第三条路：客户端在每次 `mobile.terminal.replay` 里附带自己的网格尺寸（`client_id`、`viewport_columns`、`viewport_rows`），cmux 就把这个终端按该尺寸重新排版，PTY 也随之改变大小，文字重新换行。客户端上报的尺寸是"按当前字号填满可用区域"的网格（`phoneGrid`，限制在 20–300 列 × 5–120 行），并始终用同一字号绘制，所以画布恰好等于屏幕宽度；字号变大，列数变少，整行始终可见。

上报随每次轮询携带，cmux 在停止收到上报约 5 秒后恢复原来的排版，所以退出终端页、断开连接甚至客户端崩溃，Mac 上的终端都会自己恢复。代价是：手机在看某个终端的时候，Mac 上这个终端也会变成手机的宽度（cmux 会在窗口里用边框标出）。

## 生命周期

- 进入后台：断开 WebSocket、停止轮询（省电；后台通知未实现）。网页版在页面不可见时做同样的事。
- 回到前台：有配对就重连，连上后全量刷新。
- WebSocket 断开：指数退避重连（1 s 起，最长 15 s），只在"应该连接"时进行。

## 安全模型

| 环节 | 现状 | 说明 |
| --- | --- | --- |
| 手机 ↔ 网关 | 明文 `ws://` + 令牌 | 同一局域网上的其他人**能看到**终端内容和令牌。只适合可信的家庭网络 |
| 网关 ↔ cmux | 本机 Unix socket | 由 cmux 的 socket 模式控制 |
| 令牌存储 | Asset Store | 系统加密，首次解锁后可读 |

计划中的加固：网关自签证书 + 扫码时固定指纹的 `wss://`（需要先在真机上验证鸿蒙 WebSocket 客户端对自签证书的支持）。

## 路线图

"已验证"：网页版指在桌面 Chromium 浏览器里按手机尺寸、对着模拟 cmux 逐项操作过；原生 App 指在 HarmonyOS 7.0 模拟器上对着同一个模拟 cmux 逐项操作过（2026-12-29，含阶段 3 的工作区管理；分组显示的工作区列表 2026-12-30 也在模拟器上逐项验过：展开与折叠、杀掉重启后本机折叠保留、点组名打开锚点、只读下可折叠、深色模式；英文系统下各页面同日逐页截图验过，界面文案无中文残留）。**真实 cmux**：2026-12-29 用只读探针从局域网连上 Mac 的网关，核对了两端解码器（工作区列表、分组、终端网格、审批、事件），真实数据上的四个问题已修；写操作（输入、审批回复、工作区管理）还没有对着真实 cmux 做过——需要用户同意在 Mac 上动工作区。

| 阶段 | 内容 | 状态 |
| --- | --- | --- |
| 0 | 工程骨架、网关、扫码配对、显示 Mac 信息 | 网页版已验证；原生 App 已在模拟器上验证 |
| 1 | 工作区列表、终端网格渲染、按手机宽度显示 | 网页版已验证；原生 App 已在模拟器上验证 |
| 2 | 审批（权限、提问、退出计划）、终端输入与回复 | 网页版已验证；原生 App 已在模拟器上验证 |
| 3 | 工作区切换、新建、关闭、重命名、置顶 | 网页版已验证；原生 App 已在模拟器上验证 |
| 4 | 待办清单、通知列表 | 计划 |
| — | `wss://` 加固、mDNS 自动发现网关、后台通知（受鸿蒙限制） | 计划 |
| — | cmux 2.0（cmux-next）适配层 | 计划，2.0 使用不同的接口 |

本地接口不提供、暂不支持：对话历史、变更摘要 / diff、附件上传、终端关闭 / 重命名。

## 原生 App 的自动化

不需要打开 DevEco Studio。装好它并设置 `DEVECO_CLI_STUDIO_PATH` 后：

| 命令 | 做什么 |
| --- | --- |
| `scripts/ci.sh` | 网关测试、原生 App 编译、59 个单元测试、签名安装包 |
| `scripts/ci.sh device` | 以上，再装到连着的手机上，启动、截图、抓日志 |
| `scripts/ci.sh emulator` | 以上，在鸿蒙 7.0 模拟器上 |
| `scripts/test.sh` | 只编译并跑单元测试 |

单元测试分两步：hvigor 的 `UnitTestBuild` 任务用 ArkTS 编译器编译整个工程和测试（所以界面文件也被检查）；然后 `tools/run-native-tests.js` 用 DevEco 自带的 TypeScript 把 `.ets` 源码转译后在 Node 里执行测试。只有两处需要人：华为账号登录（签名）和华为模拟器许可协议。

**签名只生成一次。** `devecocli signature generate` 每运行一次都生成一套新证书，而 App 的身份跟着证书走：保存配对令牌的关键资产库（Asset Store）只认一个身份，每重新签一次，已配对的手机就得重新配对。所以 `scripts/build.sh` 只在 `.sign/`（不进仓库）里没有签名块时才生成，之后每次构建都用 `tools/signing-block.js` 把它注入 `build-profile.json5`，构建完再恢复提交的版本。

**在模拟器上第一次运行时发现并修掉的问题**（单元测试跑在 Node 里，没有 ArkUI 运行时，这些都拦不住）：

- `@ObservedV2` 类的单例不能写成类内的 `static instance = new AppStore()`：那是在类还没定义完、装饰器还没生效时创建的，`@Trace` 属性永远不会通知界面（配对成功了界面也不切换）。要在类定义之后再 `new`。
- Canvas 的 `font` 里写的 `13px` 是物理像素，而绘制坐标是 vp：字号要先乘屏幕密度，否则字只有三分之一大。画布自身的 `measureText` 在画布还没绑定时量不出有效值（宽度会被钳到下限），字宽改用 `UIContext.getMeasureUtils().measureText`（返回物理像素）来量。
- 终端页刚创建时视口尺寸还没量出来（占位值）：这时既不能排版，也不能把尺寸上报给 cmux，否则会按猜的尺寸排一次版、让 cmux 把终端重排一次再改回来，在有的设备上画布还会被容器拉伸变形。现在是在 `onAreaChange` 给出尺寸之后才发第一次请求；画布按最终尺寸创建；节点尺寸和预期不符时会写一条告警日志。
- 软键盘默认把整个页面向上推，标题栏会压在终端上；用 `KeyboardAvoidMode.RESIZE`（从 `@kit.ArkUI` 导入的那个枚举）改成压缩布局，并在视口变矮时保持停在终端底部。
- Button 默认左右各 16vp 内边距，36vp 宽的按钮放不下"A−"两个字符；工具栏一行放不下五个控件，要用可换行的 `Flex`。
- 模拟器里的系统输入法第一次使用要先选模式（"基本模式"不收集个人数据）；`devecocli ui text` 遇到空格会被拆成多个参数，要用 `hdc shell uitest uiInput text` 直接输入；模拟器访问宿主机用宿主机的局域网 IP。
- `ForEach` 的键值相同的行不会因数据源刷新而重渲染（V2 也是如此）：全量轮询拿到的新列表刷新了状态，行却停留在旧内容——置顶标签不出现、"几分钟前"冻结。键值要把行里展示的每个可变字段都编进去（工作区行的键是 id 加上选中、置顶、未读、时间、标题、预览、目录提示；分组头的键是分组 id 加上折叠状态、徽标、pin 和锚点的选中、预览、时间——见 `HomeView.sectionKey`）。列表里嵌套的可点击元素（工作区行的 ⋯、分组头的箭头）靠"子组件手势优先"与整行点击区分，不用冒泡拦截。
- 用 `devecocli run` 装机时，若同时连着真机和模拟器，要设 `CMUX_DEVICE` 指定设备，否则安装对象不明确。配对数据在卸载后清空；重新配对最省事的方式是带链接启动：`hdc shell "aa start -a EntryAbility -b com.mckenzie.cmuxharmony -U 'cmux-harmony://pair?v=1&p=<端口>&t=<令牌>&h=<宿主机IP>'"`（整条命令要加引号，否则 `&` 会被远端 shell 截断）。驱动界面用 `scripts/device.sh find <文字>`（`uitest dumpLayout`）拿控件的物理像素坐标，再 `scripts/device.sh tap x y`；别按截图比例猜（截图是缩放过的），点之前先 `find` 一次确认我们的页面在前台，免得点到别的 App 上。`swipe`、`key` 同理。
- **真机不在本机局域网时**，用 USB 反向端口转发让手机访问本机的模拟 cmux：`hdc -t <序列号> rport tcp:9477 tcp:9477`（手机→主机方向；`fport` 是反过来的），配对链接里 `h=127.0.0.1`。
- 终端页工具栏的开关：ArkUI 里只有 `Toggle` 自己响应点击，旁边的文字不响应。把整行做成点击目标、`Toggle` 设 `HitTestMode.None` 让点击穿透，标签和开关就都能点。
- **状态栏区域的颜色**：它显示的是窗口背景色，所以要随颜色模式变——在 `EntryAbility.onConfigurationUpdate` 里重新套用。取颜色时要用 `getColorSync($r(...).id)`，**不能**传 `$r()` 对象：在 HarmonyOS 7.0 真机上，资源管理器的配置已经是深色（`colorMode` 0），按对象解析却仍返回浅色值。真机上切换深色模式的路径：设置 → 显示和亮度 → 选"深色"卡片（`scripts/device.sh find 显示` / `find 深色`），验证完记得切回。
- 手动启动模拟 cmux 的 `go test` 要带 `-count=1`，否则 Go 复用缓存的结果，根本不会启动。
- **连接失败时 WebSocket 只报 `error`，不一定跟 `close`**（HarmonyOS 7.0 模拟器实测，2026-12-30）：重连只在 `close` 里调度的话，一次失败的连接尝试就把状态机卡在"连接中"，网关恢复后也不会再连——停掉模拟 cmux 再起来，App 等了 6 分钟仍是"连接中"，要切后台/回前台才恢复。现在连接阶段的 `error` 直接结束这次尝试并调度重连；已建立的连接上 `error` 之后 3 s 没等到 `close` 也按断线处理。修后实测：网关停掉 1 s 内显示"未连接，正在重试"，退避重试（1 s 起、最长 15 s），网关恢复后下一次重试即连上（约 5 s）。
- **空剪贴板时 `getPrimaryText()` 返回的不是 `""`**：原生侧日志是 `Get GetPrimaryText failed`，JS 侧拿到的是 undefined。只比较 `=== ''` 会把 undefined 送进发送路径，在 async 函数里抛 TypeError 被吞掉，表现为点"粘贴"没有任何反应、也没有提示。要按类型判断（`typeof primary === 'string'`）。
- **英文系统下逐页验过**（2026-12-30，模拟器）：切系统语言的路径是 设置 → 系统 → 语言和地区 → 添加语言 → 英语 → "更改"，切完 `param get persist.global.language` 应为 `en-Latn-US`；英文下唯一放不下的是首页头部的连接状态（那个位置约 10 个拉丁字符宽），`state_disconnected` 的英文因此用 "Retrying…"。英文下 `uitest` 的 toast 用 `hdc shell snapshot_display` 截（0.4 s，`devecocli ui screenshot` 要 1.7 s，toast 已经没了）。

**真实 cmux 上发现的问题（2026-12-29，第一次连 Mac；模拟 cmux 上都看不出来）**：

- 工作区列表里 `terminals[]` 的 id 字段叫 `id`，不是 `surface_id`（那是 `surfaces[]` 的拼法）。读源码时记错了一次，结果两端都解不出任何终端——所有工作区都打不开。模拟 cmux 曾按错误的形状写，所以测试全绿。现在模拟 cmux 的形状照真实数据逐字段对齐（`surfaces`、`groups`、可空的 `preview`、不带 `host_status`、没有 `mac_app_version`），`tools/live-probe.js` 把"所有工作区都没有终端"判为失败。
- 不带 `max_scrollback_rows` 的 replay 带回滚历史（省略时默认 4000 行）：1.2–2.4 MB、Mac 主线程 100–220 ms 一次，按 0.35 s 轮询会拖慢 Mac。两端现在都发 `max_scrollback_rows: 0`。
- `render_revision` 是抓取计数器，连续两次抓取静止终端也会变；靠它判"没变"永远不成立，轮询永远不会放慢。改成比较帧内容。
- 没有视口时原生 App 曾发 `client_id: ''` 和 0×0；官方客户端是整体省略这些字段（cmux 的约定是 client_id 和尺寸"一起出现或都不出现"）。已对齐。
- `ok` 但没有 `render_grid` 是终端未就绪的瞬态，不是错误；终端页显示"尚未就绪"后重试。
- `scripts/test.sh` 曾用 `|| true` 吞掉 ArkTS 编译失败，Node 运行器的宽松转译照常报"全绿"；现在编译失败会直接退出。
