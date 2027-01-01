import Foundation
import Combine
import CryptoKit
import Security

private final class MuseNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
public final class MuseConnection: ObservableObject {
    enum Phase: Equatable {
        case idle
        case opening
        case ready
        case authorization
        case verifying
        case invited
        case connected
        case offline
        case failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastAudio: Date?
    @Published private(set) var includesHistory = false
    @Published private(set) var link: String?
    @Published private(set) var authorizationClient = ""

    private struct Pair: Codable {
        let origin: String
        let device: String
        let grant: String
        var since: Date
        var authorized: Bool? = nil
        var confirmed: Bool = false
    }

    private let provider: any AgentRecordingProvider
    let productName: String
    let plugins: MusePluginStore
    private let storage: URL
    private let origin: String
    private let session = URLSession(configuration: .ephemeral, delegate: MuseNoRedirect(), delegateQueue: nil)
    private var pair: Pair?
    private var connectionStartedAt: Date?
    private var socket: URLSessionWebSocketTask?
    private var worker: Task<Void, Never>?
    private var authorizationRequest: String?
    private var epoch = UUID()

    var endpointURL: String? {
        guard let device = pair?.device else { return nil }
        let id = SHA256.hash(data: Data(device.utf8)).map { String(format: "%02x", $0) }.joined()
        return origin + "/iphone/" + id + "/mcp"
    }
    var paired: Bool { pair?.authorized == true }
    // Display the lasting relationship, never use it to authorize audio reads.
    var displayPhase: Phase {
        paired && pair?.confirmed == true ? .connected : phase
    }

    var configured: Bool {
        guard let url = URLComponents(string: origin), let host = url.host,
              !host.isEmpty, url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, url.path.isEmpty else { return false }
        if url.scheme == "https" { return true }
        #if DEBUG
        return origin == "http://127.0.0.1:8790"
        #else
        return false
        #endif
    }
    var localOnly: Bool { origin.hasPrefix("http://") }

    public init(
        productName: String,
        provider: any AgentRecordingProvider,
        storageDirectory: URL = .applicationSupportDirectory,
        pluginSource: any AgentPluginSource = AppleMuseSource(),
        endpoint: String? = nil
    ) {
        self.productName = productName
        self.provider = provider
        self.plugins = MusePluginStore(source: pluginSource)
        storage = storageDirectory.appendingPathComponent("RecallaAgentKit/MUSE-v1.json")
        origin = endpoint ?? "https://mcp.unissecure.com"
        // Never import credentials from the former built-in connector.
        if FileManager.default.fileExists(atPath: storage.path) { plugins.refresh() }
        if plugins.installed, self.configured, let data = try? Data(contentsOf: storage),
           let saved = try? JSONDecoder().decode(Pair.self, from: data),
           saved.origin == origin, saved.authorized == true, saved.confirmed {
            pair = saved
            includesHistory = saved.since == .distantPast
            connectionStartedAt = includesHistory ? nil : saved.since
            open(device: saved.device, since: saved.since)

        }
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw URLError(.unknown) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func persist(_ value: Pair) throws {
        let data = try JSONEncoder().encode(value)
        try FileManager.default.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: storage, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var file = storage
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try file.setResourceValues(flags)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storage.path)
    }

    func connectMuse(history: Bool) {
        guard plugins.installed, configured, pair == nil, let device = try? Self.random(), let grant = try? Self.random() else { return }
        stop()
        includesHistory = history
        let since = history ? Date.distantPast : Date()
        connectionStartedAt = since
        let value = Pair(origin: origin, device: device, grant: grant, since: since, authorized: false, confirmed: false)
        do {
            try persist(value)
        } catch {
            phase = .failed
            return
        }
        pair = value
        phase = .opening
        open(device: device, since: since)
    }

    private func open(device: String, since: Date) {
        phase = .opening
        let current = epoch
        let library = MuseAudioLibrary(
            provider: provider,
            since: since
        )
        worker = Task { [weak self] in
            guard let self else { return }
            var delay = 2
            while !Task.isCancelled && epoch == current {
                guard var parts = URLComponents(string: origin) else { return }
                parts.scheme = localOnly ? "ws" : "wss"
                parts.path = "/iphone/device"
                guard let url = parts.url, let grant = pair?.grant else { return }
                var request = URLRequest(url: url, timeoutInterval: 20)
                request.setValue("Bearer " + device, forHTTPHeaderField: "Authorization")
                let ws = session.webSocketTask(with: request)
                socket = ws
                ws.maximumMessageSize = 8192
                ws.resume()
                do {
                    try await send(MuseMessage(type: "hello", grant: grant), ws)
                    while !Task.isCancelled {
                        let data: Data
                        switch try await ws.receive() {
                        case .string(let text): data = Data(text.utf8)
                        case .data(let value): data = value
                        @unknown default: throw URLError(.badServerResponse)
                        }
                        guard current == epoch else { return }
                        let message = try JSONDecoder().decode(MuseMessage.self, from: data)
                        switch message.type {
                        case "ready":
                            guard message.origin == origin else { throw URLError(.badServerResponse) }
                            delay = 2
                            if pair?.authorized == true {
                                phase = .verifying
                            } else if authorizationRequest != nil {
                                phase = .authorization
                            } else {
                                link = endpointURL
                                phase = .invited
                            }
                        case "oauth-request":
                            guard pair != nil, let request = message.request,
                                  request.count == 48, let client = message.client else {
                                throw URLError(.userAuthenticationRequired)
                            }
                            authorizationRequest = request
                            authorizationClient = client
                            link = nil
                            phase = .authorization
                        case "oauth-result":
                            break
                        case "used":
                            guard var value = pair, value.authorized == true else {
                                throw URLError(.userAuthenticationRequired)
                            }
                            if !value.confirmed {
                                value.confirmed = true
                                pair = value
                                try? persist(value)
                            }
                            link = nil
                            authorizationRequest = nil
                            phase = .connected
                        case "list", "audio":
                            guard paired, phase == .connected else {
                                throw URLError(.userAuthenticationRequired)
                            }
                            let response = await library.respond(message)
                            guard current == epoch else { return }
                            try await send(response, ws)
                            if current == epoch, response.audio != nil { lastAudio = Date() }
                        default: throw URLError(.badServerResponse)
                        }
                    }
                } catch {
                    guard current == epoch, !Task.isCancelled else { return }
                    ws.cancel(with: .goingAway, reason: nil)
                    authorizationRequest = nil
                    phase = .offline
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 60)
                }
            }
        }
    }

    private func send(_ message: MuseMessage, _ ws: URLSessionWebSocketTask) async throws {
        try await ws.send(.data(JSONEncoder().encode(message)))
    }

    func approveAuthorization() {
        guard phase == .authorization, let request = authorizationRequest,
              let ws = socket, var value = pair else { return }
        value.authorized = true
        do {
            try persist(value)
        } catch {
            phase = .failed
            return
        }
        pair = value
        authorizationRequest = nil
        phase = .verifying
        Task {
            do { try await send(MuseMessage(type: "oauth-decision", request: request, allow: true), ws) }
            catch { ws.cancel(with: .goingAway, reason: nil) }
        }
    }

    func denyAuthorization() {
        guard phase == .authorization, let request = authorizationRequest, let ws = socket else { return }
        authorizationRequest = nil
        link = endpointURL
        phase = .invited
        Task {
            do { try await send(MuseMessage(type: "oauth-decision", request: request, allow: false), ws) }
            catch { ws.cancel(with: .goingAway, reason: nil) }
        }
    }

    func stop() {
        epoch = UUID()
        worker?.cancel()
        worker = nil
        let closing = socket
        socket = nil
        if pair?.authorized == true, let closing {
            Task {
                try? await send(MuseMessage(type: "revoke"), closing)
                closing.cancel(with: .goingAway, reason: nil)
            }
        } else {
            closing?.cancel(with: .goingAway, reason: nil)
        }
        connectionStartedAt = nil
        authorizationRequest = nil
        authorizationClient = ""
        link = nil
        lastAudio = nil
        if FileManager.default.fileExists(atPath: storage.path) {
            do { try FileManager.default.removeItem(at: storage) }
            catch { phase = .failed; return }
        }
        pair = nil
        phase = .idle
    }
}
