import AppKit
import AVFoundation
import Carbon
import CommonCrypto
import CryptoKit
import ImageIO
import LocalAuthentication
import UniformTypeIdentifiers

struct ReleaseChannel {
    let repository: String
    let installedVersion: String

    init?(repository: String?, installedVersion: String?) {
        guard let repository, let installedVersion,
              repository.wholeMatch(of: #/[A-Za-z0-9-]+/[A-Za-z0-9_.-]+/#) != nil,
              Self.components(installedVersion) != nil else { return nil }
        self.repository = repository
        self.installedVersion = installedVersion
    }

    func check() async throws -> String? {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try availableTag(in: data)
    }

    func availableTag(in data: Data) throws -> String? {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let state: String }
            let tag_name: String
            let assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.tag_name.hasPrefix("v"),
              let latest = Self.components(String(release.tag_name.dropFirst())),
              let installed = Self.components(installedVersion),
              release.assets.contains(where: { $0.name == "Shelf.zip" && $0.state == "uploaded" }) else {
            throw URLError(.cannotParseResponse)
        }
        return installed.lexicographicallyPrecedes(latest) ? release.tag_name : nil
    }

    func releasePage(tag: String) -> URL? {
        URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")
    }

    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part in
            part.wholeMatch(of: #/[0-9]+/#) == nil ? nil : Int(part)
        }
        return numbers.count == 3 ? numbers : nil
    }
}

enum ClipboardImage {
    private static let maxOriginalSize = 32 * 1024 * 1024

    static func type(of data: Data) -> NSPasteboard.PasteboardType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0, let type = CGImageSourceGetType(source) else { return nil }
        return NSPasteboard.PasteboardType(type as String)
    }

    static func capture(data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetType(source) != nil else { return nil }
        return data.count <= maxOriginalSize ? data : reducedPNG(from: source)
    }

    static func capture(file: URL) -> Data? {
        guard file.isFileURL,
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey]),
              values.isRegularFile == true, values.contentType?.conforms(to: .image) == true,
              let size = values.fileSize else { return nil }
        if size <= maxOriginalSize {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return capture(data: data)
        }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return reducedPNG(from: source)
    }

    // The still shown for a copied video file. The video itself stays where it is on disk.
    static func poster(file: URL) -> Data? {
        guard file.isFileURL,
              let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType,
              type.conforms(to: .movie) else { return nil }
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 1280, height: 1280)
        // A second in skips the black frame many videos open on.
        for seconds in [1.0, 0] {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            if let frame = try? frames.copyCGImage(at: time, actualTime: nil) { return png(frame) }
        }
        return nil
    }

    static func read(from pasteboard: NSPasteboard) -> (data: Data, name: String?, path: String?)? {
        let types = pasteboard.types ?? []
        // Finder puts the file's icon next to the file URL as TIFF. Read the file, never the icon.
        if types.contains(.fileURL) {
            let files = pasteboard.readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            for file in files {
                let name = file.deletingPathExtension().lastPathComponent
                if let image = capture(file: file) { return (image, name, nil) }
                if let still = poster(file: file) { return (still, name, file.path) }
            }
            return nil
        }
        let candidates = [.png, .tiff] + types.filter {
            $0 != .png && $0 != .tiff && UTType($0.rawValue)?.conforms(to: .image) == true
        }
        for type in candidates where types.contains(type) {
            if let data = pasteboard.data(forType: type), let image = capture(data: data) {
                return (image, nil, nil)
            }
        }
        return nil
    }

    private static func reducedPNG(from source: CGImageSource) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return png(image)
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }
}

// A saved file that no longer decodes is moved aside, so one bad file can't stop the app opening.
func readSaved<Value: Decodable>(_ type: Value.Type, from file: URL) -> Value? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    if let value = try? JSONDecoder().decode(type, from: data) { return value }
    let spare = file.appendingPathExtension("damaged")
    try? FileManager.default.removeItem(at: spare)
    try? FileManager.default.moveItem(at: file, to: spare)
    return nil
}

struct Clip: Codable, Identifiable {
    let id: UUID
    let text: String?
    let image: Data?
    let date: Date
    var pinned: Bool
    var source: String? = nil
    var imageName: String? = nil
    var filePath: String? = nil
    var screenshot: Bool? = nil
    var label: String? = nil
    var account: String? = nil
    var note: String? = nil
    var saved: ClipKind? = nil

    // A screenshot's picture stays in its file and is read when it is shown or copied.
    var picture: Data? {
        if let image { return image }
        if saved == .download, let filePath {
            let file = URL(fileURLWithPath: filePath)
            return ClipboardImage.capture(file: file) ?? ClipboardImage.poster(file: file)
        }
        guard screenshot == true, let filePath else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: filePath))
    }

    // Before 1.4 a Finder file copy saved the file's icon instead of the file: an unnamed
    // 1024-pixel square TIFF. Files copied since then carry their name.
    var isFinderIcon: Bool {
        guard source == "Finder", imageName == nil, text == nil, let image,
              image.starts(with: [0x4D, 0x4D, 0x00, 0x2A]),
              let source = CGImageSourceCreateWithData(image as CFData, nil),
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return details[kCGImagePropertyPixelWidth] as? Int == 1024 && details[kCGImagePropertyPixelHeight] as? Int == 1024
    }

    // A password or key shown from the open vault.
    var isSecret: Bool { (kind == .secret || kind == .apiKey) && text != nil }
    // The line the history keeps when a key is copied. The key itself went to the vault.
    var isKeyNote: Bool { kind == .apiKey && text == nil }

    var title: String {
        if let label { return label }
        guard let text else { return imageName ?? "Image" }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Whitespace"
        return String(line.prefix(160))
    }

    var kind: ClipKind {
        if let saved { return saved }
        if screenshot == true { return .screenshot }
        if filePath != nil { return .video }
        if image != nil { return .image }
        guard let candidate = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !candidate.contains(where: \.isWhitespace),
              let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else { return .text }
        return .link
    }

    var subtitle: String {
        if kind == .social { return text.flatMap { URL(string: $0)?.host } ?? kind.rawValue }
        if isKeyNote { return ["Saved to the vault", source].compactMap { $0 }.joined(separator: " · ") }
        if isSecret { return account ?? kind.rawValue }
        return [kind.rawValue, source].compactMap { $0 }.joined(separator: " · ")
    }
}

final class History {
    private(set) var entries: [Clip] = []
    private let file: URL
    private let limit = 100
    private let unpinnedByteLimit = 64 * 1024 * 1024

    init(file: URL) throws {
        self.file = file
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        entries = readSaved([Clip].self, from: file) ?? []
        // Those icons can't be turned back into the pictures, so they are dropped.
        entries.removeAll(where: \.isFinderIcon)
    }

    func matching(_ query: String) -> [Clip] {
        let matches = entries.filter { item in
            query.isEmpty || [item.text ?? item.title, item.source ?? ""].contains {
                $0.localizedStandardContains(query)
            }
        }
        return matches.filter(\.pinned) + matches.filter { !$0.pinned }
    }

    func capture(text: String?, image: Data?, source: String? = nil, imageName: String? = nil,
                 filePath: String? = nil) throws {
        var updated = entries
        if let index = updated.firstIndex(where: { $0.text == text && $0.image == image && $0.filePath == filePath }) {
            let item = updated.remove(at: index)
            if index == 0 && (source == nil || item.source == source) &&
                (imageName == nil || item.imageName == imageName) { return }
            updated.insert(Clip(id: item.id, text: text, image: image, date: Date(), pinned: item.pinned,
                                source: source ?? item.source, imageName: imageName ?? item.imageName, filePath: filePath), at: 0)
        } else {
            updated.insert(Clip(id: UUID(), text: text, image: image, date: Date(), pinned: false,
                                source: source, imageName: imageName, filePath: filePath), at: 0)
        }
        try save(trimmed(updated))
    }

    // Records that a key was copied, without the key, and drops any plain copy of it saved earlier.
    func note(key name: String, value: String, source: String? = nil) throws {
        var updated = entries.filter { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) != value }
        if let first = updated.first, first.isKeyNote, first.label == name { updated.removeFirst() }
        updated.insert(Clip(id: UUID(), text: nil, image: nil, date: Date(), pinned: false, source: source,
                            label: name, saved: .apiKey), at: 0)
        try save(trimmed(updated))
    }

    // Keys copied before Shelf could recognise them are still here as plain text. Each one leaves
    // only after the vault has taken it.
    func moveKeys(to stash: (_ name: String, _ key: String) throws -> Void) throws {
        for item in entries where item.saved == nil {
            guard let text = item.text, let name = APIKey.name(of: text) else { continue }
            let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            try stash(name, key)
            try note(key: name, value: key, source: item.source)
        }
    }

    func togglePin(_ id: UUID) throws {
        var updated = entries
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].pinned.toggle()
        try save(trimmed(updated))
    }

    func delete(_ id: UUID) throws {
        try save(entries.filter { $0.id != id })
    }

    func clear() throws {
        try save([])
        try? FileManager.default.removeItem(at: file.appendingPathExtension("damaged"))
    }

    private func trimmed(_ items: [Clip]) -> [Clip] {
        var count = 0
        var bytes = 0
        return items.filter { item in
            if item.pinned { return true }
            count += 1
            bytes += (item.image?.count ?? 0) + (item.text?.utf8.count ?? 0)
            return count <= limit && bytes <= unpinnedByteLimit
        }
    }

    private func save(_ updated: [Clip]) throws {
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        entries = updated
    }
}

// The screenshots macOS saves to disk. Shelf keeps its own copy of the newest ones,
// so they outlive the originals, and shows them on their own tab.
final class ScreenshotShelf {
    private struct Shot: Codable {
        let id: UUID
        let name: String
        let type: String
        let date: Date
        var pinned: Bool
    }

    private struct Index: Codable {
        var newest: Date?
        var shots: [Shot] = []
    }

    private static let mark = "com.apple.metadata:kMDItemIsScreenCapture"
    private let folder: URL
    static let limits = 1...100_000
    static let choices = [10, 20, 50, 100, 250, 500, 1_000, 2_500, 5_000, 10_000]
    private(set) var limit: Int
    private var index = Index()
    private var watcher: DispatchSourceFileSystemObject?
    private var watched: URL?
    // True when macOS won't let Shelf read the screenshot folder.
    private(set) var blocked = false

    // Where macOS is set to save screenshots. The Desktop unless the user chose somewhere else.
    static var systemFolder: URL {
        let path = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        return URL(fileURLWithPath: NSString(string: path ?? "~/Desktop").expandingTildeInPath, isDirectory: true)
    }

    init(folder: URL) throws {
        self.folder = folder
        let saved = UserDefaults.standard.integer(forKey: "screenshotLimit")
        limit = Self.limits.contains(saved) ? saved : 20
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        index = readSaved(Index.self, from: folder.appendingPathComponent("index.json")) ?? Index()
    }

    func matching(_ query: String) -> [Clip] {
        let matches = index.shots.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        return (matches.filter(\.pinned) + matches.filter { !$0.pinned }).map {
            Clip(id: $0.id, text: nil, image: nil, date: $0.date, pinned: $0.pinned,
                 imageName: $0.name, filePath: file($0).path, screenshot: true)
        }
    }

    // Copies in screenshots taken since the last look. With keeping off they are only marked as seen.
    func sync(from source: URL = ScreenshotShelf.systemFolder, keeping: Bool = true) throws {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentTypeKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: source, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else {
            blocked = FileManager.default.fileExists(atPath: source.path)
            return
        }
        blocked = false
        let seen = index.newest ?? .distantPast
        let fresh = files.compactMap { file -> (file: URL, date: Date)? in
            guard let details = try? file.resourceValues(forKeys: keys), let date = details.creationDate, date > seen,
                  details.contentType?.conforms(to: .image) == true, (details.fileSize ?? .max) <= 32 * 1024 * 1024,
                  getxattr(file.path, Self.mark, nil, 0, 0, 0) >= 0 else { return nil }
            return (file, date)
        }.sorted { $0.date < $1.date }.suffix(limit)
        guard !fresh.isEmpty else { return }

        var updated = index
        for (file, date) in fresh {
            if keeping {
                let shot = Shot(id: UUID(), name: file.deletingPathExtension().lastPathComponent,
                                type: file.pathExtension, date: date, pinned: false)
                try FileManager.default.copyItem(at: file, to: self.file(shot))
                updated.shots.insert(shot, at: 0)
            }
            updated.newest = date
        }
        try save(updated)
    }

    // Tells the caller when the screenshot folder changes. Safe to call again: it follows a new location.
    func watch(_ changed: @escaping () -> Void) {
        let source = Self.systemFolder
        guard source != watched || watcher == nil else { return }
        watcher?.cancel()
        watcher = nil
        watched = source
        let descriptor = open(source.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        // The file lands a moment after the folder changes.
        events.setEventHandler { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: changed) }
        events.setCancelHandler { close(descriptor) }
        events.resume()
        watcher = events
    }

    func togglePin(_ id: UUID) throws {
        var updated = index
        guard let position = updated.shots.firstIndex(where: { $0.id == id }) else { return }
        updated.shots[position].pinned.toggle()
        try save(updated)
    }

    func delete(_ id: UUID) throws {
        var updated = index
        updated.shots.removeAll { $0.id == id }
        try save(updated)
    }

    func clear() throws {
        try save(Index(newest: index.newest))
        // Also anything the index no longer knows about, such as copies left by a damaged index.
        for stray in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where stray.lastPathComponent != "index.json" {
            try? FileManager.default.removeItem(at: stray)
        }
    }

    // How many saved copies a smaller number would remove.
    func surplus(keeping count: Int) -> Int {
        max(0, index.shots.filter { !$0.pinned }.count - count)
    }

    // A smaller number removes the oldest unpinned copies straight away.
    func keep(_ count: Int) throws {
        let previous = limit
        limit = min(max(count, Self.limits.lowerBound), Self.limits.upperBound)
        do { try save(index) } catch { limit = previous; throw error }
        UserDefaults.standard.set(limit, forKey: "screenshotLimit")
    }

    private func file(_ shot: Shot) -> URL {
        folder.appendingPathComponent(shot.id.uuidString).appendingPathExtension(shot.type)
    }

    // Keeps pins and the newest few, up to the limit, then removes the copies that fell off. The originals are never touched.
    private func save(_ candidate: Index) throws {
        var updated = candidate
        var count = 0
        updated.shots = updated.shots.filter { shot in
            if shot.pinned { return true }
            count += 1
            return count <= limit
        }
        try JSONEncoder().encode(updated).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        let kept = Set(updated.shots.map(\.id))
        for shot in index.shots + candidate.shots where !kept.contains(shot.id) {
            try? FileManager.default.removeItem(at: file(shot))
        }
        index = updated
    }
}

// Recognises an API key by the shape its provider gives it, so a copied key can go to the vault
// instead of the plain history file.
enum APIKey {
    private static let prefixes: [(String, String)] = [
        ("sk-ant-", "Anthropic"), ("sk-proj-", "OpenAI"), ("sk-or-", "OpenRouter"),
        ("sk_live_", "Stripe"), ("sk_test_", "Stripe"), ("rk_live_", "Stripe"), ("rk_test_", "Stripe"), ("whsec_", "Stripe"),
        ("ghp_", "GitHub"), ("gho_", "GitHub"), ("ghu_", "GitHub"), ("ghs_", "GitHub"), ("ghr_", "GitHub"),
        ("github_pat_", "GitHub"), ("glpat-", "GitLab"),
        ("xoxb-", "Slack"), ("xoxp-", "Slack"), ("xoxa-", "Slack"), ("xapp-", "Slack"),
        ("cfut_", "Cloudflare"), ("cfat_", "Cloudflare"), ("cfk_", "Cloudflare"),
        ("AIza", "Google"), ("AKIA", "AWS"), ("ASIA", "AWS"), ("hf_", "Hugging Face"), ("SG.", "SendGrid"),
        ("npm_", "npm"), ("pypi-", "PyPI"), ("dckr_pat_", "Docker"), ("dop_v1_", "DigitalOcean"),
        ("gsk_", "Groq"), ("r8_", "Replicate"), ("xai-", "xAI"), ("pplx-", "Perplexity"), ("fc-", "Firecrawl"),
        ("tvly-", "Tavily"), ("pcsk_", "Pinecone"), ("sbp_", "Supabase"), ("phx_", "PostHog"),
        ("shpat_", "Shopify"), ("re_", "Resend"), ("ntn_", "Notion"), ("lin_api_", "Linear"), ("figd_", "Figma"),
        ("sk-", "OpenAI")
    ]

    // The name to save a copied key under, or nil when the text is not a key.
    static func name(of copied: String) -> String? {
        let text = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_-.".unicodeScalars.contains($0)) }
        guard plain, (20...512).contains(text.count) else { return nil }
        if text.hasPrefix("eyJ"), text.split(separator: ".").count == 3 { return "Access token" }
        // An AWS key ID is four set letters and sixteen capitals or digits, and nothing else is.
        if text.count == 20, text.hasPrefix("AKIA") || text.hasPrefix("ASIA"),
           text.allSatisfy({ $0.isUppercase || $0.isNumber }), text.contains(where: \.isNumber) { return "AWS API key" }
        if let (prefix, maker) = prefixes.first(where: { text.hasPrefix($0.0) }) {
            let rest = text.dropFirst(prefix.count)
            return rest.count >= 16 && rest.contains(where: \.isNumber) && jumbled(rest, by: 0.2) ? "\(maker) API key" : nil
        }
        guard !text.contains(".") else { return nil }
        // Cloudflare's global key is the one common key that is 37 hex characters.
        if text.count == 37, text.allSatisfy({ $0.isHexDigit && !$0.isUppercase }), jumbled(text[...], by: 0.25) {
            return "Cloudflare API key"
        }
        // Anything else has to mix capitals, small letters and digits, which leaves out file hashes and IDs.
        let mixed = text.contains(where: \.isUppercase) && text.contains(where: \.isLowercase) && text.contains(where: \.isNumber)
        return mixed && (32...200).contains(text.count) && jumbled(text[...], by: 0.3) ? "API key" : nil
    }

    // Random text keeps switching between capitals, small letters and digits. Names made of words don't.
    private static func jumbled(_ text: Substring, by share: Double) -> Bool {
        let kinds = text.filter { $0.isLetter || $0.isNumber }.map { $0.isNumber ? 0 : $0.isUppercase ? 1 : 2 }
        let switches = zip(kinds, kinds.dropFirst()).filter { $0 != $1 }.count
        return Double(switches) >= share * Double(kinds.count)
    }
}

// One thing the user saved by hand: a profile link, or a password in the vault.
struct SavedEntry: Codable, Equatable {
    var id = UUID()
    var name: String
    var account = ""
    var value: String
    var note = ""
    var date = Date()
    var apiKey: Bool? = nil

    func clip(_ kind: ClipKind) -> Clip {
        Clip(id: id, text: value, image: nil, date: date, pinned: false, label: name,
             account: account.isEmpty ? nil : account, note: note.isEmpty ? nil : note, saved: kind)
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || [name, account, note].contains { $0.localizedStandardContains(query) }
    }
}

// The newest files in the Downloads folder. Nothing is copied or stored: the tab is a live view,
// and Copy puts the file itself on the clipboard.
final class RecentDownloads {
    private let folder: URL
    private let limit = 30
    private let unfinished: Set<String> = ["download", "crdownload", "part", "partial", "tmp"]
    // True when macOS won't let Shelf read the folder.
    private(set) var blocked = false

    init(folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]) {
        self.folder = folder
    }

    func matching(_ query: String) -> [Clip] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .fileSizeKey, .isDirectoryKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else {
            blocked = FileManager.default.fileExists(atPath: folder.path)
            return []
        }
        blocked = false
        return files.compactMap { file -> Clip? in
            let name = file.lastPathComponent
            guard !unfinished.contains(file.pathExtension.lowercased()),
                  query.isEmpty || name.localizedStandardContains(query),
                  let details = try? file.resourceValues(forKeys: keys),
                  let date = details.addedToDirectoryDate ?? details.creationDate else { return nil }
            let size = details.isDirectory == true ? "Folder"
                : ByteCountFormatter.string(fromByteCount: Int64(details.fileSize ?? 0), countStyle: .file)
            return Clip(id: Self.id(for: file), text: nil, image: nil, date: date, pinned: false, source: size,
                        imageName: name, filePath: file.path, saved: .download)
        }.sorted { $0.date > $1.date }.prefix(limit).map { $0 }
    }

    // The same file keeps the same id, so the selection survives a refresh.
    private static func id(for file: URL) -> UUID {
        let hash = Array(SHA256.hash(data: Data(file.path.utf8)).prefix(16))
        return UUID(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                           hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
    }
}

// The user's own profile links, kept in a plain file: they are public addresses.
final class SocialLinks {
    private(set) var entries: [SavedEntry] = []
    private let file: URL

    init(file: URL) throws {
        self.file = file
        entries = readSaved([SavedEntry].self, from: file) ?? []
    }

    func matching(_ query: String) -> [Clip] {
        entries.filter { $0.matches(query) || $0.value.localizedStandardContains(query) }.map { $0.clip(.social) }
    }

    func put(_ entry: SavedEntry) throws {
        var updated = entries
        if let position = updated.firstIndex(where: { $0.id == entry.id }) {
            updated[position] = entry
        } else {
            updated.append(entry)
        }
        try save(updated)
    }

    func delete(_ id: UUID) throws {
        try save(entries.filter { $0.id != id })
    }

    private func save(_ updated: [SavedEntry]) throws {
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        entries = updated
    }
}

// Passwords and private notes, in one file on this Mac. The file is encrypted to a key that lives in
// the Secure Enclave and only works after Touch ID or the Mac's password, so the lock is the chip's,
// not a check in this app. Saving uses the public half of the key and needs no unlock.
final class Vault {
    enum Failure: LocalizedError {
        case noSecureEnclave, locked, damaged, wrongPassword

        var errorDescription: String? {
            switch self {
            case .noSecureEnclave: return "This Mac has no Secure Enclave, so the vault can't be locked."
            case .locked: return "Unlock the vault first."
            case .damaged: return "The vault file can't be read."
            case .wrongPassword: return "That password doesn't open this backup, or the file is damaged."
            }
        }
    }

    // The Secure Enclave key, as the blob only this Mac's chip can use.
    private struct Lock: Codable {
        let key: Data
    }

    struct Opened {
        let entries: [SavedEntry]
        fileprivate let key: Data?
        // How many waiting keys were read into entries.
        fileprivate var taken = 0
    }

    private struct Sealed: Codable {
        let sender: Data
        let box: Data
    }

    private let folder: URL
    private let presence: SecAccessControlCreateFlags
    private var entries: [SavedEntry]?
    // The key that decrypted the vault. Saves go to this key and no other, so swapping the key
    // file on disk can't redirect what is saved next to somebody else's key.
    private var key: Data?

    private var lockFile: URL { folder.appendingPathComponent("vault.key") }
    private var sealedFile: URL { folder.appendingPathComponent("vault.sealed") }
    // Keys copied while the vault was locked, each sealed on its own, waiting for the next unlock.
    private var waitingFile: URL { folder.appendingPathComponent("vault.waiting") }
    var isLocked: Bool { entries == nil }
    var isEmpty: Bool { !FileManager.default.fileExists(atPath: sealedFile.path) }

    init(folder: URL, presence: SecAccessControlCreateFlags = .userPresence) {
        self.folder = folder
        self.presence = presence
    }

    func matching(_ query: String) -> [Clip] {
        (entries ?? []).filter { $0.matches(query) }.map { $0.clip($0.apiKey == true ? .apiKey : .secret) }
    }

    func entry(_ id: UUID) -> SavedEntry? {
        entries?.first { $0.id == id }
    }

    // Decrypts the vault. This is the call that shows Touch ID, so run it off the main thread
    // and hand the result to accept(_:).
    func open(reason: String) throws -> Opened {
        let waiting = readSaved([Sealed].self, from: waitingFile) ?? []
        if isEmpty && waiting.isEmpty { return Opened(entries: [], key: nil) }
        guard SecureEnclave.isAvailable else { throw Failure.noSecureEnclave }
        let sealed = try? JSONDecoder().decode(Sealed.self, from: Data(contentsOf: sealedFile))
        guard let lock = try? JSONDecoder().decode(Lock.self, from: Data(contentsOf: lockFile)),
              isEmpty || sealed != nil else {
            throw Failure.damaged
        }
        let context = LAContext()
        context.localizedReason = reason
        // Ask for Touch ID or the Mac password here too, whatever the key on disk claims to need,
        // so a swapped-in key can't make the vault open without asking.
        if !presence.isEmpty {
            let asked = DispatchSemaphore(value: 0)
            var refusal: Error?
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { passed, error in
                if !passed { refusal = error ?? Failure.locked }
                asked.signal()
            }
            asked.wait()
            if let refusal { throw refusal }
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: lock.key,
                                                                 authenticationContext: context)
        func plain(_ sealed: Sealed) throws -> Data {
            let secret = try key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: sealed.sender))
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed.box), using: Self.cipherKey(secret))
        }
        var entries = try sealed.map { try JSONDecoder().decode([SavedEntry].self, from: plain($0)) } ?? []
        // A waiting key that this vault's key can't open was not sealed for it, and is dropped.
        for arrived in waiting.compactMap({ try? JSONDecoder().decode(SavedEntry.self, from: plain($0)) })
        where !entries.contains(where: { $0.value == arrived.value }) {
            entries.append(arrived)
        }
        // With no vault file yet, the key on disk has only ever sealed waiting keys. It could have been
        // planted, so the vault's first save gets a new key instead.
        return Opened(entries: entries, key: isEmpty ? nil : lock.key, taken: waiting.count)
    }

    func accept(_ opened: Opened) {
        entries = opened.entries
        key = opened.key
        // The waiting keys leave their file only once the vault holding them is saved.
        guard opened.taken > 0, (try? save(opened.entries)) != nil else { return }
        let left = Array((readSaved([Sealed].self, from: waitingFile) ?? []).dropFirst(opened.taken))
        if left.isEmpty {
            try? FileManager.default.removeItem(at: waitingFile)
        } else {
            try? JSONEncoder().encode(left).write(to: waitingFile, options: .atomic)
        }
    }

    // Takes a key the moment it is copied. An open vault saves it. A locked one seals it to the
    // vault's key, which needs no Touch ID, and it joins the vault at the next unlock.
    func stash(_ entry: SavedEntry) throws {
        if let entries {
            if !entries.contains(where: { $0.value == entry.value }) { try save(entries + [entry]) }
            return
        }
        guard SecureEnclave.isAvailable else { throw Failure.noSecureEnclave }
        var waiting = readSaved([Sealed].self, from: waitingFile) ?? []
        let key: Data
        if isEmpty && waiting.isEmpty {
            key = try newKey()
        } else if let lock = try? JSONDecoder().decode(Lock.self, from: Data(contentsOf: lockFile)) {
            key = lock.key
        } else {
            throw Failure.damaged
        }
        waiting.append(try Self.seal(JSONEncoder().encode(entry), to: key))
        try JSONEncoder().encode(waiting).write(to: waitingFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: waitingFile.path)
    }

    private static func seal(_ plain: Data, to key: Data) throws -> Sealed {
        let receiver = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: key).publicKey
        // A fresh sender key each time, so no two saved files share an encryption key.
        let sender = P256.KeyAgreement.PrivateKey()
        let secret = try sender.sharedSecretFromKeyAgreement(with: receiver)
        guard let box = try AES.GCM.seal(plain, using: cipherKey(secret)).combined else { throw Failure.damaged }
        return Sealed(sender: sender.publicKey.x963Representation, box: box)
    }

    func lock() {
        entries = nil
        key = nil
    }

    func put(_ entry: SavedEntry) throws {
        guard var updated = entries else { throw Failure.locked }
        if let position = updated.firstIndex(where: { $0.id == entry.id }) {
            updated[position] = entry
        } else {
            updated.append(entry)
        }
        try save(updated)
    }

    func delete(_ id: UUID) throws {
        guard let entries else { throw Failure.locked }
        try save(entries.filter { $0.id != id })
    }

    private func save(_ updated: [SavedEntry]) throws {
        // An empty vault always gets a new key, never one that was already lying on disk.
        let key = try self.key ?? newKey()
        let sealed = try Self.seal(JSONEncoder().encode(updated), to: key)
        // The key file is written back too, in case it was swapped or removed while the vault was open.
        try JSONEncoder().encode(Lock(key: key)).write(to: lockFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lockFile.path)
        try JSONEncoder().encode(sealed).write(to: sealedFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sealedFile.path)
        entries = updated
        self.key = key
    }

    private func newKey() throws -> Data {
        guard SecureEnclave.isAvailable else { throw Failure.noSecureEnclave }
        var failure: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                           presence.union(.privateKeyUsage), &failure) else {
            throw failure?.takeRetainedValue() ?? Failure.noSecureEnclave
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access).dataRepresentation
        try JSONEncoder().encode(Lock(key: key)).write(to: lockFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lockFile.path)
        return key
    }

    // Adds a backup's items, replacing any that are already here.
    func merge(_ incoming: [SavedEntry]) throws {
        guard var updated = entries else { throw Failure.locked }
        for entry in incoming {
            if let position = updated.firstIndex(where: { $0.id == entry.id }) {
                updated[position] = entry
            } else {
                updated.append(entry)
            }
        }
        try save(updated)
    }

    // A backup is locked with a password instead of this Mac's chip, so it can be restored anywhere.
    private struct Backup: Codable {
        var version = 1
        let salt: Data
        let rounds: UInt32
        let box: Data
    }

    static let shortestBackupPassword = 8

    static func backup(_ entries: [SavedEntry], password: String) throws -> Data {
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess,
              let box = try AES.GCM.seal(JSONEncoder().encode(entries),
                                         using: backupKey(password, salt: salt, rounds: 600_000)).combined else {
            throw Failure.damaged
        }
        return try JSONEncoder().encode(Backup(salt: salt, rounds: 600_000, box: box))
    }

    static func restore(_ data: Data, password: String) throws -> [SavedEntry] {
        // The limits stop a doctored file from tying the Mac up for hours.
        guard let backup = try? JSONDecoder().decode(Backup.self, from: data), backup.version == 1,
              backup.salt.count == 16, (100_000...5_000_000).contains(backup.rounds) else { throw Failure.damaged }
        guard let plain = try? AES.GCM.open(AES.GCM.SealedBox(combined: backup.box),
                                            using: backupKey(password, salt: backup.salt, rounds: backup.rounds)),
              let entries = try? JSONDecoder().decode([SavedEntry].self, from: plain) else { throw Failure.wrongPassword }
        return entries
    }

    // PBKDF2 makes each password guess slow, which is what protects a backup that leaves this Mac.
    private static func backupKey(_ password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        var key = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { salt in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                                 salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count)
        }
        guard status == kCCSuccess else { throw Failure.damaged }
        return SymmetricKey(data: key)
    }

    private static func cipherKey(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(),
                                       sharedInfo: Data("ClipShelf vault 1".utf8), outputByteCount: 32)
    }
}

final class HistoryPanel: NSPanel {
    var hidden: (() -> Void)?

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        hidden?()
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }
}

final class ClipShelf: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private enum Row {
        case heading(String)
        case clip(Clip)

        var item: Clip? {
            guard case let .clip(clip) = self else { return nil }
            return clip
        }
    }

    private let pasteboard = NSPasteboard.general
    private var changeCount = NSPasteboard.general.changeCount
    private var history: History?
    private var shots: ScreenshotShelf?
    private var socials: SocialLinks?
    private let downloads = RecentDownloads()
    private var vault: Vault?
    private var authenticating = false
    private var copiedSecret: Int?
    private var rows: [Row] = []
    private var filter = ClipFilter.all
    private var paused = false
    private var skipNext = false
    private var isUpdating = false
    private let releaseChannel = ReleaseChannel(
        repository: Bundle.main.object(forInfoDictionaryKey: "ClipShelfReleaseRepository") as? String,
        installedVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    )
    private var previousApp: NSRunningApplication?
    private var hotkey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var timer: Timer?
    private var keyMonitor: Any?
    private var ignoredApps = Set(UserDefaults.standard.stringArray(forKey: "ignoredApps") ?? [])
    private var lastExternalApp = NSWorkspace.shared.frontmostApplication
    private var activationObserver: NSObjectProtocol?
    private var lastActivation = ProcessInfo.processInfo.systemUptime
    private let appID = Bundle.main.bundleIdentifier
    private let window = HistoryPanel(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel, .fullSizeContentView],
        backing: .buffered, defer: false
    )
    private let shelf = ShelfView()
    private var search: NSTextField { shelf.search }
    private var table: NSTableView { shelf.table }
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let ignoredTypes = Set([
        "org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType",
        "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
        "net.antelle.keeweb"
    ])

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            history = try History(file: support.appendingPathComponent("ClipShelf/history.json"))
            shots = try ScreenshotShelf(folder: support.appendingPathComponent("ClipShelf/Screenshots"))
            socials = try SocialLinks(file: support.appendingPathComponent("ClipShelf/socials.json"))
            vault = Vault(folder: support.appendingPathComponent("ClipShelf"))
            if let vault {
                try? history?.moveKeys { name, key in try vault.stash(SavedEntry(name: name, value: key, apiKey: true)) }
            }
        } catch {
            NSApp.presentError(error)
            NSApp.terminate(nil)
            return
        }

        buildWindow()
        buildMenu()
        registerShortcut()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != self.appID else { return }
            self.lastExternalApp = app
            self.lastActivation = ProcessInfo.processInfo.systemUptime
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow, self.window.attachedSheet == nil else { return event }
            if event.keyCode == 53 {
                self.window.orderOut(nil)
                return nil
            }
            guard event.keyCode == 36 || event.keyCode == 76 else { return event }
            if event.modifierFlags.contains(.option) {
                self.useSelected(paste: true)
            } else if self.window.firstResponder === self.table {
                self.copySelected()
            } else {
                return event
            }
            return nil
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            self?.readClipboard()
        }
        showHistory()
    }

    private func buildWindow() {
        window.title = "Shelf"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.delegate = self
        window.contentMinSize = NSSize(width: 770, height: 440)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .transient]
        window.contentView = shelf
        window.center()

        search.delegate = self
        shelf.clearSearch.target = self
        shelf.clearSearch.action = #selector(clearSearch)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(copyClickedRow)
        for button in shelf.filters {
            button.target = self
            button.action = #selector(changeFilter(_:))
        }
        // The vault locks whenever the panel goes away, and the panel never reopens on it.
        window.hidden = { [weak self] in
            guard let self, !self.authenticating else { return }
            self.vault?.lock()
            guard self.filter == .vault else { return }
            // Whatever was copied while the vault was open is counted as seen, so the next
            // clipboard check can't file it in the history.
            self.changeCount = self.pasteboard.changeCount
            // Reloading drops the passwords the list and preview were still holding.
            self.filter = .all
            self.reload()
        }
        shelf.add.target = self
        shelf.add.action = #selector(addEntry)
        shelf.unlock.target = self
        shelf.unlock.action = #selector(unlockVault)
        shelf.finder.target = self
        shelf.finder.action = #selector(showSelectedInFinder)
        shelf.edit.target = self
        shelf.edit.action = #selector(editSelected)
        shelf.keep.target = self
        shelf.keep.action = #selector(showKeepChoices(_:))
        shelf.copy.target = self
        shelf.copy.action = #selector(copySelected)
        shelf.pin.target = self
        shelf.pin.action = #selector(toggleSelectedPin)
        shelf.delete.target = self
        shelf.delete.action = #selector(deleteSelected)
    }

    private func buildMenu() {
        statusItem.button?.title = paused ? "Shelf ⏸" : "Shelf"
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        add("Show Clipboard History", #selector(showHistory))
        menu.addItem(.separator())
        add(paused ? "Resume Capture" : "Pause Capture", #selector(togglePause))
        add(skipNext ? "Cancel Skip" : "Skip Next Copy", #selector(toggleSkip))
        add("Manage App Exclusions…", #selector(manageExclusions))
        add("Screenshots to Keep…", #selector(chooseScreenshotLimit))
        add("Back Up Vault…", #selector(backUpVault))
        add("Restore Vault…", #selector(restoreVault))
        add("Clear All History…", #selector(clearHistory))
        menu.addItem(.separator())
        let updateTitle = releaseChannel == nil ? "Update Shelf…" : "Check for Updates…"
        let updateItem = menu.addItem(
            withTitle: isUpdating ? "Checking or building update…" : updateTitle,
            action: #selector(updateClipShelf), keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = !isUpdating
        let quit = menu.addItem(withTitle: "Quit Shelf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        quit.isEnabled = !isUpdating
        statusItem.menu = menu
    }

    @objc private func updateClipShelf() {
        guard !isUpdating else { return }
        if let releaseChannel {
            checkForRelease(on: releaseChannel)
            return
        }
        let source = (Bundle.main.object(forInfoDictionaryKey: "ClipShelfSourceDirectory") as? String)
            .map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/ClipShelf")
        let script = source.appendingPathComponent("build.sh")
        guard FileManager.default.isReadableFile(atPath: script.path) else {
            showUpdateMessage("Shelf source is unavailable", detail: "The build script is missing at \(script.path).")
            return
        }
        let destination = Bundle.main.bundleURL.path
        let build = Process()
        let output = Pipe()
        build.executableURL = URL(fileURLWithPath: "/bin/zsh")
        build.arguments = [script.path, destination]
        build.standardOutput = output
        build.standardError = output

        do {
            try build.run()
        } catch {
            showUpdateMessage("Couldn’t start the update", detail: error.localizedDescription)
            return
        }
        isUpdating = true
        buildMenu()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let log = output.fileHandleForReading.readDataToEndOfFile()
            build.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isUpdating = false
                self.buildMenu()
                if build.terminationStatus == 0 {
                    self.reopenAfterUpdate(destination)
                } else {
                    let detail = String(decoding: log.suffix(2000), as: UTF8.self)
                    self.showUpdateMessage("Couldn’t build the update", detail: detail)
                }
            }
        }
    }

    private func checkForRelease(on channel: ReleaseChannel) {
        isUpdating = true
        buildMenu()
        Task { @MainActor in
            defer {
                isUpdating = false
                buildMenu()
            }
            do {
                guard let tag = try await channel.check(), let page = channel.releasePage(tag: tag) else {
                    showUpdateMessage("You’re up to date", detail: "Shelf \(channel.installedVersion) is installed.")
                    return
                }
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Shelf \(tag.dropFirst()) is available"
                alert.informativeText = "Open GitHub to download the new version."
                alert.addButton(withTitle: "Open Release")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    if !NSWorkspace.shared.open(page) {
                        showUpdateMessage("Couldn’t open the browser", detail: page.absoluteString)
                    }
                }
            } catch {
                showUpdateMessage("Couldn’t check for updates", detail: error.localizedDescription)
            }
        }
    }

    private func reopenAfterUpdate(_ destination: String) {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/zsh")
        launcher.arguments = ["-c", """
            for attempt in {1..100}; do
                if ! kill -0 "$1" 2>/dev/null; then
                    exec /usr/bin/open "$2"
                fi
                /bin/sleep 0.1
            done
            """, "reopen-clipshelf", String(ProcessInfo.processInfo.processIdentifier), destination]
        do {
            try launcher.run()
            NSApp.terminate(nil)
        } catch {
            showUpdateMessage("Update installed", detail: "Quit Shelf and reopen it to use the new build.")
        }
    }

    private func showUpdateMessage(_ title: String, detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    private func registerShortcut() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<ClipShelf>.fromOpaque(context).takeUnretainedValue()
            app.showHistory()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        if result == noErr {
            let identity = EventHotKeyID(signature: 0x43534C46, id: 1)
            RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(cmdKey | shiftKey), identity,
                                GetApplicationEventTarget(), 0, &hotkey)
        }
    }

    private func readClipboard() {
        let observed = pasteboard.changeCount
        guard observed != changeCount else { return }
        changeCount = observed
        // Anything copied out of the open vault must not land in the plain history file.
        guard !(filter == .vault && window.isVisible) else { return }
        guard !paused else { return }
        if skipNext {
            toggleSkip()
            return
        }
        // Polling has no authoritative source-app field. Skip ambiguous app-switch copies.
        guard ProcessInfo.processInfo.systemUptime - lastActivation > 0.45 || ignoredApps.isEmpty,
              !ignoredApps.contains(lastExternalApp?.bundleIdentifier ?? "") else { return }
        let types = pasteboard.types ?? []
        guard ignoredTypes.isDisjoint(with: types.map(\.rawValue)) else { return }

        let image = ClipboardImage.read(from: pasteboard)
        guard image != nil || !types.contains(.fileURL) else { return }
        let rawText = image == nil ? pasteboard.string(forType: .string) ?? pasteboard.string(forType: .URL) : nil
        let text = rawText.flatMap { !$0.isEmpty && $0.utf8.count <= 256_000 ? $0 : nil }
        guard pasteboard.changeCount == observed, text != nil || image != nil else { return }
        let source = ProcessInfo.processInfo.systemUptime - lastActivation > 0.45 ? lastExternalApp?.localizedName : nil
        // A copied API key goes to the vault. The history only records that one was copied.
        if let text, let name = APIKey.name(of: text) {
            let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            update {
                try vault?.stash(SavedEntry(name: name, value: key, apiKey: true))
                try history?.note(key: name, value: key, source: source)
            }
            return
        }
        update {
            try history?.capture(text: text, image: image?.data, source: source, imageName: image?.name,
                                 filePath: image?.path)
        }
    }

    private func readScreenshots() {
        shots?.watch { [weak self] in self?.readScreenshots() }
        update { try shots?.sync(keeping: !paused) }
    }

    @objc private func showHistory() {
        readScreenshots()
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = app
        }
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
           !window.isVisible || window.screen != screen {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(
                x: frame.midX - window.frame.width / 2,
                y: frame.midY - window.frame.height / 2
            ))
        }
        reload()
        if window.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 1
            window.makeKeyAndOrderFront(nil)
        } else {
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }
        window.makeFirstResponder(search)
        if let editor = search.currentEditor() as? NSTextView {
            editor.insertionPointColor = ShelfColor.accent
            editor.selectAll(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Touch ID takes the keyboard while it asks. The panel waits for it.
        if window.attachedSheet == nil && !authenticating {
            window.orderOut(nil)
        }
    }

    @objc private func changeFilter(_ sender: NSButton) {
        guard let selectedFilter = ClipFilter(rawValue: sender.tag) else { return }
        if filter == .vault && selectedFilter != .vault {
            vault?.lock()
            changeCount = pasteboard.changeCount
        }
        filter = selectedFilter
        reload()
        window.makeFirstResponder(search)
        if filter == .vault { unlockVault() }
    }

    @objc private func unlockVault() {
        guard let vault, vault.isLocked, !authenticating else { return }
        authenticating = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try vault.open(reason: "open your Shelf vault") }
            DispatchQueue.main.async {
                guard let self else { return }
                self.authenticating = false
                if case .success(let entries) = result, self.filter == .vault { vault.accept(entries) }
                self.window.makeKeyAndOrderFront(nil)
                self.reload()
                self.window.makeFirstResponder(self.search)
                if case .failure(let error) = result {
                    self.shelf.status.stringValue = error is Vault.Failure ? error.localizedDescription : "The vault stayed locked"
                    self.shelf.status.toolTip = error.localizedDescription
                }
            }
        }
    }

    @objc private func showSelectedInFinder() {
        guard let path = selected?.filePath, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        window.orderOut(nil)
    }

    @objc private func addEntry() {
        askEntry(nil, secret: filter == .vault)
    }

    @objc private func editSelected() {
        guard let item = selected else { return }
        if item.isSecret, let entry = vault?.entry(item.id) {
            askEntry(entry, secret: true)
        } else if item.kind == .social, let entry = socials?.entries.first(where: { $0.id == item.id }) {
            askEntry(entry, secret: false)
        }
    }

    private func askEntry(_ existing: SavedEntry?, secret: Bool) {
        func field(_ placeholder: String, _ value: String?, hidden: Bool = false) -> NSTextField {
            let field = hidden ? NSSecureTextField() : NSTextField()
            field.placeholderString = placeholder
            field.stringValue = value ?? ""
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            return field
        }
        let key = existing?.apiKey == true
        let name = field(key ? "Name, such as Cloudflare" : secret ? "Name, such as Gmail" : "Name, such as Instagram", existing?.name)
        let account = field(key ? "Project or client" : existing == nil ? "Username, email or project" : "Username or email",
                            existing?.account)
        let value = field(key ? "API key" : !secret ? "Link to your profile" : existing == nil ? "Password or API key" : "Password",
                          existing?.value, hidden: secret)
        let note = field(key ? "What this key is for" : "Notes", existing?.note)
        let fields = secret ? [name, account, value, note] : [name, value]
        let form = NSStackView(views: fields)
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 8
        form.frame = NSRect(x: 0, y: 0, width: 300, height: CGFloat(fields.count) * 30 - 8)
        for (field, next) in zip(fields, fields.dropFirst()) { field.nextKeyView = next }

        let alert = NSAlert()
        alert.messageText = existing.map { "Edit \($0.name)" } ?? (secret ? "Add to the vault" : "Add a profile link")
        alert.informativeText = secret
            ? "Kept encrypted on this Mac only. It opens with Touch ID or your Mac password."
            : "Save a link once, then copy it from the Socials tab."
        alert.accessoryView = form
        if secret { alert.window.sharingType = .none }
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            var entry = existing ?? SavedEntry(name: "", value: "")
            entry.name = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.account = account.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.note = note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let link = value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.value = secret ? value.stringValue : link.isEmpty || link.contains("://") ? link : "https://" + link
            if secret, APIKey.name(of: entry.value) != nil { entry.apiKey = true }
            guard !entry.name.isEmpty, !entry.value.isEmpty else {
                self.shelf.status.stringValue = "Not saved: it needs a name and a \(secret ? "password" : "link")"
                return
            }
            self.update { try secret ? self.vault?.put(entry) : self.socials?.put(entry) }
        }
    }

    @objc private func clearSearch() {
        search.stringValue = ""
        search.currentEditor()?.string = ""
        reload()
        window.makeFirstResponder(search)
    }

    private func reload() {
        let selectedID = selected?.id
        // While the vault is on screen the panel stays out of screenshots and screen sharing.
        window.sharingType = filter == .vault ? .none : .readOnly
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        shelf.clearSearch.isHidden = search.stringValue.isEmpty
        let matches: [Clip]
        switch filter {
        case .screenshots: matches = shots?.matching(query) ?? []
        case .downloads: matches = downloads.matching(query)
        case .socials: matches = socials?.matching(query) ?? []
        case .vault: matches = vault?.matching(query) ?? []
        default: matches = history?.matching(query).filter(filter.includes) ?? []
        }
        let pinned = matches.filter(\.pinned)
        let recent = matches.filter { !$0.pinned }
        rows = []
        if !pinned.isEmpty { rows += [.heading("Pinned")] + pinned.map(Row.clip) }
        if [.downloads, .socials, .vault].contains(filter) {
            rows = matches.map(Row.clip)
        } else if !recent.isEmpty {
            rows += [.heading("Recent")] + recent.map(Row.clip)
        }
        table.reloadData()

        if let row = selectedID.flatMap({ id in rows.firstIndex { $0.item?.id == id } }) ??
            rows.firstIndex(where: { $0.item != nil }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
        updatePreview()
        let message = paused ? "Capture paused" : skipNext ? "Next copy will be skipped" : nil
        shelf.showResults(count: matches.count, filter: filter, searching: !query.isEmpty, message: message,
                          hotkey: hotkey != nil, keeping: shots?.limit,
                          locked: filter == .vault && vault?.isLocked != false, blocked: filter == .downloads ? downloads.blocked : filter == .screenshots && shots?.blocked == true)
    }

    private var selected: Clip? {
        guard rows.indices.contains(table.selectedRow) else { return nil }
        return rows[table.selectedRow].item
    }

    private func updatePreview() {
        shelf.showPreview(selected)
    }

    private func update(_ action: () throws -> Void) {
        do {
            try action()
            if window.isVisible { reload() }
        } catch {
            shelf.status.stringValue = "Couldn’t save history"
            shelf.status.toolTip = error.localizedDescription
        }
    }

    func controlTextDidChange(_ notification: Notification) { reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let step = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            var row = table.selectedRow + step
            while rows.indices.contains(row) && rows[row].item == nil { row += step }
            if rows.indices.contains(row) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                table.scrollRowToVisible(row)
            }
        case #selector(NSResponder.insertNewline(_:)): copySelected()
        case #selector(NSResponder.cancelOperation(_:)): window.orderOut(nil)
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].item != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows[row].item == nil ? 24 : 42
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ShelfRowBackground()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let title):
            return ShelfClipRow.heading(title)
        case .clip(let clip):
            let minutes = max(0, Int(Date().timeIntervalSince(clip.date) / 60))
            let time: String
            switch minutes {
            case 0: time = "Now"
            case 1..<60: time = "\(minutes)m"
            case 60..<1440: time = "\(minutes / 60)h"
            default: time = clip.date.formatted(.dateTime.month(.abbreviated).day())
            }
            return ShelfClipRow(clip, time: clip.kind == .social || clip.isSecret ? "" : time)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updatePreview() }

    @objc private func copyClickedRow() {
        guard rows.indices.contains(table.clickedRow), rows[table.clickedRow].item != nil else { return }
        copySelected()
    }

    @objc private func copySelected() { useSelected(paste: false) }

    private func useSelected(paste: Bool) {
        guard let item = selected else { return }
        if paste && !AXIsProcessTrusted() {
            let alert = NSAlert()
            alert.messageText = "Allow direct paste"
            alert.informativeText = "In System Settings → Privacy & Security → Accessibility, enable Shelf for direct paste. You can also copy the item and paste it yourself."
            alert.addButton(withTitle: "Copy Item")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.copySelected() }
            }
            return
        }
        if item.isKeyNote {
            search.stringValue = ""
            shelf.filters[ClipFilter.vault.rawValue].performClick(nil)
            return
        }
        let target = previousApp
        if paste && (target == nil || target?.isTerminated == true) {
            shelf.status.stringValue = "No destination app"
            return
        }
        if item.isSecret, let text = item.text {
            // A password stays on this Mac (no Universal Clipboard) and goes on in one piece with the
            // mark that tells other clipboard managers to leave it alone.
            pasteboard.prepareForNewContents(with: .currentHostOnly)
            let entry = NSPasteboardItem()
            entry.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            entry.setString(text, forType: .string)
            pasteboard.writeObjects([entry])
        } else {
            pasteboard.clearContents()
            if let text = item.text { pasteboard.setString(text, forType: .string) }
        }
        // A video goes back as the file itself, or as its still if the file has gone.
        if item.kind == .video || item.kind == .download, let path = item.filePath,
           FileManager.default.fileExists(atPath: path) {
            pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
        } else if let data = item.picture, let type = ClipboardImage.type(of: data) {
            pasteboard.setData(data, forType: type)
            if type != .png, type != .tiff, let tiff = NSImage(data: data)?.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }
        changeCount = pasteboard.changeCount
        copiedSecret = item.isSecret ? changeCount : nil
        if let copiedSecret {
            DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
                if self?.copiedSecret == copiedSecret { self?.clearCopiedSecret() }
            }
        }
        window.orderOut(nil)
        if target?.isActive == false { target?.activate(options: []) }
        guard paste, let target else { return }
        let expectedCount = changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
                  self?.pasteboard.changeCount == expectedCount else { return }
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: isDown)
                event?.flags = .maskCommand
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    // Takes a copied password back off the clipboard, unless something else has replaced it.
    private func clearCopiedSecret() {
        guard let copied = copiedSecret else { return }
        copiedSecret = nil
        guard pasteboard.changeCount == copied else { return }
        pasteboard.clearContents()
        changeCount = pasteboard.changeCount
    }

    func applicationWillTerminate(_ notification: Notification) { clearCopiedSecret() }

    @objc private func toggleSelectedPin() {
        guard let item = selected, item.saved == nil else { return }
        update { try item.screenshot == true ? shots?.togglePin(item.id) : history?.togglePin(item.id) }
    }

    @objc private func deleteSelected() {
        guard let item = selected else { return }
        switch item.kind {
        case .screenshot: update { try shots?.delete(item.id) }
        case .social: update { try socials?.delete(item.id) }
        case .secret, .apiKey where item.isSecret:
            let alert = NSAlert()
            alert.messageText = "Delete \(item.title) from the vault?"
            alert.informativeText = "It can't be brought back."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Delete")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.update { try self?.vault?.delete(item.id) } }
            }
        default: update { try history?.delete(item.id) }
        }
    }

    @objc private func togglePause() {
        paused.toggle()
        buildMenu()
        reload()
    }

    @objc private func toggleSkip() {
        skipNext.toggle()
        buildMenu()
        reload()
    }

    @objc private func manageExclusions() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "App exclusions"
        alert.informativeText = "Enter bundle IDs separated by commas. App detection uses the foreground app. Pause capture before copying secrets."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.stringValue = ignoredApps.sorted().joined(separator: ", ")
        field.placeholderString = lastExternalApp?.bundleIdentifier ?? "com.example.app"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ignoredApps = Set(field.stringValue.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty })
        UserDefaults.standard.set(ignoredApps.sorted(), forKey: "ignoredApps")
    }

    @objc private func showKeepChoices(_ sender: NSView) {
        guard let shots else { return }
        let menu = NSMenu()
        // A number typed under Other is listed too, so the current choice always has its tick.
        for count in Set(ScreenshotShelf.choices + [shots.limit]).sorted() {
            let item = menu.addItem(withTitle: count.formatted(), action: #selector(keepPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = count
            item.state = count == shots.limit ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Other…", action: #selector(chooseScreenshotLimit), keyEquivalent: "").target = self
        menu.popUp(positioning: menu.item(withTag: shots.limit), at: NSPoint(x: 0, y: sender.bounds.midY), in: sender)
    }

    @objc private func keepPicked(_ sender: NSMenuItem) { keepScreenshots(sender.tag) }

    private func keepScreenshots(_ count: Int) {
        guard let shots, count != shots.limit else { return }
        let surplus = shots.surplus(keeping: count)
        guard surplus > 0 else {
            update { try shots.keep(count) }
            return
        }
        let alert = NSAlert()
        alert.messageText = "Keep only \(count.formatted()) screenshots?"
        alert.informativeText = "Shelf will remove its \(surplus == 1 ? "oldest copy" : "\(surplus.formatted()) oldest copies"). Your original files stay where they are."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn {
                self?.update { try shots.keep(count) }
            } else {
                self?.reload()
            }
        }
    }

    @objc private func chooseScreenshotLimit() {
        guard let shots else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Screenshots to keep"
        alert.informativeText = "Shelf keeps this many of your newest screenshots. A smaller number removes its oldest copies now. Your original files stay where they are."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        field.stringValue = String(shots.limit)
        field.alignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let digits = field.stringValue.filter(\.isNumber)
        guard let count = Int(digits), ScreenshotShelf.limits.contains(count) else {
            showUpdateMessage("Enter a number from 1 to 100,000", detail: "The number of screenshots was left at \(shots.limit).")
            return
        }
        update { try shots.keep(count) }
    }

    // Opens the vault for a menu command. This is where Touch ID asks.
    private func withOpenVault(reason: String, _ body: @escaping (Vault, Vault.Opened) -> Void) {
        guard let vault else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try vault.open(reason: reason) }
            DispatchQueue.main.async {
                switch result {
                case .success(let opened): body(vault, opened)
                case .failure(let error): self?.showUpdateMessage("The vault stayed locked", detail: error.localizedDescription)
                }
            }
        }
    }

    // The password is shown as it is typed: a typo here would lock the backup for good.
    private func askBackupPassword(_ title: String, detail: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Backup password"
        alert.accessoryView = field
        alert.window.sharingType = .none
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    @objc private func backUpVault() {
        withOpenVault(reason: "back up your Shelf vault") { [weak self] _, opened in
            guard let self else { return }
            guard !opened.entries.isEmpty else {
                self.showUpdateMessage("Nothing to back up yet", detail: "Add something to the vault first.")
                return
            }
            guard let password = self.askBackupPassword("Choose a backup password", detail: "You need this password to restore the backup, on this Mac or another one. Shelf can't recover it for you. Use at least \(Vault.shortestBackupPassword) characters.") else { return }
            guard password.count >= Vault.shortestBackupPassword else {
                self.showUpdateMessage("No backup made", detail: "The password needs at least \(Vault.shortestBackupPassword) characters.")
                return
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Shelf Vault.clipvault"
            panel.message = "Keep this file somewhere other than this Mac."
            guard panel.runModal() == .OK, let file = panel.url else { return }
            do {
                try Vault.backup(opened.entries, password: password).write(to: file, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                let count = opened.entries.count
                self.showUpdateMessage("Backup saved", detail: "\(count) \(count == 1 ? "item" : "items") in \(file.lastPathComponent).")
            } catch {
                self.showUpdateMessage("Couldn’t save the backup", detail: error.localizedDescription)
            }
        }
    }

    @objc private func restoreVault() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.message = "Choose a Shelf vault backup."
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url,
              let password = askBackupPassword("Enter the backup password", detail: "The one you chose when you made \(file.lastPathComponent).") else { return }
        let incoming: [SavedEntry]
        do {
            let values = try file.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? .max) <= 16 * 1024 * 1024 else { throw Vault.Failure.damaged }
            incoming = try Vault.restore(Data(contentsOf: file), password: password)
        } catch {
            showUpdateMessage("Couldn’t open the backup", detail: error.localizedDescription)
            return
        }
        withOpenVault(reason: "add a backup to your Shelf vault") { [weak self] vault, opened in
            guard let self else { return }
            do {
                vault.accept(opened)
                try vault.merge(incoming)
                if !(self.window.isVisible && self.filter == .vault) { vault.lock() }
                if self.window.isVisible { self.reload() }
                self.showUpdateMessage("Vault restored", detail: "\(incoming.count) \(incoming.count == 1 ? "item" : "items") added or updated.")
            } catch {
                vault.lock()
                self.showUpdateMessage("Couldn’t restore the backup", detail: error.localizedDescription)
            }
        }
    }

    @objc private func clearHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This removes every clip and screenshot, including pins. Your profile links and vault are kept."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Clear History")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        update {
            try history?.clear()
            try shots?.clear()
        }
    }
}

@main
struct ClipShelfApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ClipShelf()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
