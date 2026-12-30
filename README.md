# cmux Harmony

[English](README.en.md)

非官方的 **cmux** 移动端，有两种用法：

- **网页版**：Mac 上的网关自带一个网页，任意手机的浏览器扫码就能用，不需要安装任何东西。
- **鸿蒙原生 App**：ArkTS / ArkUI 编写，体验更接近系统应用，需要 HarmonyOS 7.0。

两者功能相同：查看 Mac 上 cmux 的工作区和终端画面、处理 agent 的审批请求、向终端发送输入。

> 本项目与 cmux 的官方团队（Manaflow）无关。协议定义移植自开源的 [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux)。

**当前状态（2026-12-29）**

| 部分 | 状态 |
| --- | --- |
| Mac 端网关（Go） | 自动化测试全部通过；**已连过真实的 cmux**（经局域网用只读探针核对了两端解码器，修掉了四个只在真实 cmux 上出现的问题） |
| 网页版 | 在浏览器里对着模拟 cmux 逐项验证通过：配对（含只读配对）、工作区列表、工作区管理（新建、重命名、置顶、关闭）、终端画面、输入、按键、切换终端、审批、按手机宽度显示、只读模式 |
| 鸿蒙原生 App | 在 HarmonyOS 7.0 模拟器上对着模拟 cmux 逐项验证通过：配对（手动输入、带只读参数的链接、重启后保留）、工作区列表、工作区管理（新建、重命名、置顶、关闭，动作面板按能力显示）、终端画面（打开聚焦的终端）、按键、输入与软键盘、切换终端、审批、按手机宽度显示、只读模式（无输入、审批禁用、无管理入口、点徽标切换）、取消配对、扫码界面；59 个单元测试通过。审批卡片与列表的小交互（提问单选互斥且全部作答才能提交、权限"允许一次"主按钮+溢出菜单、退出计划按默认模式做主按钮+修改意见、行菜单标已读/未读、按分组分段显示与本机折叠、加载态区分空态、重开回到上次看的终端、捏合字号 HUD、键位条粘贴剪贴板）也逐项在模拟器上验证过。在一台 HarmonyOS 7.0 真机（HUAWEI Pura 80 Ultra，经 USB 反向端口转发连本机的模拟 cmux）上逐项验证了：安装与配对（手动输入、只读开关、杀进程后保留）、工作区列表、153 列宽终端（固定字号、左右滑动、按手机宽度重排成 46 列）、未就绪终端的恢复、审批页与动作面板、深色模式的每个页面、进后台断开/回前台恢复、轮询节奏（静止 2.5 s、变化约每秒 2 次、输入后 3 ms） |

对着真实 cmux 验证过的：连接与配对、工作区列表（含分组）、终端网格（大量中文的真实内容）、审批列表、事件流、错误码。**还没验证**：真实 Mac 上的写操作（发送输入、回复审批、新建/关闭/重命名工作区）——它们会改动 Mac 上的工作区，需要你在场，并且只动 cmux-Harmony 工作区和一个临时新建的测试工作区。测试清单在 [docs/real-cmux-test.md](docs/real-cmux-test.md)。

原生 App 从编译到装机是一条命令：`scripts/ci.sh`（见下文"从源码构建"）。它只在一处需要人：华为的模拟器许可协议，以及真机签名用的华为账号登录。

## 工作原理

```
手机                                          局域网                 Mac
┌────────────────────────────┐   WebSocket + 令牌   ┌──────────────────────┐             ┌──────────────┐
│ 任意手机浏览器（网页版）     │ ───────────────────► │ cmux-harmony-gateway │ Unix socket │     cmux     │
│ 或 cmux Harmony 原生 App    │ ◄─────────────────── │  (Go，单文件程序)     │ ◄─────────► │ 本地控制接口  │
└────────────────────────────┘                      └──────────────────────┘             └──────────────┘
```

cmux 的 iOS 版通过 cmux 账号、云端配对凭证和中继服务器连接；而 cmux 对本机开放的本地控制接口不允许其它设备访问。所以在 Mac 上运行一个很小的网关程序，把本地接口转发到局域网。它不修改 cmux，也不依赖 cmux 的云端。详见 [docs/architecture.md](docs/architecture.md)。

## 功能

**第一版（网页版已在浏览器里验证，原生 App 已在鸿蒙 7.0 模拟器和一台真机上验证；只读链路已对着真实的 cmux 验证）**

- 扫码配对，或手动输入令牌
- **只读连接**：只看不改 Mac 上的任何东西——不切换工作区、不发送输入、不处理审批，连接层直接拒绝这类请求。适合有人在 Mac 前工作时从手机看进度
- 工作区列表：照 Mac 侧栏分组显示（分组头代表锚点工作区，成员行缩进其下，未分组工作区穿插其间，顺序跟 Mac），本机折叠；标题、未读数（折叠时整组之和）、置顶、最近活动时间、预览；同名工作区显示目录
- 工作区管理：新建、重命名、置顶、关闭（入口按 cmux 的能力显示，与官方 iOS 版判定一致）
- 终端画面：按 cmux 返回的字符网格渲染，支持中文和 emoji，缩放，切换终端；打开工作区时优先显示 Mac 上聚焦的那个终端
- "按手机宽度"：让 cmux 把终端按手机的宽度重新排版，整行可见、字也够大
- 向终端发送文字（粘贴并提交）、Esc / Ctrl-C / Tab / 方向键 / 退格等按键
- 审批：权限请求（允许一次 / 始终允许 / 全部允许 / 拒绝）、回答提问、退出计划模式

**计划中**

- 待办清单和通知列表
- `wss://` 加密、mDNS 自动发现网关
- cmux 2.0（cmux-next）适配

**暂不支持**：后台通知（鸿蒙对后台长连接限制很严，网页在后台也会被浏览器挂起）、远程访问、对话历史、变更摘要、附件上传。原因见 [docs/protocol.md](docs/protocol.md)。

## 要求

| | 网页版 | 鸿蒙原生 App |
| --- | --- | --- |
| Mac | macOS 14 及以上；cmux **稳定版 0.65.x**（按 v0.65.2.2 源码核对；2.0 / cmux-next 使用不同接口，暂不支持） | 同左 |
| 手机 | 任意智能手机的自带浏览器（建议添加到桌面） | HarmonyOS **7.0**（API 26） |
| 开发 | 无 | DevEco Studio 26.0.1；构建网关需要 Go 1.23 及以上 |

## 快速开始

### 1. Mac 上

1. 打开 cmux → 设置 → Automation → **Socket control mode** → 选择 **Automation mode**。默认的 "cmux processes only" 会拒绝网关。
2. 下载网关：到本仓库的 [Releases](../../releases) 下载 `cmux-harmony-gateway-darwin-arm64`（Apple 芯片）或 `…-amd64`（Intel）；或者：
   ```sh
   curl -fsSL https://raw.githubusercontent.com/McKenzieIT/cmux-Harmony/main/gateway/install.sh | sh
   ```
3. 运行：
   ```sh
   ./cmux-harmony-gateway run
   ```
   终端会显示配对二维码。如果 macOS 弹出"是否允许接入网络连接"，请选允许。
4. （可选）让它随登录启动：`cmux-harmony-gateway service install`

其它命令：`status` 检查 cmux 是否响应，`pair` 重新显示二维码，`token --rotate` 更换令牌。完整说明见 [gateway/README.md](gateway/README.md)。

### 2. 手机上

**网页版（最简单）**：用手机相机扫 Mac 终端上的二维码，浏览器会直接打开并自动配对。想当 App 用，可以在浏览器菜单里选"添加到桌面"。

**鸿蒙原生 App**：

1. 装好 DevEco Studio 26.0.1，登录一次华为开发者账号：`devecocli auth login`（真机安装必须签名）。
2. 在仓库根目录运行 `scripts/ci.sh device`，它会编译、测试、签名并装到连着的手机上。手机需要打开 USB 调试并连着电脑。
3. 在 App 里点"扫码配对"，扫同一个二维码。

## 安全说明

- 手机与网关之间是**局域网明文**（`ws://`）加访问令牌。同一 Wi-Fi 上的其他人能看到传输的终端内容，也能看到令牌。**只适合可信的家庭网络。** 在公共网络下，请把网关限制为 `--listen 127.0.0.1:9477` 并配合你信任的加密通道使用。
- 令牌等同于对 cmux 的完整控制权，不要外传。怀疑泄露时用 `cmux-harmony-gateway token --rotate` 更换。
- 配对二维码里含有令牌，不要截图发给别人。
- 网关的程序文件没有经过 Apple 公证。

## 从源码构建

**网关和网页版**（可在任意系统上交叉编译，不需要 Mac）：

```sh
cd gateway
go test ./...     # Go 测试，外加网页版逻辑的 JavaScript 测试（需要 Node）
./build.sh        # 产出 dist/cmux-harmony-gateway-darwin-{arm64,amd64}
```

**对着真实的 cmux 核对**（Mac 上运行着网关，从局域网内任何有 Node 的机器；探针只发只读方法）：

```sh
CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<令牌> \
  node tools/live-probe.js --capture /tmp/capture.json      # 网页版解码器 + 协议形状
node tools/run-native-tests.js --capture /tmp/capture.json  # 原生 App 的 ArkTS 解码器过同一批帧
```

**原生 App**（需要 DevEco Studio 26.0.1，并设置 `DEVECO_CLI_STUDIO_PATH` 为它的安装目录）：

```sh
scripts/ci.sh            # 网关测试 + 原生 App 编译 + 49 个单元测试 + 签名安装包
scripts/ci.sh device     # 以上，再装到连着的手机上并启动、截图、抓日志
scripts/ci.sh emulator   # 以上，在鸿蒙 7.0 模拟器上（首次会下载系统镜像）
```

单元测试在 `entry/src/test`（字符宽度、字符分组、网格模型、协议解码、配对链接、轮询器、按手机宽度）。签名信息只保存在本机，不进仓库；它只生成一次并重复使用（每重新生成一次，App 的身份就变一次，已配对的令牌会读不出来）。

## 已知限制

- 终端画面是**轮询**的，不是实时推送：cmux 的本地接口不推送终端内容。有变化时约 0.35 秒刷新一次，静止时放慢到 2.5 秒。
- 终端页只显示当前屏幕，不能向上回看历史：cmux 的回滚缓冲动辄几千行（一次 1–2 MB），客户端刻意只要屏幕内容（`max_scrollback_rows: 0`），回看历史留待以后按需加载。
- 终端很宽（比如超过 80 列）时，手机上默认用固定字号，需要左右滑动查看。想要整行可见又字大，打开"按手机宽度"：cmux 会把这个终端按手机的宽度重新排版，代价是你在手机上看的这个终端，在 Mac 上也会暂时变成手机的宽度（停止查看几秒后自动恢复）。
- 没有后台通知：网页在后台或 App 退到后台后会断开连接，回来再恢复。

## 许可证

[GPL-3.0-or-later](LICENSE)。

## 致谢

- [cmux](https://github.com/manaflow-ai/cmux)：本项目的存在理由，协议定义的来源。
- [cmux-pocket](https://github.com/shiquda/cmux-pocket) 和 [Telecmux](https://github.com/silvery5d/Telecmux)：验证了"通过本地接口桥接"这条路可行。
- [HiSH](https://github.com/harmoninux/HiSH)、[pocket-harness-ohos](https://github.com/snoworwind/pocket-harness-ohos)、[Termony](https://github.com/TermonyHQ/Termony)：鸿蒙终端应用的开源实现，软键盘输入处理的参考。
