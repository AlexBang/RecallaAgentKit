# RecallaAgentKit

独立的 Swift Package，当前提供 MUSE 工具页、授权、MCP 连接与录音读取。依赖 Apple 系统框架，无需引入 RecallaMic 或 DeviceKit。Swift 6，建议使用 Xcode 26.2。支持 iOS 17 及以上，无需下载插件或添加扩展。macOS 仅用于核心逻辑测试。

## 接入 RecallaMemo

本节是 RecallaMemo 宿主及其代码代理的接入清单。SDK 负责 MUSE 工具页、连接、授权和录音读取；宿主负责 App 身份、录音资格、入口和导航。不要把 RecallaMic 的 MUSE 页面、网络代码或图标复制到 RecallaMemo，也不要新增下载扩展、RecallaMic 或 DeviceKit 依赖。

### 1. 添加 Swift Package

在 Xcode 的 Add Package Dependencies 中添加：

`https://github.com/AlexBang/RecallaAgentKit.git`

选择精确版本 `0.2.5`，再把 `RecallaAgentKit` 产品链接到 RecallaMemo App target。也可以检出源码并选择 Add Local。开发 SDK 时直接打开 Package.swift。

### 2. 实现 Memo 的录音 Provider

实现 `AgentRecordingProvider`。`recordingRoot` 必须是 RecallaMemo 已确定的录音根目录；`recordings()` 从 Memo 自己的索引和资产模型筛选可共享录音，再映射成相对该根目录的 `AgentRecording`：

```swift
import Foundation
import RecallaAgentKit

struct MemoRecordingProvider: AgentRecordingProvider {
    let recordingRoot: URL

    func recordings() throws -> [AgentRecording] {
        // 接入 RecallaMemo 的录音索引与资产存储，例如：
        //
        // return finalizedRecordings.map {
        //     AgentRecording(
        //         relativePath: $0.pathRelativeTo(recordingRoot),
        //         byteCount: $0.finalFileSize,
        //         sha256: $0.finalSHA256
        //     )
        // }
        //
        // 上面的 finalizedRecordings 是宿主模型，不在 SDK 中。
        // 此处必须替换为 Memo 自己的查询。
        return []
    }
}
```

返回规则：

- 只返回已完成录音、文件已封口并提交到 Memo 资产索引的条目。
- 不返回录制中、尚未保存、已删除、已进回收站、没有读取权限或无法校验的文件。
- `relativePath` 必须相对于 `recordingRoot`，不能是绝对路径，也不能通过 `..` 离开录音根目录。
- `byteCount` 是最终文件的实际字节数；`sha256` 是该最终文件的 SHA-256。文件应满足 Provider 文档规定的单声道 PCM16 WAV 要求。
- 不要在这里发起 OAuth、保存授权或决定用户是否已授权；这些由 SDK 处理。

RecallaMic 的 `MicRecordingProvider` 只是宿主实现示例，不应复制进 RecallaMemo。

### 3. 在 App 根部长期持有一个连接对象

`MuseConnection` 必须由 App 级视图用 `@StateObject` 持有一份，并通过环境对象交给所有子页面。不要在入口按钮、设置页或 `navigationDestination` 内临时创建，否则重复页面生命周期可能创建多个连接。

```swift
import SwiftUI
import RecallaAgentKit

@main
struct RecallaMemoApp: App {
    @StateObject private var muse = MuseConnection(
        productName: "RecallaMemo",
        provider: MemoRecordingProvider(
            recordingRoot: URL.applicationSupportDirectory
                .appendingPathComponent(
                    "MemoRecordings",
                    isDirectory: true
                )
        )
    )

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(muse)
        }
    }
}
```

`recordingRoot` 的路径仅作示例，必须改成 RecallaMemo 实际使用的根目录。不要为了接入 UI 改号或迁移已有录音；如果 Provider 必须沿用旧根目录，就直接传入旧根目录。

通常不要传 `endpoint`，SDK 默认使用 `https://mcp.unissecure.com`。只有该 Memo 产品已获网关明确接入时才传入自己的 `endpoint`；不要添加自定义 token、Bearer 常量或另一套 OAuth 实现。

### 4. 在宿主 UI 添加一个入口

SDK 不会自动修改 RecallaMemo 的菜单。宿主必须在现有设置页、“我的”页或用户明确选定的页面添加一个可见入口，并打开 SDK 的 `AgentToolsView()`：

```swift
import SwiftUI
import RecallaAgentKit

struct MemoToolsEntry: View {
    var body: some View {
        NavigationLink {
            AgentToolsView()
        } label: {
            Label("AI 助手", systemImage: "sparkles")
        }
    }
}
```

把这个入口放进已有的 `List`、`Form` 或设置页即可，例如：

```swift
Section("工具与连接") {
    MemoToolsEntry()
}
```

约束：

- 宿主必须提供一个入口，但只需一个；`AgentToolsView()` 内部已有 MUSE 卡片、logo、状态、复制邀请、授权确认和断开操作。
- 宿主页面已经位于 `NavigationStack` 时，直接把 `AgentToolsView()` 用作 `NavigationLink` 的目标，不要再套一层 `NavigationStack`。
- 只有从没有导航栏的独立容器展示时，才写 `NavigationStack { AgentToolsView() }`。
- 入口和 `AgentToolsView()` 都必须位于注入了同一个 `.environmentObject(muse)` 的视图树里。独立的设置 sheet、新 Window 或单独构造的预览也要显式传入该环境对象。
- 入口文案由宿主按自己的产品语言决定；不要复制或改写 SDK 内部的授权和连接页面。

### 5. 用户流程与验收

用户在宿主入口打开 `AgentToolsView()`，点「连接 MUSE」。SDK 在需要发送邀请或整理指令时提供「复制并打开 MUSE」：先把完整文本写入系统剪贴板，再尝试通过 `hatch://` 打开 iPhone 上的 Muse。iOS 不允许 RecallaMic 或 RecallaMemo 代替用户把文本输入另一个 App，因此用户仍需在 Muse 点一次粘贴并发送，然后回到宿主确认录音授权。发给 MUSE 的文本会用用户语言明确要求开启「产品名 + 记忆同步」的任务，每 30 分钟自动整理一次新录音，不出现 MCP、Skill、静默等开发术语；授权和处理规则仍由服务器在连接时提供给 MUSE。SDK 将授权独立保存在应用支持目录的 `RecallaAgentKit/MUSE-v1.json`，只恢复已确认的新授权，不导入 RecallaMic 或旧版连接。

交给 AI 完成集成后，至少验证：

1. RecallaMemo 能解析精确版本 `0.2.5` 并编译 iOS App target。
2. 宿主设置页能看到入口，进入后有 MUSE 卡片和蓝色 MUSE logo。
3. `AgentToolsView()` 能取得 App 根部同一个 `MuseConnection`，页面切换不会重复创建连接。
4. 未完成、正在写入或已删除的录音不会出现在 `recordings()` 返回值中。
5. 复制邀请会明确要求开启每 30 分钟自动整理，回到 RecallaMemo 后能确认授权，断开连接可用。
6. 已确认授权在 App 正常重启后能由 SDK 恢复；断线状态和取消连接不会伪造成已连接。
7. 宿主没有复制 MUSE 网络/OAuth 代码，也没有新增插件下载扩展。

## 发布与验证

- 在包目录运行 `swift test`，独立构建可运行 `xcodebuild -scheme RecallaAgentKit -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`。
- MUSE 标志作为资源目录打包，工具页和连接页都从模块资源包加载；不要改回散装 PNG。
- 从 0.1.0 升级时删除 pluginSource 参数、下载扩展、测试资源和仅供扩展使用的 App Group 与 BA 配置。已确认的 SDK 配对仍可恢复。
- 验收顺序为连接、复制邀请、授权、重启后保持已连接、断开。切勿提交录音或授权链接。
