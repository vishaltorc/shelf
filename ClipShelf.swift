import AppKit
import AVFoundation
import Carbon
import ImageIO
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
              release.assets.contains(where: { $0.name == "ClipShelf.zip" && $0.state == "uploaded" }) else {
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

    // A screenshot's picture stays in its file and is read when it is shown or copied.
    var picture: Data? {
        if let image { return image }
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

    var title: String {
        guard let text else { return imageName ?? "Image" }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Whitespace"
        return String(line.prefix(160))
    }

    var kind: ClipKind {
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
        [kind.rawValue, source].compactMap { $0 }.joined(separator: " · ")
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
        if FileManager.default.fileExists(atPath: file.path) {
            entries = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: file))
            // Those icons can't be turned back into the pictures, so they are dropped.
            entries.removeAll(where: \.isFinderIcon)
        }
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

    func togglePin(_ id: UUID) throws {
        var updated = entries
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].pinned.toggle()
        try save(trimmed(updated))
    }

    func delete(_ id: UUID) throws {
        try save(entries.filter { $0.id != id })
    }

    func clear() throws { try save([]) }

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
        entries = updated
    }
}

// The screenshots macOS saves to disk. ClipShelf keeps its own copy of the newest 20,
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
    private let limit = 20
    private var index = Index()
    private var watcher: DispatchSourceFileSystemObject?
    private var watched: URL?

    // Where macOS is set to save screenshots. The Desktop unless the user chose somewhere else.
    static var systemFolder: URL {
        let path = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        return URL(fileURLWithPath: NSString(string: path ?? "~/Desktop").expandingTildeInPath, isDirectory: true)
    }

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")) {
            index = try JSONDecoder().decode(Index.self, from: data)
        }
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
        ) else { return }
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
    }

    private func file(_ shot: Shot) -> URL {
        folder.appendingPathComponent(shot.id.uuidString).appendingPathExtension(shot.type)
    }

    // Keeps pins and the newest 20, then removes the copies that fell off. The originals are never touched.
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

final class HistoryPanel: NSPanel {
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
        contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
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
        window.title = "ClipShelf"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.delegate = self
        window.contentMinSize = NSSize(width: 640, height: 440)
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
        shelf.copy.target = self
        shelf.copy.action = #selector(copySelected)
        shelf.pin.target = self
        shelf.pin.action = #selector(toggleSelectedPin)
        shelf.delete.target = self
        shelf.delete.action = #selector(deleteSelected)
    }

    private func buildMenu() {
        statusItem.button?.title = paused ? "Clips ⏸" : "Clips"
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
        add("Clear All History…", #selector(clearHistory))
        menu.addItem(.separator())
        let updateTitle = releaseChannel == nil ? "Update ClipShelf…" : "Check for Updates…"
        let updateItem = menu.addItem(
            withTitle: isUpdating ? "Checking or building update…" : updateTitle,
            action: #selector(updateClipShelf), keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = !isUpdating
        let quit = menu.addItem(withTitle: "Quit ClipShelf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
            showUpdateMessage("ClipShelf source is unavailable", detail: "The build script is missing at \(script.path).")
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
                    showUpdateMessage("You’re up to date", detail: "ClipShelf \(channel.installedVersion) is installed.")
                    return
                }
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "ClipShelf \(tag.dropFirst()) is available"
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
            showUpdateMessage("Update installed", detail: "Quit ClipShelf and reopen it to use the new build.")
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
        if window.attachedSheet == nil {
            window.orderOut(nil)
        }
    }

    @objc private func changeFilter(_ sender: NSButton) {
        guard let selectedFilter = ClipFilter(rawValue: sender.tag) else { return }
        filter = selectedFilter
        reload()
        window.makeFirstResponder(search)
    }

    @objc private func clearSearch() {
        search.stringValue = ""
        search.currentEditor()?.string = ""
        reload()
        window.makeFirstResponder(search)
    }

    private func reload() {
        let selectedID = selected?.id
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        shelf.clearSearch.isHidden = search.stringValue.isEmpty
        let matches = filter == .screenshots ? shots?.matching(query) ?? []
            : history?.matching(query).filter(filter.includes) ?? []
        let pinned = matches.filter(\.pinned)
        let recent = matches.filter { !$0.pinned }
        rows = []
        if !pinned.isEmpty { rows += [.heading("Pinned")] + pinned.map(Row.clip) }
        if !recent.isEmpty { rows += [.heading("Recent")] + recent.map(Row.clip) }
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
                          hotkey: hotkey != nil)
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
            return ShelfClipRow(clip, time: time)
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
            alert.informativeText = "In System Settings → Privacy & Security → Accessibility, enable ClipShelf for direct paste. You can also copy the item and paste it yourself."
            alert.addButton(withTitle: "Copy Item")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.copySelected() }
            }
            return
        }
        let target = previousApp
        if paste && (target == nil || target?.isTerminated == true) {
            shelf.status.stringValue = "No destination app"
            return
        }
        pasteboard.clearContents()
        if let text = item.text { pasteboard.setString(text, forType: .string) }
        // A video goes back as the file itself, or as its still if the file has gone.
        if item.kind == .video, let path = item.filePath, FileManager.default.fileExists(atPath: path) {
            pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
        } else if let data = item.picture, let type = ClipboardImage.type(of: data) {
            pasteboard.setData(data, forType: type)
            if type != .png, type != .tiff, let tiff = NSImage(data: data)?.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }
        changeCount = pasteboard.changeCount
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

    @objc private func toggleSelectedPin() {
        guard let item = selected else { return }
        update { try item.screenshot == true ? shots?.togglePin(item.id) : history?.togglePin(item.id) }
    }

    @objc private func deleteSelected() {
        guard let item = selected else { return }
        update { try item.screenshot == true ? shots?.delete(item.id) : history?.delete(item.id) }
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

    @objc private func clearHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This removes every saved item, including pins."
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
