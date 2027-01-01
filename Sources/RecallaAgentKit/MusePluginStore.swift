import Combine
import Foundation
#if os(iOS)
import BackgroundAssets
import StoreKit
import System
#endif

public protocol AgentPluginSource: Sendable {
    func localManifest() throws -> Data?
    func download(progress: @escaping @Sendable (Double) -> Void) async throws
}

enum PluginError: Error { case unavailable, invalid }

struct MuseManifest: Decodable, Sendable {
    let schema: Int
    let agent: String
    let transport: String
    let description: String
    let invitation: String
    let sync: String

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 16_384,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.schema == 1, value.agent == "muse", value.transport == "mcp-oauth",
              [value.description, value.invitation, value.sync].allSatisfy({
                  $0.contains("{app}") && !$0.contains("://") && $0.count < 1024
              }) else { throw PluginError.invalid }
        return value
    }


}

public struct AppleMuseSource: AgentPluginSource {
    public static let packID = "recalla-muse-v1"
    public init() {}

    public func localManifest() throws -> Data? {
        #if os(iOS)
        if #available(iOS 26, *) {
            return try? AssetPackManager.shared.contents(at: "recalla-muse.json",
                searchingInAssetPackWithID: Self.packID)
        }
        #endif
        return nil
    }

    public func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        #if os(iOS)
        if #available(iOS 26, *) {
            let manager = AssetPackManager.shared
            let pack = try await manager.assetPack(withID: Self.packID)
            let updates = manager.statusUpdates(forAssetPackWithID: Self.packID)
            let observer = Task {
                for await event in updates {
                    if case .downloading(_, let value) = event { progress(value.fractionCompleted) }
                }
            }
            defer { observer.cancel() }
            try await manager.ensureLocalAvailability(of: pack)
            return
        }
        #endif
        throw PluginError.unavailable
    }
}

@MainActor
final class MusePluginStore: ObservableObject {
    enum State: Equatable {
        case available, downloading(Double?), installed, failed, unsupported
    }

    @Published private(set) var state: State = .available
    private(set) var manifest: MuseManifest?
    private let source: any AgentPluginSource
    var installed: Bool { state == .installed }

    init(source: any AgentPluginSource) {
        self.source = source
        #if os(iOS)
        if #unavailable(iOS 26) {
            state = .unsupported
        }
        #endif
    }

    func refresh() {
        guard state != .unsupported else { return }
        if case .downloading = state { return }
        do {
            guard let data = try source.localManifest() else {
                manifest = nil
                state = .available
                return
            }
            manifest = try MuseManifest.parse(data)
            state = .installed
        } catch {
            manifest = nil
            state = .failed
        }
    }

    func install() async {
        guard state == .available || state == .failed else { return }
        state = .downloading(nil)
        do {
            try await source.download { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .downloading = self.state, fraction.isFinite else { return }
                    self.state = .downloading(min(max(0, fraction), 1))
                }
            }
            guard let data = try source.localManifest() else { throw PluginError.unavailable }
            manifest = try MuseManifest.parse(data)
            state = .installed
        } catch {
            manifest = nil
            state = .failed
        }
    }
}
