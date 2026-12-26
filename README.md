# cmux Harmony

[English](README.en.md)

非官方的 **cmux** 鸿蒙（HarmonyOS）原生移动端：在手机上查看 Mac 上 cmux 的工作区和终端画面、处理 agent 的审批请求、向终端发送输入。

> 本项目与 cmux 的官方团队（Manaflow）无关。协议定义移植自开源的 [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux)。

**状态：开发中。** 第一版（配对、工作区、终端、审批）的代码已经写完并通过单元测试，但还没有在真机上运行过——开发机上还没有安装 DevEco Studio。详见下文"当前状态"。

## 工作原理

```
HarmonyOS 手机                    局域网                  Mac
┌──────────────────┐   WebSocket + 令牌   ┌──────────────────────┐             ┌──────────────┐
│  cmux Harmony    │ ───────────────────► │ cmux-harmony-gateway │ Unix socket │     cmux     │
│  (ArkTS / ArkUI) │ ◄─────────────────── │  (Go，单文件程序)     │ ◄─────────► │ 本地控制接口  │
└──────────────────┘                      └──────────────────────┘             └──────────────┘
```

cmux 的 iOS 版通过 cmux 账号、云端配对凭证和中继服务器连接；而 cmux 对本机开放的本地控制接口不允许其它设备访问。所以在 Mac 上运行一个很小的网关程序，把本地接口转发到局域网。它不修改 cmux，也不依赖 cmux 的云端。详见 [docs/architecture.md](docs/architecture.md)。

## 功能

**第一版（已实现，待真机验证）**

- 扫码配对，或手动输入地址和令牌
- 工作区列表：标题、未读数、置顶、最近活动时间、预览，下拉刷新
- 终端画面：按 cmux 返回的字符网格渲染，支持中文和 emoji，缩放，切换终端
- 向终端发送文字（粘贴并提交）、Esc / Ctrl-C / Tab / 方向键等按键
- 审批：权限请求（允许一次 / 始终允许 / 全部允许 / 拒绝）、回答提问、退出计划模式

**计划中**

- 工作区的切换、新建、关闭、重命名、置顶；待办清单和通知列表
- `wss://` 加密、mDNS 自动发现网关
- cmux 2.0（cmux-next）适配

**暂不支持**：后台通知（鸿蒙对后台长连接限制很严）、远程访问、对话历史、变更摘要、附件上传。原因见 [docs/protocol.md](docs/protocol.md)。

## 要求

| | |
| --- | --- |
| Mac | macOS 14 及以上；cmux **稳定版 0.65.x**（按 v0.65.2.2 源码核对；2.0 / cmux-next 使用不同接口，暂不支持） |
| 手机 | HarmonyOS **7.0**（API 26），其它版本暂未适配 |
| 开发 | DevEco Studio 26.0.1；构建网关需要 Go 1.23 及以上 |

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

1. 用 DevEco Studio 26.0.1 打开**仓库根目录**，登录华为开发者账号并完成自动签名（真机安装必须签名）。
2. 手机打开 USB 调试并连接电脑，运行 `entry`。
3. 在 App 里点"扫码配对"，扫描 Mac 终端上的二维码。

## 安全说明

- 第一版手机与网关之间是**局域网明文**（`ws://`）加访问令牌。同一 Wi-Fi 上的其他人能看到传输的终端内容，也能看到令牌。**只适合可信的家庭网络。** 在公共网络下，请把网关限制为 `--listen 127.0.0.1:9477` 并配合你信任的加密通道使用。
- 令牌等同于对 cmux 的完整控制权，不要外传。怀疑泄露时用 `cmux-harmony-gateway token --rotate` 更换。
- 网关的程序文件没有经过 Apple 公证。

## 从源码构建

**网关**（可在任意系统上交叉编译，不需要 Mac）：

```sh
cd gateway
go test ./...     # 用内置的模拟 cmux 测试，不需要 Mac
./build.sh        # 产出 dist/cmux-harmony-gateway-darwin-{arm64,amd64}
```

**App**：用 DevEco Studio 打开仓库根目录，直接运行。本地单元测试在 `entry/src/test`（字符宽度、字符分组、网格模型、协议解码、配对链接、轮询器）。

## 已知限制

- 终端画面是**轮询**的，不是实时推送：cmux 的本地接口不推送终端内容。有变化时约 0.35 秒刷新一次，静止时放慢到 2.5 秒。
- 终端默认"适应宽度"，Mac 上终端很宽时手机上字会比较小；可以双指缩放或用 A−/A+ 调整。
- 没有后台通知：App 退到后台后会断开连接，回到前台再恢复。

## 许可证

[GPL-3.0-or-later](LICENSE)。

## 致谢

- [cmux](https://github.com/manaflow-ai/cmux)：本项目的存在理由，协议定义的来源。
- [cmux-pocket](https://github.com/shiquda/cmux-pocket) 和 [Telecmux](https://github.com/silvery5d/Telecmux)：验证了"通过本地接口桥接"这条路可行。
- [HiSH](https://github.com/harmoninux/HiSH)、[pocket-harness-ohos](https://github.com/snoworwind/pocket-harness-ohos)、[Termony](https://github.com/TermonyHQ/Termony)：鸿蒙终端应用的开源实现，软键盘输入处理的参考。
