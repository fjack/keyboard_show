# Keyboard Show　<sub><i>by xiaoxin</i></sub>

**让 MK870 右上角的三列按键提醒你，哪个应用正在等你处理。** 看哪列闪，按最上面的键，就能切回对应应用。

[下载正式版](https://github.com/fjack/keyboard_show/releases/latest) · [使用说明](docs/使用说明.md) · [设备兼容性](docs/MK870-device.md) · [验收记录](docs/验收记录.md) · [版本历史](CHANGELOG.md)

## 项目背景

长时间写代码时，Codex 可能停在一个等待回答的问题上。切到其他窗口后，飞书或微信的新消息也容易被漏掉。反复切回应用检查进度又会打断手头的工作。

Keyboard Show 是为这个场景做的 macOS 菜单栏应用。它把三个应用的待处理状态放到键盘上，可以同时显示、分别清除。比如 Codex 和微信都在闪，答完 Codex 的问题后，只剩右列继续闪。启用「按键启动」后，单按 Pause 就能打开微信。

![Keyboard Show 提醒灯界面，示例中 Codex 和微信有提醒，飞书一列保持熄灭](docs/images/live.png)

*界面使用模拟状态。灯光和菜单栏都按位置区分应用。*

| 默认应用 | 触发条件 | 右上角三列，从上到下 | 启动键 |
| --- | --- | --- | --- |
| Codex | 桌面端有待答的结构化提问 | PrtSc、Ins、Del | PrtSc |
| 飞书 | 程序坞有未读数字角标 | ScrLk、Home、End | ScrLk |
| 微信 | 程序坞有未读数字角标 | Pause、PgUp、PgDn | Pause |

**Codex 回答后显示「等待同步」**　自动压缩上下文时，Codex 可能稍后才写入回答。1.2.3 在仅剩一组待答且检测到同一会话提交输入时，先暂停该列闪烁。确认回答后清除提醒，若同步后仍有待答则恢复闪烁。[查看判断条件和时限](docs/使用说明.md#怎样判断提醒)

- **灯光**　默认九键待机熄灭，其他键亮纯白。三列共用一个灯色，各自闪烁到提醒解除。可以调节每列 1–3 键、节奏、亮度、位置和待机方式。持续联动没有试用上限或定时暂停。
- **方向键**　四个方向灯可一起或分别设置待机状态。灯光按列从下往上亮，↑ 亮时 ↓ 也亮。提醒期间，下方同列方向灯会随之亮起。[查看待机示例](docs/images/arrows.png)
- **按键启动**　默认关闭。开启后可跟随提醒列、指定固定应用或取消绑定，也可选 VS Code。只对目标键盘临时处理 ScrLk 和 Pause 的屏幕亮度功能。[查看设置](docs/images/shortcuts.png)
- **本机处理**　应用约每 3 秒读取一次本机状态。Codex 普通文字问句和执行审批不触发。飞书、微信需要数字角标。程序不打开聊天窗口，不记录打字内容，不使用麦克风，也不需要在线服务。

## 安装与使用

适用于 **Apple Silicon Mac**。部署目标为 macOS 14 及以上，实机验证环境为 macOS 27.3.1 和一把 **USB 有线 MK870，内部型号 1056，固件 2.01**。其他固件、无线连接和 Intel Mac 尚未验证。从 1.2.2 起，可以直接从键盘当前预设开启联动。设备自检会连续两次核对当前参数，不要求特定底色或原厂灯图。

1. 从 [GitHub Releases](https://github.com/fjack/keyboard_show/releases/latest) 下载 DMG 或 ZIP，核对同版 `SHA256SUMS.txt`。升级前请先从菜单栏正常退出旧版。
2. 打开 DMG，将 **Keyboard Show** 拖入「应用程序」。也可以解压 ZIP 后移动应用。下载包使用 ad hoc 签名，未经 Apple 公证。若 macOS 阻止打开，请核实来源，参阅 [Apple 安全说明](https://support.apple.com/zh-cn/102445) 或自行构建。无需关闭系统安全保护。
3. 打开应用的「设备自检」，按需授予输入监控和程序坞访问权限。只需要 Dock 的角标信息。回到「提醒灯」点「开启键盘联动」，首次切换时可能短暂变暗。
4. 在「按键启动」打开总开关。关闭窗口后应用仍在菜单栏运行。点击「关闭键盘联动」只停止灯光提醒。选择「退出 Keyboard Show」会一并退出按键启动。两者都保留当前待机灯光。首次运行、授权与重连详见[使用说明](docs/使用说明.md)。

### 键盘会保存什么

| 操作 | 灯图保存 | 模式设置 |
| --- | --- | --- |
| 提醒出现、叠加、持续闪烁和清除 | 0 次 | 0 次 |
| 切换九键或方向灯待机、调整节奏和列位置 | 0 次 | 0 次 |
| 首次切换到提醒模式、更改共用色或亮度 | 0 次 | 参数变化时保存 1 次 |
| 关闭联动、正常退出、沿用相同提醒模式重开 | 0 次 | 0 次 |
| 恢复旧版本遗留的接管记录 | 原图确实被改变且核对通过时才写回 | 按需恢复 |

软件为键盘的律动模式生成临时列高度，日常提醒不上传灯图。该模式共用一种颜色，无法单独指定三列 RGB。以上是软件命令计数，不能据此推算板载存储的实际擦写次数或寿命。[设备与存储说明](docs/MK870-device.md)

**系统安全输入期间**，应用暂停三个启动键和临时映射操作。只要系统允许访问灯光接口，已在运行的灯光就继续显示当前提醒。如果 macOS 同时拒绝灯光命令，界面会显示「灯光受限」，菜单栏仍按列显示提醒。保护结束后会自动重新核对设备，只显示当前仍有效的提醒。

## 从源码构建

在 macOS 上安装 Xcode Command Line Tools。当前脚本以 Swift 6.4.4 的 Swift 5 兼容模式验证，使用系统框架和 SQLite，无需下载第三方依赖。

```sh
git clone https://github.com/fjack/keyboard_show.git
cd keyboard_show
scripts/bundle.sh
scripts/sanitize.sh
scripts/timing.sh
```

`bundle.sh` 编译并运行离线测试，生成 `outputs/Keyboard Show.app` 和 `outputs/Keyboard-Show-Mac.zip`。后两项分别验证 C 层内存安全和模拟设备时序。测试使用合成数据，无需访问真实键盘。默认使用 ad hoc 签名。若有本机开发证书，可通过环境变量 `KS_SIGNING_IDENTITY` 为本机构建指定签名身份。更换签名后可能需要重新授权。

```sh
scripts/release.sh
```

此命令在 Apple Silicon 上生成 DMG、ZIP、离线说明和 SHA-256 清单，存放在 `dist/v版本号/`。需要 Python 3 生成说明。脚本只在本机打包，应用不会被安装，也不会触发 GitHub 发布。

## 工程结构

| 目录 | 主要职责 |
| --- | --- |
| [SignalCore](Sources/SignalCore) | 提醒状态、三列映射、方向灯、预览与灯光会话 |
| [KeyboardHID](Sources/KeyboardHID) | 设备筛选、灯光命令、三个启动键的事件订阅 |
| [MacSignals](Sources/MacSignals) | 程序坞角标、Codex 本机状态、设备会话与按键映射 |
| [KeyboardShow](Sources/KeyboardShow) | SwiftUI 与 AppKit 界面、菜单栏、设置和自检 |
| [Tests](Tests) | 模拟设备、数据库、状态变更、异常恢复与时序测试 |

[实施与复验计划](docs/MK870-plan.md) · [离线模拟器源码](outputs/MK870.html) · [设备记录](docs/MK870-device.md)

下载仓库后可直接用浏览器打开 `outputs/MK870.html`，在没有键盘的情况下试用布局和闪烁效果。网页只做演示，实际提醒和按键启动由 Mac 应用处理。
