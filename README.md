# RecallaAgentKit

独立的 Swift Package，当前提供 MUSE 工具页、授权、MCP 连接与录音读取。依赖 Apple 系统框架，无需引入 RecallaMic 或 DeviceKit。Swift 6，建议使用 Xcode 26.2。支持 iOS 17 及以上，无需下载插件或添加扩展。macOS 仅用于核心逻辑测试。

## 接入 RecallaMemo

在 Xcode 的 Add Package Dependencies 中添加 `https://github.com/AlexBang/RecallaAgentKit.git`，选择精确版本 `0.2.1`，再将 `RecallaAgentKit` 产品链接到 App。也可以检出源码并选择 Add Local。开发 SDK 时直接打开 Package.swift。

1. 实现 AgentRecordingProvider。recordingRoot 指向录音根目录，recordings() 在后台返回允许共享且已关闭的单声道 PCM16 WAV 文件，提供相对路径、实际字节数及可选 SHA-256。不要返回录制中、已删除或未经授权的文件。
2. 在 App 根视图持有一个 MuseConnection 实例并注入环境。将工具页挂在现有导航栈中。

```swift
import SwiftUI
import RecallaAgentKit

struct MemoTools: View {
    @EnvironmentObject var muse: MuseConnection
    var body: some View {
        NavigationStack { AgentToolsView() }
    }
}

// App 内持有实例，MemoRecordingProvider 由宿主实现
// @StateObject private var muse = MuseConnection(
//     productName: "RecallaMemo", provider: MemoRecordingProvider())
// MemoTools().environmentObject(muse)
```

3. 在工具页点「连接 MUSE」，复制邀请发给 MUSE，再回到 App 确认录音授权。默认网关为 https://mcp.unissecure.com，使用前需确认产品获准接入。独立保存于应用支持目录的 RecallaAgentKit/MUSE-v1.json，仅恢复已确认的新授权，不导入旧版连接。

## 发布与验证

- 在包目录运行 `swift test`，独立构建可运行 `xcodebuild -scheme RecallaAgentKit -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`。
- MUSE 标志作为资源目录打包，工具页和连接页都从模块资源包加载；不要改回散装 PNG。
- 从 0.1.0 升级时删除 pluginSource 参数、下载扩展、测试资源和仅供扩展使用的 App Group 与 BA 配置。已确认的 SDK 配对仍可恢复。
- 验收顺序为连接、复制邀请、授权、重启后保持已连接、断开。切勿提交录音或授权链接。
