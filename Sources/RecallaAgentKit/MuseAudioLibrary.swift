import CryptoKit
import Foundation

struct MuseMessage: Codable, Sendable {
    var type: String
    var origin: String?
    var invite: String?
    var code: String?
    var grant: String?
    var request: String?
    var client: String?
    var allow: Bool?
    var after: String?
    var cursor: String?
    var limit: Int?
    var id: String?
    var offsetSeconds: Int?
    var seconds: Int?
    var audio: Data?
    var page: MusePage?
    var error: Bool?
}

struct MusePage: Codable, Sendable {
    struct Item: Codable, Sendable {
        let id: String
        let contentId: String
        let modified: String
        let created: String
        let durationSeconds: Double
        let bytes: Int
        let source: String
    }
    let recordings: [Item]
    let nextCursor: String?
}

// iPhone recording library. Never enumerate other devices or backup folders.
actor MuseAudioLibrary {
    private struct IndexedFile: Sendable {
        let url: URL
        let expectedFileSize: Int64?
        let expectedSHA256: String?
    }

    private let provider: any AgentRecordingProvider
    private let root: URL
    private let since: Date
    private var index: [String: IndexedFile] = [:]
    private var contentIDs: [String: String] = [:]
    private var rawHashes: [String: String] = [:]
    private let iso = ISO8601DateFormatter()

    init(provider: any AgentRecordingProvider, since: Date) {
        self.provider = provider
        self.root = provider.recordingRoot
        self.since = since
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    private enum Failure: Error { case unavailable }

    private static let canonicalFormat = Data([
        1, 0,                         // PCM
        1, 0,                         // mono
        128, 62, 0, 0,                // 16 kHz
        0, 125, 0, 0,                 // 32,000 bytes/s
        2, 0,                         // two-byte block alignment
        16, 0                          // 16-bit samples
    ])


    private static func append<T: FixedWidthInteger>(
        _ value: T,
        to data: inout Data
    ) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func canonicalHeader(dataSize: Int) -> Data {
        var header = Data("RIFF".utf8)
        append(UInt32(36 + dataSize), to: &header)
        header.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16), to: &header)
        header.append(canonicalFormat)
        return header
    }

    private func parseDate(_ value: String) -> Date? {
        iso.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func contentID(
        _ file: FileHandle,
        identity: String,
        position: Int,
        size: Int
    ) throws -> String {
        if let cached = contentIDs[identity] { return cached }
        var hasher = SHA256()
        hasher.update(
            data: Data("RecallaMic:canonical-pcm16:16000:1:v1\0".utf8)
        )
        var length = UInt64(size).bigEndian
        withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
        try file.seek(toOffset: UInt64(position))
        var remaining = size
        while remaining > 0 {
            guard let samples = try file.read(
                upToCount: min(remaining, 1_048_576)
            ), !samples.isEmpty else {
                throw Failure.unavailable
            }
            hasher.update(data: samples)
            remaining -= samples.count
        }
        let value = hasher.finalize()
            .map { String(format: "%02x", $0) }
            .joined()
        contentIDs[identity] = value
        return value
    }

    private func rawSHA256(
        _ file: FileHandle,
        identity: String
    ) throws -> String {
        if let cached = rawHashes[identity] { return cached }
        try file.seek(toOffset: 0)
        var hasher = SHA256()
        while true {
            let chunk = try file.read(upToCount: 1_048_576)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let value = hasher.finalize()
            .map { String(format: "%02x", $0) }
            .joined()
        rawHashes[identity] = value
        return value
    }

    private func inspect<T>(
        _ url: URL,
        source: String,
        expectedFileSize: Int64? = nil,
        expectedSHA256: String? = nil,
        _ body: (
            MusePage.Item,
            FileHandle,
            Data,
            Int
        ) throws -> T
    ) throws -> T {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var st = stat()
        guard fstat(fd, &st) == 0,
              st.st_mode & S_IFMT == S_IFREG,
              st.st_nlink == 1,
              st.st_size > 44,
              st.st_size <= Int64(UInt32.max),
              expectedFileSize == nil || st.st_size == expectedFileSize
        else {
            throw Failure.unavailable
        }
        func length(_ data: Data) -> Int {
            Int(
                UInt32(littleEndian: data.withUnsafeBytes {
                    $0.loadUnaligned(
                        fromByteOffset: 4,
                        as: UInt32.self
                    )
                })
            )
        }
        guard let riff = try file.read(upToCount: 12),
              riff.count == 12,
              riff.prefix(4) == Data("RIFF".utf8),
              riff[8..<12] == Data("WAVE".utf8),
              Int64(length(riff)) + 8 == st.st_size
        else {
            throw Failure.unavailable
        }
        let modified = Date(
            timeIntervalSince1970:
                Double(st.st_mtimespec.tv_sec)
                + Double(st.st_mtimespec.tv_nsec) / 1e9
        )
        let born = Date(
            timeIntervalSince1970:
                Double(st.st_birthtimespec.tv_sec)
                + Double(st.st_birthtimespec.tv_nsec) / 1e9
        )
        let created = st.st_birthtimespec.tv_sec == 0
            ? modified
            : born
        let identity = [
            "\(st.st_dev)",
            "\(st.st_ino)",
            "\(st.st_size)",
            "\(st.st_mtimespec.tv_sec)",
            "\(st.st_mtimespec.tv_nsec)"
        ].joined(separator: ":")
        let id = SHA256.hash(data: Data(identity.utf8))
            .map { String(format: "%02x", $0) }
            .joined()

        if let expectedSHA256 {
            let actual = try rawSHA256(file, identity: identity)
            guard actual == expectedSHA256.lowercased() else {
                throw Failure.unavailable
            }
        }

        // AVAudioRecorder may put JUNK/FLLR chunks before fmt or between fmt
        // and data. Locate chunks by their declared sizes and emit a clean
        // canonical WAV header; never forward metadata chunks to Muse.
        var position = 12
        var formatVerified = false
        for _ in 0..<64 {
            guard position + 8 <= st.st_size else { break }
            try file.seek(toOffset: UInt64(position))
            guard let chunk = try file.read(upToCount: 8),
                  chunk.count == 8 else {
                break
            }
            let size = length(chunk)
            position += 8
            guard position + size <= st.st_size else { break }
            if chunk.prefix(4) == Data("fmt ".utf8) {
                guard size == Self.canonicalFormat.count,
                      !formatVerified else {
                    throw Failure.unavailable
                }
                try file.seek(toOffset: UInt64(position))
                guard let format = try file.read(upToCount: size),
                      format == Self.canonicalFormat else {
                    throw Failure.unavailable
                }
                formatVerified = true
            }
            if chunk.prefix(4) == Data("data".utf8) {
                guard formatVerified,
                      size > 0,
                      size % 2 == 0 else {
                    throw Failure.unavailable
                }
                let contentId = try contentID(
                    file,
                    identity: identity,
                    position: position,
                    size: size
                )
                let item = MusePage.Item(
                    id: id,
                    contentId: contentId,
                    modified: iso.string(from: modified),
                    created: iso.string(from: created),
                    durationSeconds: Double(size) / 32000,
                    bytes: size + 44,
                    source: source
                )
                let result = try body(
                    item,
                    file,
                    Self.canonicalHeader(dataSize: size),
                    position
                )
                var after = stat()
                guard fstat(fd, &after) == 0,
                      after.st_dev == st.st_dev,
                      after.st_ino == st.st_ino,
                      after.st_size == st.st_size,
                      after.st_mtimespec.tv_sec
                        == st.st_mtimespec.tv_sec,
                      after.st_mtimespec.tv_nsec
                        == st.st_mtimespec.tv_nsec else {
                    throw Failure.unavailable
                }
                return result
            }
            position += size + size % 2
        }
        throw Failure.unavailable
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
            && st.st_mode & S_IFMT == S_IFDIR
    }

    private func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
            && st.st_mode & S_IFMT == S_IFREG
            && st.st_nlink == 1
    }

    private func safeBaseName(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.contains("/")
            && !value.contains("\\")
            && !value.contains("\0")
            && URL(fileURLWithPath: value).lastPathComponent == value
    }

    private func addScannedFile(
        _ url: URL,
        source: String,
        expectedFileSize: Int64? = nil,
        expectedSHA256: String? = nil,
        rows: inout [MusePage.Item],
        files: inout [String: IndexedFile]
    ) {
        guard let row = try? inspect(
            url,
            source: source,
            expectedFileSize: expectedFileSize,
            expectedSHA256: expectedSHA256,
            { item, _, _, _ in item }
        ) else {
            return
        }
        guard let created = parseDate(row.created),
              created >= since else {
            return
        }
        files[row.id] = IndexedFile(
            url: url,
            expectedFileSize: expectedFileSize,
            expectedSHA256: expectedSHA256
        )
        rows.append(row)
    }

    private func phoneFile(_ path: String) -> URL? {
        var url = root
        let parts = path.components(separatedBy: "/")
        guard let name = parts.last, name.lowercased().hasSuffix(".wav"), safeBaseName(name) else { return nil }
        for part in parts.dropLast() {
            guard safeBaseName(part) else { return nil }
            url.appendPathComponent(part)
            guard isRealDirectory(url) else { return nil }
        }
        url.appendPathComponent(name)
        return isRegularFile(url) ? url : nil
    }

    private func scan() throws -> [MusePage.Item] {
        var rows: [MusePage.Item] = []
        var files: [String: IndexedFile] = [:]
        index.removeAll()
        for item in try provider.recordings() {
            guard let url = phoneFile(item.relativePath) else { continue }
            addScannedFile(url, source: "recording", expectedFileSize: item.byteCount,
                           expectedSHA256: item.sha256, rows: &rows, files: &files)
        }
        index = files
        return rows
    }

    private func audio(
        id: String,
        offsetSeconds: Int,
        seconds: Int
    ) throws -> Data {
        guard let entry = index[id] else {
            throw Failure.unavailable
        }
        let base = root.path + "/"
        guard entry.url.path.hasPrefix(base),
              let url = phoneFile(String(entry.url.path.dropFirst(base.count))) else { throw Failure.unavailable }
        return try inspect(
            url,
            source: "recording",
            expectedFileSize: entry.expectedFileSize,
            expectedSHA256: entry.expectedSHA256
        ) { row, file, header, position in
            let start = offsetSeconds * 32000
            let size = min(seconds * 32000, row.bytes - 44 - start)
            guard row.id == id, size > 0 else {
                throw Failure.unavailable
            }
            try file.seek(toOffset: UInt64(position + start))
            guard let samples = try file.read(upToCount: size),
                  samples.count == size else {
                throw Failure.unavailable
            }
            var wav = header
            withUnsafeBytes(of: UInt32(size + 36).littleEndian) {
                wav.replaceSubrange(4..<8, with: $0)
            }
            wav.append(Data("data".utf8))
            withUnsafeBytes(of: UInt32(size).littleEndian) {
                wav.append(contentsOf: $0)
            }
            wav.append(samples)
            return wav
        }
    }

    func respond(_ m: MuseMessage) -> MuseMessage {
        var result = MuseMessage(type: "result", request: m.request)
        do {
            if m.type == "list" {
                var after = Date.distantPast
                if let text = m.after {
                    guard let date = parseDate(text) else {
                        throw Failure.unavailable
                    }
                    after = date
                }
                var rows = try scan()
                rows.removeAll {
                    guard let modified = parseDate($0.modified) else {
                        return true
                    }
                    return modified < after
                }
                rows.sort { ($0.modified, $0.id) < ($1.modified, $1.id) }
                var start = 0
                if let cursor = m.cursor {
                    guard let index = rows.firstIndex(
                        where: { $0.id == cursor }
                    ) else {
                        throw Failure.unavailable
                    }
                    start = index + 1
                }
                let end = min(
                    rows.count,
                    start + min(100, max(1, m.limit ?? 30))
                )
                result.page = MusePage(
                    recordings: Array(rows[start..<end]),
                    nextCursor: end < rows.count
                        ? rows[end - 1].id
                        : nil
                )
            } else {
                guard m.type == "audio",
                      let id = m.id,
                      let offset = m.offsetSeconds,
                      (0...135000).contains(offset),
                      let seconds = m.seconds,
                      (1...60).contains(seconds) else {
                    throw Failure.unavailable
                }
                result.audio = try audio(
                    id: id,
                    offsetSeconds: offset,
                    seconds: seconds
                )
            }
        } catch {
            result.error = true
        }
        return result
    }
}
