import AppKit
import ImageIO

enum ClipKind: String, Codable {
    case text = "Text"
    case image = "Image"
    case link = "Link"
    case video = "Video"
    case screenshot = "Screenshot"
    case download = "Download"
    case social = "Profile link"
    case secret = "Password"
    case apiKey = "API key"

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .link: return "link"
        case .video: return "film"
        case .screenshot: return "camera.viewfinder"
        case .download: return "arrow.down.circle"
        case .social: return "at"
        case .secret: return "key"
        case .apiKey: return "key.horizontal"
        }
    }
}

enum ClipFilter: Int, CaseIterable {
    case all, pinned, text, images, links, screenshots, downloads, socials, vault

    var title: String {
        switch self {
        case .all: return "All"
        case .pinned: return "Pinned"
        case .text: return "Text"
        case .images: return "Images"
        case .links: return "Links"
        case .screenshots: return "Screenshots"
        case .downloads: return "Downloads"
        case .socials: return "Socials"
        case .vault: return "Vault"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "archivebox"
        case .pinned: return "pin"
        case .text: return ClipKind.text.symbol
        case .images: return ClipKind.image.symbol
        case .links: return ClipKind.link.symbol
        case .screenshots: return ClipKind.screenshot.symbol
        case .downloads: return ClipKind.download.symbol
        case .socials: return ClipKind.social.symbol
        case .vault: return ClipKind.secret.symbol
        }
    }

    func includes(_ clip: Clip) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return clip.pinned
        case .text: return clip.kind == .text
        case .images: return clip.kind == .image || clip.kind == .video
        case .links: return clip.kind == .link
        case .screenshots: return clip.kind == .screenshot
        case .downloads: return clip.kind == .download
        case .socials: return clip.kind == .social
        case .vault: return clip.kind == .secret
        }
    }
}

// Palette: Liquid Glass. The window is one sheet of system glass, so the base colour is whatever sits
// behind it. Content on the glass uses the system's translucent fills and label colours, which follow
// light and dark mode. Accent: the Mac's own accent colour, the one thing on the sheet that is opaque.
// It marks the selected clip, the active tab and Copy, nothing else. Red is kept for Delete.
enum ShelfColor {
    static let ink = NSColor.labelColor
    static let muted = NSColor.secondaryLabelColor
    static let well = NSColor.quinarySystemFill
    static let raised = NSColor.quaternarySystemFill
    static let hover = NSColor.tertiarySystemFill
    static let pressed = NSColor.secondarySystemFill
    static let line = NSColor.separatorColor
    static let accent = NSColor.controlAccentColor
    static let accentInk = NSColor.white
    static let danger = NSColor.systemRed
    static var accentHover: NSColor { shade(.white, 0.14) }
    static var accentPressed: NSColor { shade(.black, 0.14) }
    static var selected: NSColor { accent.withAlphaComponent(0.20) }
    static var selectedLine: NSColor { accent.withAlphaComponent(0.34) }

    // The accent is a dynamic colour, so resolve it before mixing.
    private static func shade(_ other: NSColor, _ amount: CGFloat) -> NSColor {
        accent.usingColorSpace(.sRGB)?.blended(withFraction: amount, of: other) ?? accent
    }
}

// The sheet everything sits on: Liquid Glass where the system has it, a blur before that.
private func glassSheet(holding content: NSView) -> NSView {
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView()
        glass.cornerRadius = 16
        glass.contentView = content
        return glass
    }
    let blur = NSVisualEffectView()
    blur.material = .popover
    blur.blendingMode = .behindWindow
    blur.state = .active
    stretch(content, in: blur)
    return blur
}

private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                   color: NSColor = ShelfColor.ink, digits: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = digits ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
        : .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.usesSingleLineMode = true
    field.maximumNumberOfLines = 1
    field.lineBreakMode = .byTruncatingTail
    return field
}

private func glyph(_ symbol: String, size: CGFloat = 13, color: NSColor = ShelfColor.muted) -> NSImageView {
    let view = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
    view.symbolConfiguration = .init(pointSize: size, weight: .medium)
    view.contentTintColor = color
    return view
}

private func contentStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.alignment = .centerY
    stack.spacing = spacing
    return stack
}

private func place(_ child: NSView, in parent: NSView) {
    child.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(child)
}

private func stretch(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
    place(child, in: parent)
    NSLayoutConstraint.activate([
        child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
        child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
        child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
        child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)
    ])
}

private func paint(_ rect: NSRect, fill: NSColor, stroke: NSColor? = nil, radius: CGFloat = 0) {
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.stroke()
    }
}

private class ShelfSurface: NSView {
    private let fill: NSColor
    private let stroke: NSColor?
    private let radius: CGFloat

    init(_ fill: NSColor, stroke: NSColor? = nil, radius: CGFloat = 0) {
        self.fill = fill
        self.stroke = stroke
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        if radius == 0 && stroke == nil {
            fill.setFill()
            bounds.fill(using: .sourceOver)
        } else {
            paint(bounds, fill: fill, stroke: stroke, radius: radius)
        }
    }
}

// The preview sits in a slightly recessed well on the glass.
private final class PreviewWell: NSView {
    override func draw(_ dirtyRect: NSRect) {
        paint(bounds, fill: ShelfColor.well, stroke: ShelfColor.line, radius: 12)
    }
}

final class ShelfButton: NSButton {
    enum Style { case tab, icon, secondary, primary }

    private let style: Style
    private let tint: NSColor?
    private let icon: NSImageView?
    private let caption: NSTextField
    private let content: NSStackView
    private var hoverArea: NSTrackingArea?
    private var hovering = false {
        didSet { if oldValue != hovering { refresh() } }
    }

    var isCurrent = false {
        didSet {
            guard oldValue != isCurrent else { return }
            setAccessibilityValue(isCurrent ? 1 : 0)
            refresh()
        }
    }

    override var isEnabled: Bool {
        didSet {
            content.alphaValue = isEnabled || style == .primary ? 1 : 0.45
            if !isEnabled { hovering = false }
            refresh()
        }
    }

    init(_ title: String, symbol: String? = nil, style: Style, tint: NSColor? = nil, description: String? = nil,
         symbolTrails: Bool = false) {
        self.style = style
        self.tint = tint
        let icon = symbol.map { glyph($0, size: 12.5) }
        let caption = label(title, size: 12.5, weight: style == .primary ? .semibold : .medium)
        self.icon = icon
        self.caption = caption
        content = contentStack((symbolTrails ? [caption, icon] : [icon, caption]).compactMap { $0 }, spacing: 6)
        super.init(frame: .zero)
        self.title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        setAccessibilityLabel(description ?? title)
        toolTip = description
        icon?.setAccessibilityElement(false)
        caption.setAccessibilityElement(false)
        caption.isHidden = title.isEmpty
        place(content, in: self)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        if let icon {
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 15),
                icon.heightAnchor.constraint(equalToConstant: 15)
            ])
        }
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func setCaption(_ value: String) {
        guard caption.stringValue != value else { return }
        caption.stringValue = value
        caption.isHidden = value.isEmpty
        setAccessibilityLabel(value)
        invalidateIntrinsicContentSize()
    }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override var intrinsicContentSize: NSSize {
        let text = ceil(caption.intrinsicContentSize.width)
        switch style {
        case .tab: return NSSize(width: text + 2, height: 32)
        case .icon: return NSSize(width: 32, height: 32)
        case .secondary, .primary:
            return NSSize(width: caption.isHidden ? 34 : text + (icon == nil ? 28 : 46), height: 32)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = isEnabled }

    override func mouseExited(with event: NSEvent) { hovering = false }

    override func viewDidHide() { hovering = false }

    private func refresh() {
        let color: NSColor
        switch style {
        case .primary: color = isEnabled ? ShelfColor.accentInk : ShelfColor.muted
        case .tab: color = isCurrent || hovering ? ShelfColor.ink : ShelfColor.muted
        case .icon: color = hovering ? ShelfColor.ink : ShelfColor.muted
        case .secondary: color = tint ?? ShelfColor.ink
        }
        caption.textColor = color
        icon?.contentTintColor = color
        needsDisplay = true
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius = style == .tab ? 6 : bounds.height / 2
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let round = bounds.height / 2
        switch style {
        case .tab:
            guard isCurrent else { return }
            ShelfColor.accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: isFlipped ? bounds.maxY - 2 : 0, width: bounds.width, height: 2),
                         xRadius: 1, yRadius: 1).fill()
        case .icon:
            if isHighlighted { paint(bounds.insetBy(dx: 3, dy: 3), fill: ShelfColor.hover, radius: round - 3) }
        case .secondary:
            let fill = isHighlighted ? ShelfColor.pressed : hovering ? ShelfColor.hover : ShelfColor.raised
            paint(bounds, fill: fill, stroke: ShelfColor.line, radius: round)
        case .primary:
            if !isEnabled {
                paint(bounds, fill: ShelfColor.raised, stroke: ShelfColor.line, radius: round)
            } else {
                let fill = isHighlighted ? ShelfColor.accentPressed : hovering ? ShelfColor.accentHover : ShelfColor.accent
                paint(bounds, fill: fill, radius: round)
            }
        }
    }
}

final class ShelfRowBackground: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 10, dy: 1)
        paint(frame, fill: ShelfColor.selected, stroke: ShelfColor.selectedLine, radius: 10)
        ShelfColor.accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: frame.minX, y: frame.minY + 10, width: 2,
                                       height: max(0, frame.height - 20)), xRadius: 1, yRadius: 1).fill()
    }
}

private enum ClipThumbnail {
    private static let cache = NSCache<NSUUID, NSImage>()

    static func image(for clip: Clip) -> NSImage? {
        if let hit = cache.object(forKey: clip.id as NSUUID) { return hit }
        guard let data = clip.picture else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
        cache.setObject(image, forKey: clip.id as NSUUID)
        return image
    }
}

// Fills the row badge with the image, cropped to the square.
private final class ThumbnailView: NSView {
    private let image: NSImage

    init(_ image: NSImage) {
        self.image = image
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let visible = NSSize(width: bounds.width / scale, height: bounds.height / scale)
        image.draw(in: bounds, from: NSRect(x: (size.width - visible.width) / 2, y: (size.height - visible.height) / 2,
                                            width: visible.width, height: visible.height),
                   operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        ShelfColor.line.setStroke()
        shape.stroke()
    }
}

final class ShelfClipRow: NSTableCellView {
    init(_ clip: Clip, time: String) {
        super.init(frame: .zero)
        let badge: NSView
        if clip.kind == .download, let path = clip.filePath {
            // The Finder icon is instant. Reading every download for a thumbnail would not be.
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: path))
            icon.imageScaling = .scaleProportionallyUpOrDown
            badge = icon
        } else if let thumbnail = ClipThumbnail.image(for: clip) {
            badge = ThumbnailView(thumbnail)
        } else {
            badge = ShelfSurface(ShelfColor.raised, stroke: ShelfColor.line, radius: 8)
            let icon = glyph(clip.kind.symbol, size: 12.5)
            place(icon, in: badge)
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 30),
            badge.heightAnchor.constraint(equalToConstant: 30)
        ])

        let name = label(clip.title, size: 13, weight: .medium)
        let detail = label(clip.subtitle, size: 11, color: ShelfColor.muted)
        let words = NSStackView(views: [name, detail])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let age = label(time, size: 11, color: ShelfColor.muted, digits: true)
        age.alignment = .right
        age.setContentCompressionResistancePriority(.required, for: .horizontal)
        place(badge, in: self)
        place(words, in: self)
        place(age, in: self)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 10),
            words.centerYAnchor.constraint(equalTo: centerYAnchor),
            age.centerYAnchor.constraint(equalTo: centerYAnchor),
            age.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            age.widthAnchor.constraint(greaterThanOrEqualToConstant: 34)
        ])

        if clip.pinned {
            let pin = glyph("pin.fill", size: 10)
            place(pin, in: self)
            NSLayoutConstraint.activate([
                pin.leadingAnchor.constraint(greaterThanOrEqualTo: words.trailingAnchor, constant: 8),
                pin.trailingAnchor.constraint(equalTo: age.leadingAnchor, constant: -10),
                pin.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        } else {
            words.trailingAnchor.constraint(lessThanOrEqualTo: age.leadingAnchor, constant: -12).isActive = true
        }
        toolTip = clip.title
        setAccessibilityLabel("\(clip.title), \(clip.subtitle)")
    }

    required init?(coder: NSCoder) { nil }

    static func heading(_ title: String) -> NSView {
        let view = NSView()
        let heading = label(title, size: 11, weight: .medium, color: ShelfColor.muted)
        place(heading, in: view)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            heading.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 1)
        ])
        return view
    }
}

private final class PreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
}

final class ShelfView: NSView {
    let search = NSTextField()
    let clearSearch = ShelfButton("", symbol: "xmark.circle.fill", style: .icon, description: "Clear search")
    let table = NSTableView()
    let status = label("", size: 11.5, color: ShelfColor.muted, digits: true)
    let copy = ShelfButton("Copy", symbol: "square.on.square", style: .primary)
    let pin = ShelfButton("Pin", symbol: "pin", style: .secondary)
    let delete = ShelfButton("", symbol: "trash", style: .secondary, tint: ShelfColor.danger, description: "Delete clip")
    let filters = ClipFilter.allCases.map { ShelfButton($0.title, style: .tab) }
    let keep = ShelfButton("20", symbol: "chevron.up.chevron.down", style: .secondary,
                           description: "Screenshots to keep", symbolTrails: true)
    let add = ShelfButton("Add", symbol: "plus", style: .secondary)
    let unlock = ShelfButton("Unlock", symbol: "lock.open", style: .secondary)
    let edit = ShelfButton("Edit", symbol: "pencil", style: .secondary)
    let finder = ShelfButton("Show in Finder", symbol: "folder", style: .secondary)
    private let reveal = ShelfButton("Show", symbol: "eye", style: .secondary)
    private var statusTrailing: NSLayoutConstraint?
    private var shown: Clip?
    private var revealed = false
    private let image = PreviewImageView()
    private let playMark = glyph("play.circle.fill", size: 40, color: .white)
    private let previewText = NSTextView()
    private let previewScroll = NSScrollView()
    private let noHistory = label("", size: 12.5, color: ShelfColor.muted)
    private let noPreview = label("Select a clip to preview it", size: 12.5, color: ShelfColor.muted)
    private let previewTitle = label("", size: 13.5, weight: .semibold)
    private let previewDetail = label("", size: 11.5, color: ShelfColor.muted)
    private let shortcut = label("", size: 11.5, color: ShelfColor.muted)
    private var previewID: UUID?

    init() {
        super.init(frame: .zero)
        buildLayout()
        showPreview(nil)
    }

    required init?(coder: NSCoder) { nil }

    private func buildLayout() {
        let background = NSView()
        stretch(glassSheet(holding: background), in: self)

        let header = NSView()
        let mark = ShelfSurface(ShelfColor.raised, stroke: ShelfColor.line, radius: 8)
        stretch(glyph("list.clipboard", size: 11, color: ShelfColor.accent), in: mark, inset: 5)
        let brand = contentStack([mark, label("Shelf", size: 14, weight: .semibold)], spacing: 8)
        let local = contentStack([glyph("lock.fill", size: 10), label("On this Mac", size: 11.5, color: ShelfColor.muted)], spacing: 6)
        let headerRule = ShelfSurface(ShelfColor.line)
        let searchBox = ShelfSurface(ShelfColor.raised, stroke: ShelfColor.line, radius: 18)
        let searchIcon = glyph("magnifyingglass", size: 13)
        let navigationRule = ShelfSurface(ShelfColor.line)

        let placeholder = "Search clipboard history"
        search.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: ShelfColor.muted,
            .font: NSFont.systemFont(ofSize: 14)
        ])
        search.setAccessibilityLabel(placeholder)
        search.font = .systemFont(ofSize: 14)
        search.textColor = ShelfColor.ink
        search.isBezeled = false
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.cell?.focusRingType = .none
        search.usesSingleLineMode = true
        clearSearch.isHidden = true
        [searchIcon, search, clearSearch].forEach { place($0, in: searchBox) }

        let tabs = contentStack(filters, spacing: 16)
        for (index, button) in filters.enumerated() { button.tag = index }
        let left = NSView()
        let divider = ShelfSurface(ShelfColor.line)
        let right = NSView()
        let footerRule = ShelfSurface(ShelfColor.line)
        let footer = NSView()
        [header, headerRule, searchBox, tabs, keep, add, unlock, status, navigationRule, left, divider, right, footerRule, footer]
            .forEach { place($0, in: background) }
        [brand, local].forEach { place($0, in: header) }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clip"))
        column.title = "Clipboard history"
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.autoresizingMask = [.width]
        table.intercellSpacing = .zero
        table.setAccessibilityLabel("Clipboard history")

        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.drawsBackground = false
        place(list, in: left)
        place(noHistory, in: left)
        buildPreview(in: right)

        let commands = contentStack([
            keyHint("↑ ↓", "Navigate"), keyHint("↩", "Copy"),
            keyHint("⌥ ↩", "Paste"), keyHint("esc", "Close")
        ], spacing: 12)
        let open = contentStack([keyCap("⇧ ⌘ C"), shortcut], spacing: 7)
        [commands, open].forEach { place($0, in: footer) }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 40),
            brand.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 81),
            brand.centerYAnchor.constraint(equalTo: header.centerYAnchor, constant: -4),
            mark.widthAnchor.constraint(equalToConstant: 24),
            mark.heightAnchor.constraint(equalToConstant: 24),
            local.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            local.centerYAnchor.constraint(equalTo: brand.centerYAnchor),
            headerRule.topAnchor.constraint(equalTo: header.bottomAnchor),
            headerRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRule.heightAnchor.constraint(equalToConstant: 1),

            searchBox.topAnchor.constraint(equalTo: headerRule.bottomAnchor, constant: 12),
            searchBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            searchBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            searchBox.heightAnchor.constraint(equalToConstant: 36),
            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 14),
            searchIcon.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            search.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            search.trailingAnchor.constraint(equalTo: clearSearch.leadingAnchor, constant: -2),
            search.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            clearSearch.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -2),
            clearSearch.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            clearSearch.widthAnchor.constraint(equalToConstant: 32),
            tabs.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 6),
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            tabs.heightAnchor.constraint(equalToConstant: 32),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: tabs.trailingAnchor, constant: 12),
            keep.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor),
            keep.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            keep.heightAnchor.constraint(equalToConstant: 26),
            add.trailingAnchor.constraint(equalTo: keep.trailingAnchor),
            add.centerYAnchor.constraint(equalTo: keep.centerYAnchor),
            add.heightAnchor.constraint(equalTo: keep.heightAnchor),
            unlock.trailingAnchor.constraint(equalTo: keep.trailingAnchor),
            unlock.centerYAnchor.constraint(equalTo: keep.centerYAnchor),
            unlock.heightAnchor.constraint(equalTo: keep.heightAnchor),
            status.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            navigationRule.topAnchor.constraint(equalTo: tabs.bottomAnchor),
            navigationRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            navigationRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            navigationRule.heightAnchor.constraint(equalToConstant: 1),

            left.topAnchor.constraint(equalTo: navigationRule.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.bottomAnchor.constraint(equalTo: footerRule.topAnchor),
            left.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.5),
            list.topAnchor.constraint(equalTo: left.topAnchor, constant: 6),
            list.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: left.bottomAnchor, constant: -6),
            noHistory.centerXAnchor.constraint(equalTo: left.centerXAnchor),
            noHistory.centerYAnchor.constraint(equalTo: left.centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: left.topAnchor),
            divider.bottomAnchor.constraint(equalTo: left.bottomAnchor),
            right.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: left.topAnchor),
            right.bottomAnchor.constraint(equalTo: left.bottomAnchor),

            footerRule.topAnchor.constraint(equalTo: footer.topAnchor, constant: -1),
            footerRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerRule.heightAnchor.constraint(equalToConstant: 1),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 36),
            commands.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            commands.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            open.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            open.leadingAnchor.constraint(greaterThanOrEqualTo: commands.trailingAnchor, constant: 12),
            open.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
    }

    // The tab row ends with one control for the open tab, and the count sits beside it.
    private func placeStatus(before control: NSView?) {
        [keep, add, unlock].forEach { $0.isHidden = $0 !== control }
        statusTrailing?.isActive = false
        statusTrailing = control.map { status.trailingAnchor.constraint(equalTo: $0.leadingAnchor, constant: -8) }
            ?? status.trailingAnchor.constraint(equalTo: keep.trailingAnchor, constant: -4)
        statusTrailing?.isActive = true
    }

    private func buildPreview(in pane: NSView) {
        let content = PreviewWell()
        let buttons = contentStack([pin, edit, reveal, finder, delete], spacing: 8)
        reveal.target = self
        reveal.action = #selector(toggleReveal)

        content.clipsToBounds = true
        image.imageScaling = .scaleProportionallyDown
        image.setAccessibilityLabel("Preview")
        stretch(image, in: content, inset: 12)
        playMark.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
            shadow.shadowBlurRadius = 8
            return shadow
        }()
        playMark.setAccessibilityElement(false)
        place(playMark, in: content)

        previewText.isEditable = false
        previewText.drawsBackground = false
        previewText.isRichText = false
        previewText.isHorizontallyResizable = false
        previewText.isVerticallyResizable = true
        previewText.autoresizingMask = [.width]
        previewText.textContainerInset = NSSize(width: 8, height: 8)
        previewText.textContainer?.widthTracksTextView = true
        previewText.setAccessibilityLabel("Text preview")
        previewScroll.documentView = previewText
        previewScroll.drawsBackground = false
        previewScroll.hasHorizontalScroller = false
        previewScroll.hasVerticalScroller = true
        stretch(previewScroll, in: content, inset: 4)
        place(noPreview, in: content)

        for field in [previewTitle, previewDetail] {
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        [content, previewTitle, previewDetail, buttons, copy].forEach { place($0, in: pane) }
        NSLayoutConstraint.activate([
            playMark.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            playMark.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            noPreview.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            noPreview.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            content.topAnchor.constraint(equalTo: pane.topAnchor, constant: 14),
            content.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -16),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 85),
            previewTitle.topAnchor.constraint(equalTo: content.bottomAnchor, constant: 12),
            previewTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            previewTitle.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            previewTitle.heightAnchor.constraint(equalToConstant: 18),
            previewDetail.topAnchor.constraint(equalTo: previewTitle.bottomAnchor, constant: 2),
            previewDetail.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            previewDetail.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            previewDetail.heightAnchor.constraint(equalToConstant: 15),
            buttons.topAnchor.constraint(equalTo: previewDetail.bottomAnchor, constant: 12),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -14),
            copy.centerYAnchor.constraint(equalTo: buttons.centerYAnchor),
            copy.widthAnchor.constraint(greaterThanOrEqualToConstant: 104),
            copy.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            copy.leadingAnchor.constraint(greaterThanOrEqualTo: buttons.trailingAnchor, constant: 8)
        ])
    }

    private func keyCap(_ text: String) -> NSView {
        let cap = ShelfSurface(ShelfColor.raised, stroke: ShelfColor.line, radius: 6)
        let key = label(text, size: 10.5, weight: .medium, color: ShelfColor.muted)
        place(key, in: cap)
        NSLayoutConstraint.activate([
            key.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 5),
            key.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -5),
            key.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
            cap.heightAnchor.constraint(equalToConstant: 20)
        ])
        return cap
    }

    private func keyHint(_ key: String, _ name: String) -> NSView {
        contentStack([keyCap(key), label(name, size: 11.5, color: ShelfColor.muted)], spacing: 6)
    }

    func showResults(count: Int, filter: ClipFilter, searching: Bool, message: String?, hotkey: Bool,
                     keeping: Int? = nil, locked: Bool = false, blocked: Bool = false) {
        filters.enumerated().forEach { index, button in button.isCurrent = index == filter.rawValue }
        let noun: String
        let empty: String
        var control: NSView?
        switch filter {
        case .screenshots:
            (noun, control) = ("screenshot", searching ? nil : keep)
            empty = blocked ? "Allow Shelf to read your screenshot folder in System Settings"
                : "Screenshots you take will appear here"
        case .downloads:
            (noun, empty) = ("download", blocked ? "Allow Shelf to read your Downloads folder in System Settings"
                : "Files you download will appear here")
        case .socials:
            (noun, empty, control) = ("link", "Add your profile links to copy them in one click", add)
        case .vault:
            (noun, empty) = ("item", locked ? "The vault is locked" : "Passwords and API keys stay on this Mac")
            control = locked ? unlock : add
        case .all:
            (noun, empty) = ("clip", "Copied text and images will appear here")
        default:
            (noun, empty) = ("clip", "No matching clips")
        }
        if message != nil { control = nil }
        if let keeping {
            keep.setCaption(keeping.formatted())
            keep.setAccessibilityLabel("Screenshots to keep, \(keeping.formatted())")
        }
        placeStatus(before: control)
        status.stringValue = message ?? (control === keep ? "Keeping \(count) of"
            : control === unlock ? "" : "\(count) \(noun)\(count == 1 ? "" : "s")")
        noHistory.stringValue = searching && !locked && !blocked ? "No matching \(noun)s" : empty
        noHistory.isHidden = count > 0
        shortcut.stringValue = hotkey ? "Open Shelf" : "Shortcut unavailable"
    }

    @objc private func toggleReveal() {
        revealed.toggle()
        showPreview(shown)
    }

    private func words(for clip: Clip) -> String {
        if clip.isKeyNote { return "This key is in the vault, not in your clipboard history.\n\nPress Return to open the vault." }
        guard clip.isSecret else { return clip.text ?? "" }
        let key = clip.kind == .apiKey
        var parts = clip.account.map { ["\(key ? "Project or client" : "Username")\n\($0)"] } ?? []
        parts.append("\(key ? "API key" : "Password")\n" + (revealed ? clip.text ?? "" : String(repeating: "•", count: 10)))
        if let note = clip.note { parts.append("Notes\n\(note)") }
        return parts.joined(separator: "\n\n")
    }

    func showPreview(_ clip: Clip?) {
        previewTitle.stringValue = clip?.title ?? "No clip selected"
        if clip?.id != shown?.id { revealed = false }
        shown = clip
        let own = clip?.saved != nil
        let download = clip?.kind == .download
        pin.isHidden = own
        edit.isHidden = !own || download || clip?.isKeyNote == true
        finder.isHidden = !download
        delete.isHidden = download
        reveal.isHidden = clip?.isSecret != true
        reveal.setCaption(revealed ? "Hide" : "Show")
        previewDetail.stringValue = clip.map {
            if $0.isKeyNote { return $0.subtitle }
            if $0.kind == .apiKey && $0.account == nil && $0.note == nil { return "Use Edit to note the project this key is for" }
            if $0.isSecret {
                return "Copy takes the \($0.kind == .apiKey ? "key" : "password") and clears it after 90 seconds"
            }
            if $0.kind == .social { return $0.note ?? $0.subtitle }
            if $0.kind == .download {
                return "\($0.source ?? "") · Downloaded \($0.date.formatted(.relative(presentation: .named)))"
            }
            let gone = $0.filePath.map { !FileManager.default.fileExists(atPath: $0) } ?? false
            return "\($0.subtitle) · " + (gone ? "File moved or deleted"
                                                : "\($0.kind == .screenshot ? "Taken" : "Copied") \($0.date.formatted(.relative(presentation: .named)))")
        } ?? " "
        playMark.isHidden = clip?.kind != .video
        pin.setCaption(clip?.pinned == true ? "Unpin" : "Pin")
        [pin, edit, reveal, finder, delete, copy].forEach { $0.isEnabled = clip != nil }
        noPreview.isHidden = clip != nil

        guard previewID != clip?.id || own else {
            if clip == nil { image.isHidden = true; previewScroll.isHidden = true }
            return
        }
        previewID = clip?.id
        image.image = clip?.picture.flatMap { NSImage(data: $0) }
            ?? (download ? clip?.filePath.map {
                let icon = NSWorkspace.shared.icon(forFile: $0)
                icon.size = NSSize(width: 128, height: 128)
                return icon
            } : nil)
        image.isHidden = image.image == nil
        previewScroll.isHidden = image.image != nil || clip == nil
        previewText.string = clip.map(words) ?? ""
        previewText.textColor = ShelfColor.ink
        previewText.font = .systemFont(ofSize: 13)
        previewText.scrollToBeginningOfDocument(nil)
    }
}
