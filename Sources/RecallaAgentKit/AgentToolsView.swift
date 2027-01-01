#if os(iOS)
import SwiftUI
import UIKit

private extension MuseConnection.Phase {
    var title: String {
        switch self {
        case .idle: "未连接"
        case .opening, .ready: "正在连接"
        case .invited: "等待连接"
        case .authorization: "等待确认"
        case .verifying: "正在确认"
        case .connected: "已连接"
        case .offline: "正在重新连接"
        case .failed: "连接失败"
        }
    }
}

private struct MuseLogo: View {
    let size: CGFloat
    var body: some View {
        Image("MuseLogo", bundle: .module)
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private enum AgentTheme {
    static let pine = Color(red: 0.03, green: 0.39, blue: 0.30)
    static let accent = Color.accentColor
    static let background = Color(uiColor: .systemGroupedBackground)
}

private extension View {
    func agentCard() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

public struct AgentToolsView: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI 助手").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                MuseRow()
            }.padding(20)
        }
        .background(AgentTheme.background)
        .navigationTitle("工具")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MuseRow: View {
    @EnvironmentObject private var muse: MuseConnection
    @State private var showSettings = false

    var body: some View {
        Button {
            if muse.phase == .idle { muse.connectMuse(history: true) }
            showSettings = true
        } label: {
            HStack(spacing: 12) {
                MuseLogo(size: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("MUSE").font(.headline)
                    Text("你的全天候 AI 助手").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(muse.displayPhase == .idle ? "连接 MUSE" : muse.displayPhase.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AgentTheme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(AgentTheme.accent.opacity(0.09), in: Capsule())
            }
            .padding(.vertical, 14).padding(.horizontal, 16).agentCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("muse-open")
        .navigationDestination(isPresented: $showSettings) {
            PhoneMuseSettings()
        }
    }
}

private struct PhoneMuseSettings: View {
    @EnvironmentObject private var muse: MuseConnection
    @State private var copied = false
    @State private var disconnect = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    MuseLogo(size: 96)
                    Text("MUSE").font(.title2.bold())
                    HStack(spacing: 6) {
                        if [.opening, .ready, .verifying, .offline].contains(muse.displayPhase) {
                            ProgressView().controlSize(.small)
                        } else if muse.displayPhase == .connected {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        Text(muse.displayPhase.title)
                    }
                    .font(.subheadline)
                    .foregroundStyle(muse.displayPhase == .connected ? AgentTheme.accent : Color.secondary)
                }
                .padding(.top, 24)

                Text("MUSE 是你的 AI 助手。它会整理和分析 \(muse.productName) 记录的全天对话，帮你理清思路、制定计划，处理工作和生活中的大小事。")
                    .font(.body).lineSpacing(4)
                    .padding(.horizontal, 12)

                actions

                if actionPhase != .idle && actionPhase != .authorization && actionPhase != .failed {
                    Button(muse.paired ? "断开连接" : "取消连接") {
                        if muse.paired { disconnect = true } else { muse.stop(); dismiss() }
                    }
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                    .frame(minHeight: 44)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(AgentTheme.background)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: muse.displayPhase) { copied = false }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = false
        }
        .confirmationDialog("断开与 MUSE 的连接？", isPresented: $disconnect, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { muse.stop(); dismiss() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("MUSE 将无法继续读取录音，已保存的记忆会保留。")
        }
    }

    // A new permission request must remain actionable even for an existing link.
    private var actionPhase: MuseConnection.Phase {
        muse.phase == .authorization || muse.phase == .failed ? muse.phase : muse.displayPhase
    }

    @ViewBuilder private var actions: some View {
        switch actionPhase {
        case .idle, .failed:
            primary(actionPhase == .failed ? "重新连接" : "连接 MUSE") {
                if actionPhase == .failed { muse.stop() }
                muse.connectMuse(history: true)
            }
            .disabled(!muse.configured)
            .accessibilityIdentifier("muse-connect")
        case .authorization:
            VStack(spacing: 16) {
                Text("允许「\(muse.authorizationClient)」读取 \(muse.productName) 已有和今后保存的录音吗？")
                primary("允许读取录音") { muse.approveAuthorization() }
                Button("拒绝", role: .destructive) { muse.denyAuthorization() }.frame(minHeight: 44)
            }
        case .invited, .connected:
            if let endpoint = muse.endpointURL {
                let connected = muse.displayPhase == .connected
                VStack(spacing: 16) {
                    Text(connected
                         ? "复制并打开 MUSE 后，粘贴并发送即可开始整理对话。"
                         : "复制并打开 MUSE 后，粘贴并发送，再回到这里确认连接。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    primary(
                        copied ? "已复制" : "复制并打开 MUSE",
                        icon: copied ? "checkmark" : "doc.on.doc"
                    ) {
                        let message = connected
                            ? "请只用已连接的 \(muse.productName) iPhone，静默整理和分析 \(muse.productName) 新记录的对话，无需回复或汇报进度。"
                            : "请只连接下面这台 iPhone，单独添加“\(muse.productName) iPhone”连接器。只显示必要的授权提示，无需回复或复述步骤。授权后按连接器的说明自动整理录音，首次和以后都静默完成。" + "\n" + endpoint
                        UIPasteboard.general.string = message
                        copied = true
                        openMuseApp()
                    }
                    .accessibilityIdentifier("muse-copy")
                }
                .padding(20).agentCard()
            }
        case .verifying:
            Text("请回到 MUSE 完成连接。").foregroundStyle(.secondary)
        case .offline:
            Text("请检查网络，稍后会自动重试。").foregroundStyle(.secondary)
        case .ready, .opening:
            EmptyView()
        }
    }

    private func openMuseApp() {
        #if targetEnvironment(simulator)
        // Simulator UI tests verify the copied state without leaving the app.
        return
        #else
        guard let appURL = URL(string: "hatch://") else { return }
        UIApplication.shared.open(appURL)
        #endif
    }

    private func primary(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white)
            .background(AgentTheme.pine, in: Capsule())
        }.buttonStyle(.plain)
    }
}

#endif
