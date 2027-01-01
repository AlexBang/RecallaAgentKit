# RecallaAgentKit

独立的 Swift Package，当前提供 MUSE 工具页、授权、MCP 连接与录音读取。依赖 Apple 系统框架，无需引入 RecallaMic 或 DeviceKit。Swift 6，建议使用 Xcode 26.2。iOS 17 起可集成，苹果托管的下载功能需要 iOS 26。macOS 仅用于核心逻辑测试。

## 接入 RecallaMemo

在 Xcode 的 Add Package Dependencies 中添加本仓库的 Git 地址并选择版本 0.1.0，将 RecallaAgentKit 产品链接到 App。私有仓库需要读取权限。也可以检出源码并选择 Add Local。开发 SDK 时直接打开 Package.swift。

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

3. 给宿主添加 iOS 26 Background Download 扩展，选择 Apple 托管，将 Downloader/Downloader.swift 用作扩展入口。扩展点为 com.apple.background-asset-downloader-extension，嵌入 Extensions 目录。宿主和扩展的签名均需包含同一 App Group。每个产品使用自己的组和 Bundle ID。宿主 Info.plist 设置 BAAppGroupID 为该组，BAHasManagedAssetPacks 和 BAUsesAppleHosting 均为 YES。
4. 为本产品单独发布下面的资源包。SwiftPM 库不会自动创建扩展或发布资源。下载完成后点击连接，将邀请发给 MUSE 并确认授权。默认网关为 https://mcp.unissecure.com，使用前需确认产品获准接入。独立保存于应用支持目录的 RecallaAgentKit/MUSE-v1.json，仅恢复已确认的新授权，不导入旧版连接。

## 发布与验证

- 在包目录运行 `swift test`，独立构建可运行 `xcodebuild -scheme RecallaAgentKit -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`。
- 在兼容的 macOS 26 和 Xcode 26 环境运行 `sh Scripts/package-muse.sh` 生成 .build/RecallaMuse.aar。将资源包上传到对应产品的 App Store Connect，在 TestFlight 中关联并测试，再按苹果流程发布。详见 [Apple 托管资源包](https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs/)。
- 资源 ID 为 recalla-muse-v1。按需下载的 recalla-muse.json 包含说明、邀请和同步模板，保留 {app} 占位符。协议代码与图标随 App 编译。更改原生代码需要更新 SDK 并重新发布宿主。
- 验收顺序为未下载、下载、连接、授权、重启后保持已连接、断开。模拟数据不证明苹果分发成功。切勿提交录音、配对文件或授权链接。
- 维护时同步更新 VERSION 和 Git 版本标签。宿主可固定到经过验收的版本。
