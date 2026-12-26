# PureRemoteMic

一个轻量、纯粹、**永久免费开源**的 macOS 菜单栏工具，用来把**小米蓝牙语音遥控器 2 / 2 Pro（RC001 / RC003）**变成 Mac 的无线语音输入麦克风与快捷键遥控器。

不搞会员、不收费、不加登录和云端功能、不塞第三方臃肿框架，只把最核心的几件事做好：

- **语音输入直通**：通过 ATVV 协议接收 16 kHz IMA/DVI ADPCM 语音流，实时解码并写入虚拟麦克风（`MiRemoteV 2ch` 或 `BlackHole 2ch`），配合系统听写或其他语音转文字工具直接使用。
- **连接状态与电量显示**：菜单栏常驻图标 + 实时电量百分比，主窗口带连接状态点与收音实时电平条，支持断线与休眠唤醒自动重连。
- **全按键映射**：覆盖全部 12 颗普通键（单击 / 双击 / 长按、按住连发、常用快捷键与自定义录制）+ 独立语音键（支持 `Fn / 地球键`、左/右 `Command`、左/右 `Option`，可切换按住说话或点按开关）。
- **轻量原生、防误触防泄漏**：纯 SwiftUI + 系统原生框架构建，打包后仅约 **2.1 MB**，零第三方依赖；TV 键（`0x35`）通过 `CGEventTap` 独立拦截，兼容 macOS 27 HID 双回调去重，退出时自动还原系统 `UserKeyMapping`。

## 构建与运行

环境要求：macOS 14+，安装 Xcode Command Line Tools 或 Xcode。

```bash
# 运行单元测试
swift test

# 编译并打包为原生 .app（输出至 build/PureRemoteMic.app）
bash scripts/build-app.sh

# 启动应用
open build/PureRemoteMic.app
```

也可以将 `build/PureRemoteMic.app` 拖入 `/Applications/` 目录，方便长期使用和保持权限稳定。

## 使用前说明

1. 如果之前安装过 `SayAll` / `Remote Mic`，请先彻底退出旧应用，避免抢占遥控器的蓝牙和 HID 监听。
2. 首次运行请在「系统设置 → 隐私与安全性」中授予 **输入监控** 与 **辅助功能** 权限（主窗口顶部横幅有直达按钮）。
3. 本机若已安装 `MiRemoteV 2ch` 或 `BlackHole 2ch`，程序会自动识别并选中它；也可在「音频与通用」页一键将其设为系统默认输入设备。

## 开源协议与致谢

- **作者**：`0xaa.codeislaw`
- **协议**：`GPL-3.0-only`（永久免费开源），完整条款见 [LICENSE](LICENSE)。
- **仓库**：https://github.com/0xAAcodeislaw/PureRemoteMic

ATVV 协议常量与 RC001/RC003 HID 键码参考开源社区项目 `HD838A/remote-mic-app` 与 `xxb26553663-star/remote-bridge-hub`。
