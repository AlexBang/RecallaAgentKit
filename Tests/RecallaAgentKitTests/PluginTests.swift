import XCTest
@testable import RecallaAgentKit

private struct EmptyProvider: AgentRecordingProvider {
    let recordingRoot = URL.temporaryDirectory
    func recordings() throws -> [AgentRecording] { [] }
}

private final class Fixture: AgentPluginSource, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private let next: Data?
    init(_ next: Data?, local: Data? = nil) {
        self.next = next
        self.data = local
    }
    func localManifest() -> Data? { lock.withLock { data } }
    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(0.5)
        lock.withLock { data = next }
    }
}

final class PluginTests: XCTestCase {
    private func sample() throws -> Data {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppleAssets/MUSE")
        return try Data(contentsOf: folder.appendingPathComponent("recalla-muse.json"))
    }

    @MainActor func testInstallReadBackAndRestore() async throws {
        let source = Fixture(try sample())
        let store = MusePluginStore(source: source)
        store.refresh()
        XCTAssertEqual(store.state, .available)
        await store.install()
        XCTAssertTrue(store.installed)
        let restored = MusePluginStore(source: source)
        restored.refresh()
        XCTAssertTrue(restored.installed)
        XCTAssertEqual(restored.manifest?.agent, "muse")
    }

    @MainActor func testMissingOrMalformedDownloadCannotConnect() async throws {
        for data in [nil, Data("{}".utf8), Data(repeating: 65, count: 20000)] as [Data?] {
            let store = MusePluginStore(source: Fixture(data))
            await store.install()
            XCTAssertEqual(store.state, .failed)
            XCTAssertNil(store.manifest)
        }
    }

    @MainActor func testHostCannotStartBeforeDownload() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = MuseConnection(productName: "RecallaMemo", provider: EmptyProvider(),
                                        storageDirectory: root, pluginSource: Fixture(try sample()),
                                        endpoint: "https://example.invalid")
        connection.connectMuse(history: true)
        XCTAssertNil(connection.endpointURL)
        await connection.plugins.install()
        connection.connectMuse(history: true)
        XCTAssertNotNil(connection.endpointURL)
        connection.stop()
        XCTAssertFalse(connection.paired)
    }

    @MainActor func testOnlyConfirmedSDKPairWithInstalledAssetRestores() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("RecallaAgentKit")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("MUSE-v1.json")
        let origin = "https://example.invalid"
        for confirmed in [false, true] {
            let saved: [String: Any] = ["origin": origin, "device": "fixture", "grant": "fixture",
                                        "since": 0, "authorized": true, "confirmed": confirmed]
            try JSONSerialization.data(withJSONObject: saved).write(to: file)
            let missing = MuseConnection(productName: "Memo", provider: EmptyProvider(),
                                         storageDirectory: root, pluginSource: Fixture(nil), endpoint: origin)
            XCTAssertFalse(missing.paired)
            let connection = MuseConnection(productName: "Memo", provider: EmptyProvider(),
                storageDirectory: root, pluginSource: Fixture(nil, local: try sample()), endpoint: origin)
            XCTAssertEqual(connection.displayPhase, confirmed ? .connected : .idle)
            connection.stop()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testRejectOtherAgentAndRemoteAddress() throws {
        let json = String(decoding: try sample(), as: UTF8.self)
        for bad in [json.replacingOccurrences(of: "muse", with: "other"),
                    json.replacingOccurrences(of: "{app}", with: "{app} https://example.invalid")] {
            XCTAssertThrowsError(try MuseManifest.parse(Data(bad.utf8)))
        }
    }
}
