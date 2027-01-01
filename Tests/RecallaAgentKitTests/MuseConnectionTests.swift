import XCTest
@testable import RecallaAgentKit

private struct EmptyProvider: AgentRecordingProvider {
    let recordingRoot = URL.temporaryDirectory
    func recordings() throws -> [AgentRecording] { [] }
}

final class MuseConnectionTests: XCTestCase {
    @MainActor func testDirectConnectionWithoutAuthorization() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = MuseConnection(productName: "RecallaMemo", provider: EmptyProvider(),
                                        storageDirectory: root,
                                        endpoint: "https://example.invalid")
        connection.connectMuse(history: true)
        XCTAssertFalse(connection.paired)
        XCTAssertNotNil(connection.endpointURL)
        connection.stop()
        XCTAssertFalse(connection.paired)
    }

    @MainActor func testOnlyConfirmedSDKPairRestores() throws {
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
            let connection = MuseConnection(productName: "Memo", provider: EmptyProvider(),
                storageDirectory: root, endpoint: origin)
            XCTAssertEqual(connection.displayPhase, confirmed ? .connected : .idle)
            connection.stop()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @MainActor func testInvalidOriginCannotStart() async {
        let connection = MuseConnection(productName: "Test", provider: EmptyProvider(),
                                        storageDirectory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                                        endpoint: "http://example.invalid")
        connection.connectMuse(history: true)
        XCTAssertNil(connection.endpointURL)
    }

    @MainActor func testRepeatedTapAndNewInvitationAfterCancellation() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = MuseConnection(productName: "Test", provider: EmptyProvider(),
                                        storageDirectory: root, endpoint: "https://example.invalid")
        connection.connectMuse(history: true)
        let first = try XCTUnwrap(connection.endpointURL)
        connection.connectMuse(history: true)
        XCTAssertEqual(connection.endpointURL, first)
        connection.stop()
        connection.connectMuse(history: true)
        XCTAssertNotEqual(try XCTUnwrap(connection.endpointURL), first)
        connection.stop()
    }
}
