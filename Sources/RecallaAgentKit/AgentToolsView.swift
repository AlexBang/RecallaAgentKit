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
    @EnvironmentObject private var muse: MuseConnection
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI 助手").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                MuseRow(plugins: muse.plugins)
            }.padding(20)
        }
        .background(AgentTheme.background)
        .navigationTitle("工具")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MuseRow: View {
    @EnvironmentObject private var muse: MuseConnection
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var plugins: MusePluginStore
    @State private var showSettings = false

    private var available: Bool { plugins.installed }
    private var downloading: Bool {
        if case .downloading = plugins.state { return true }
        return false
    }

    var body: some View {
        Button {
            if available {
                if muse.phase == .idle { muse.connectMuse(history: true) }
                showSettings = true
            } else {
                Task { await plugins.install() }
            }
        } label: {
            HStack(spacing: 12) {
                MuseLogo(size: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("MUSE").font(.headline)
                    Text("你的全天候 AI 助手").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Group {
                    if available {
                        Text(muse.displayPhase == .idle ? "连接" : muse.displayPhase.title)
                    } else if plugins.state == .unsupported {
                        Text("需要 iOS 26")
                    } else if case .downloading(let progress) = plugins.state {
                        if let progress { Text(progress, format: .percent.precision(.fractionLength(0))) }
                        else { ProgressView().controlSize(.small).accessibilityLabel("下载中") }
                    } else {
                        Label(plugins.state == .failed ? "重试" : "下载", systemImage: "arrow.down.circle")
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(AgentTheme.accent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(AgentTheme.accent.opacity(0.09), in: Capsule())
            }
            .padding(.vertical, 14).padding(.horizontal, 16).agentCard()
        }
        .buttonStyle(.plain)
        .disabled(downloading || plugins.state == .unsupported)
        .accessibilityIdentifier(available ? "muse-open" : "muse-download")
        .navigationDestination(isPresented: $showSettings) {
            if let manifest = plugins.manifest {
                PhoneMuseSettings(manifest: manifest)
            } else {
                Text("请返回工具页重新下载 MUSE。")
            }
        }
        .onAppear { plugins.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { plugins.refresh() }
        }
        if plugins.state == .failed && !available {
            Text("暂时无法下载 MUSE，请稍后重试。").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct PhoneMuseSettings: View {
    @EnvironmentObject private var muse: MuseConnection
    let manifest: MuseManifest
    private func render(_ text: String) -> String {
        text.replacingOccurrences(of: "{app}", with: muse.productName)
    }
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

                Text(render(manifest.description))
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
                         ? "想现在就整理对话？复制后发给 MUSE。"
                         : "复制后发给 MUSE，再回到这里确认连接。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    primary(copied ? "已复制" : "复制", icon: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = connected
                            ? render(manifest.sync)
                            : render(manifest.invitation) + "\n" + endpoint
                        copied = true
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
