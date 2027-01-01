import Foundation

/// A finalized, immutable PCM16 mono WAV, relative to the host's recording root.
public struct AgentRecording: Sendable {
    public let relativePath: String
    public let byteCount: Int64
    public let sha256: String?

    public init(relativePath: String, byteCount: Int64, sha256: String? = nil) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

/// Called from a non-UI actor. The host chooses which recordings are eligible.
/// Never include open writers, uncommitted files or deleted items.
public protocol AgentRecordingProvider: Sendable {
    var recordingRoot: URL { get }
    func recordings() throws -> [AgentRecording]
}
