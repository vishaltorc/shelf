import AppKit

enum ClipKind: String {
    case text = "Text"
    case image = "Image"
    case link = "Link"

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .link: return "link"
        }
    }
}

enum ClipFilter: Int, CaseIterable {
    case all, pinned, text, images, links

    var title: String {
        switch self {
        case .all: return "All clips"
        case .pinned: return "Pinned"
        case .text: return "Text"
        case .images: return "Images"
        case .links: return "Links"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "archivebox"
        case .pinned: return "pin"
        case .text: return ClipKind.text.symbol
        case .images: return ClipKind.image.symbol
        case .links: return ClipKind.link.symbol
        }
    }

    func includes(_ clip: Clip) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return clip.pinned
        case .text: return clip.kind == .text
        case .images: return clip.kind == .image
        case .links: return clip.kind == .link
        }
    }
}

enum ShelfColor {
    static let window = adaptive(0xf7f7f0, 0x252822)
    static let chrome = adaptive(0xf2f2e9, 0x292d26)
    static let paper = adaptive(0xfbfaf4, 0x30362d)
    static let ink = adaptive(0x202a24, 0xe8eee5)
    static let muted = adaptive(0x59665b, 0xadb9ad)
    static let green = adaptive(0x214737, 0xabe0bf)
    static let line = adaptive(0xd9dfd1, 0x454d41)
    static let selected = adaptive(0xdde9dc, 0x304b3b)
    static let selectedLine = adaptive(0xb9d0bd, 0x537762)
    static let preview = adaptive(0xe8ebdf, 0x333e31)
    static let token = adaptive(0xedf0e6, 0x394436)
    static let action = adaptive(0x204536, 0xabe0bf)
    static let actionInk = adaptive(0xffffff, 0x133323)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                           green: Double((hex >> 8) & 255) / 255,
                           blue: Double(hex & 255) / 255, alpha: 1)
        }
    }
}

private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                   color: NSColor = ShelfColor.ink) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.usesSingleLineMode = true
    field.maximumNumberOfLines = 1
    field.lineBreakMode = .byTruncatingTail
    return field
}

private func glyph(_ symbol: String, size: CGFloat = 13, color: NSColor = ShelfColor.green) -> NSImageView {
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
            bounds.fill()
        } else {
            paint(bounds, fill: fill, stroke: stroke, radius: radius)
        }
    }
}

final class ShelfFilterButton: NSButton {
    private let icon: NSImageView
    private let caption: NSTextField

    var isCurrent = false {
        didSet {
            let color = isCurrent ? ShelfColor.green : ShelfColor.muted
            icon.contentTintColor = color
            caption.textColor = color
            setAccessibilityValue(isCurrent ? 1 : 0)
            needsDisplay = true
        }
    }

    init(_ filter: ClipFilter) {
        icon = glyph(filter.symbol, size: 13, color: ShelfColor.muted)
        caption = label(filter.title, size: 13, weight: .medium, color: ShelfColor.muted)
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        setAccessibilityLabel(filter.title)
        place(icon, in: self)
        place(caption, in: self)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 15),
            icon.heightAnchor.constraint(equalToConstant: 15),
            caption.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            caption.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(caption.intrinsicContentSize.width) + 42, height: 32)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func draw(_ dirtyRect: NSRect) {
        if isCurrent || isHighlighted {
            paint(bounds, fill: isCurrent ? ShelfColor.selected : ShelfColor.token,
                  stroke: isCurrent ? ShelfColor.selectedLine : nil, radius: 8)
        }
        super.draw(dirtyRect)
    }
}

final class ShelfButton: NSButton {
    enum Style { case filter, secondary, primary }

    private let style: Style
    private let symbol: String
    private var caption: String

    init(_ title: String, symbol: String, style: Style, description: String? = nil) {
        self.style = style
        self.symbol = symbol
        self.caption = title
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        imagePosition = title.isEmpty ? .imageOnly : .imageLeft
        if let description {
            setAccessibilityLabel(description)
            toolTip = description
        }
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func setCaption(_ value: String) {
        guard caption != value else { return }
        caption = value
        refresh()
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: caption.isEmpty ? 36 : max(36, size.width + 16),
                      height: style == .filter ? 32 : 36)
    }

    private func refresh() {
        let color = style == .primary ? ShelfColor.actionInk :
            style == .filter ? ShelfColor.muted : ShelfColor.green
        attributedTitle = NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: color
        ])
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        (cell as? NSButtonCell)?.imageDimsWhenDisabled = true
        contentTintColor = color
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor
        let border: NSColor?
        switch style {
        case .filter:
            fill = isHighlighted ? ShelfColor.token : .clear
            border = nil
        case .secondary:
            fill = ShelfColor.paper
            border = ShelfColor.line
        case .primary:
            fill = isEnabled ? ShelfColor.action : ShelfColor.line
            border = nil
        }
        paint(bounds, fill: fill, stroke: border, radius: 8)
        super.draw(dirtyRect)
    }
}

final class ShelfRowBackground: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 16, dy: 1)
        paint(frame, fill: ShelfColor.selected, stroke: ShelfColor.selectedLine, radius: 9)
        ShelfColor.green.setFill()
        NSBezierPath(roundedRect: NSRect(x: frame.minX, y: frame.minY + 11, width: 3,
                                       height: max(0, frame.height - 22)), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

final class ShelfClipRow: NSTableCellView {
    init(_ clip: Clip, time: String) {
        super.init(frame: .zero)
        let badge = ShelfSurface(ShelfColor.token, radius: 9)
        let icon = glyph(clip.kind.symbol, size: 14)
        place(icon, in: badge)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 32),
            badge.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])

        let name = label(clip.title, size: 14, weight: .medium)
        let detail = label(clip.subtitle, size: 11.5, color: ShelfColor.muted)
        let words = NSStackView(views: [name, detail])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let age = label(time, size: 11.5, color: ShelfColor.muted)
        age.alignment = .right
        age.setContentCompressionResistancePriority(.required, for: .horizontal)
        place(badge, in: self)
        place(words, in: self)
        place(age, in: self)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 25),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 12),
            words.centerYAnchor.constraint(equalTo: centerYAnchor),
            age.centerYAnchor.constraint(equalTo: centerYAnchor),
            age.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
            age.widthAnchor.constraint(greaterThanOrEqualToConstant: 34)
        ])

        if clip.pinned {
            let pin = glyph("pin", size: 12)
            place(pin, in: self)
            NSLayoutConstraint.activate([
                pin.leadingAnchor.constraint(greaterThanOrEqualTo: words.trailingAnchor, constant: 8),
                pin.trailingAnchor.constraint(equalTo: age.leadingAnchor, constant: -15),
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
        let heading = label(title, size: 12, weight: .semibold, color: ShelfColor.muted)
        place(heading, in: view)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 25),
            heading.centerYAnchor.constraint(equalTo: view.centerYAnchor)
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
    let clearSearch = ShelfButton("", symbol: "xmark.circle.fill", style: .filter, description: "Clear search")
    let table = NSTableView()
    let status = label("", size: 12, weight: .medium, color: ShelfColor.muted)
    let copy = ShelfButton("Copy", symbol: "square.on.square", style: .primary)
    let pin = ShelfButton("Pin", symbol: "pin", style: .secondary)
    let delete = ShelfButton("", symbol: "trash", style: .secondary, description: "Delete clip")
    let filters = ClipFilter.allCases.map(ShelfFilterButton.init)
    private let image = PreviewImageView()
    private let previewText = NSTextView()
    private let previewScroll = NSScrollView()
    private let noHistory = label("", size: 13, color: ShelfColor.muted)
    private let previewTitle = label("", size: 21, weight: .semibold)
    private let previewDetail = label("", size: 12, color: ShelfColor.muted)
    private let shortcut = label("", size: 12, color: ShelfColor.muted)
    private var previewID: UUID?

    init() {
        super.init(frame: .zero)
        buildLayout()
        showPreview(nil)
    }

    required init?(coder: NSCoder) { nil }

    private func buildLayout() {
        let background = ShelfSurface(ShelfColor.window)
        stretch(background, in: self)

        let header = ShelfSurface(ShelfColor.chrome)
        let mark = ShelfSurface(ShelfColor.token, radius: 7)
        stretch(glyph("list.clipboard", size: 12), in: mark, inset: 6)
        let brand = contentStack([mark, label("ClipShelf", size: 16, weight: .bold)], spacing: 8)
        let local = contentStack([glyph("lock", size: 11), label("On this Mac", size: 12, color: ShelfColor.muted)], spacing: 7)
        let headerRule = ShelfSurface(ShelfColor.line)
        let searchBox = ShelfSurface(ShelfColor.paper, stroke: ShelfColor.selectedLine, radius: 8)
        let searchIcon = glyph("magnifyingglass", size: 15)
        let navigationRule = ShelfSurface(ShelfColor.line)

        let placeholder = "Search clipboard history"
        search.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: ShelfColor.muted,
            .font: NSFont.systemFont(ofSize: 15)
        ])
        search.setAccessibilityLabel(placeholder)
        search.font = .systemFont(ofSize: 15)
        search.textColor = ShelfColor.ink
        search.isBezeled = false
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.cell?.focusRingType = .none
        search.usesSingleLineMode = true
        clearSearch.isHidden = true
        [searchIcon, search, clearSearch].forEach { place($0, in: searchBox) }

        let tabs = contentStack(filters, spacing: 8)
        for (index, button) in filters.enumerated() { button.tag = index }
        let left = NSView()
        let divider = ShelfSurface(ShelfColor.line)
        let right = ShelfSurface(ShelfColor.chrome)
        let footerRule = ShelfSurface(ShelfColor.line)
        let footer = ShelfSurface(ShelfColor.chrome)
        [header, headerRule, searchBox, tabs, status, navigationRule, left, divider, right, footerRule, footer]
            .forEach { place($0, in: background) }
        [brand, local].forEach { place($0, in: header) }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clip"))
        column.title = "Clipboard history"
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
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
        ], spacing: 10)
        let open = contentStack([keyCap("⇧ ⌘ C"), shortcut], spacing: 8)
        [commands, open].forEach { place($0, in: footer) }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 44),
            brand.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 81),
            brand.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            mark.widthAnchor.constraint(equalToConstant: 26),
            mark.heightAnchor.constraint(equalToConstant: 26),
            local.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -17),
            local.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            headerRule.topAnchor.constraint(equalTo: header.bottomAnchor),
            headerRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRule.heightAnchor.constraint(equalToConstant: 1),

            searchBox.topAnchor.constraint(equalTo: headerRule.bottomAnchor, constant: 10),
            searchBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17),
            searchBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -17),
            searchBox.heightAnchor.constraint(equalToConstant: 36),
            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 14),
            searchIcon.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            search.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 10),
            search.trailingAnchor.constraint(equalTo: clearSearch.leadingAnchor, constant: -2),
            search.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            clearSearch.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -4),
            clearSearch.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            clearSearch.widthAnchor.constraint(equalToConstant: 32),
            tabs.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 10),
            tabs.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor),
            tabs.heightAnchor.constraint(equalToConstant: 32),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: tabs.trailingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            navigationRule.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 11),
            navigationRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            navigationRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            navigationRule.heightAnchor.constraint(equalToConstant: 1),

            left.topAnchor.constraint(equalTo: navigationRule.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.bottomAnchor.constraint(equalTo: footerRule.topAnchor),
            left.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.56),
            list.topAnchor.constraint(equalTo: left.topAnchor, constant: 7),
            list.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: left.bottomAnchor, constant: -7),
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
            footer.heightAnchor.constraint(equalToConstant: 42),
            commands.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 18),
            commands.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            open.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            open.leadingAnchor.constraint(greaterThanOrEqualTo: commands.trailingAnchor, constant: 12),
            open.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
    }

    private func buildPreview(in pane: NSView) {
        let header = label("Preview", size: 12, weight: .semibold, color: ShelfColor.muted)
        let content = ShelfSurface(ShelfColor.preview, stroke: ShelfColor.line, radius: 10)
        let buttons = contentStack([pin, delete], spacing: 8)

        content.clipsToBounds = true
        image.imageScaling = .scaleProportionallyDown
        image.setAccessibilityLabel("Image preview")
        stretch(image, in: content, inset: 13)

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
        stretch(previewScroll, in: content, inset: 8)

        for field in [previewTitle, previewDetail] {
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        [header, content, previewTitle, previewDetail, buttons, copy].forEach { place($0, in: pane) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: pane.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 9),
            content.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -18),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 85),
            previewTitle.topAnchor.constraint(equalTo: content.bottomAnchor, constant: 10),
            previewTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            previewTitle.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            previewTitle.heightAnchor.constraint(equalToConstant: 26),
            previewDetail.topAnchor.constraint(equalTo: previewTitle.bottomAnchor, constant: 4),
            previewDetail.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            previewDetail.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            previewDetail.heightAnchor.constraint(equalToConstant: 16),
            buttons.topAnchor.constraint(equalTo: previewDetail.bottomAnchor, constant: 14),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -16),
            copy.centerYAnchor.constraint(equalTo: buttons.centerYAnchor),
            copy.widthAnchor.constraint(greaterThanOrEqualToConstant: 98),
            copy.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            copy.leadingAnchor.constraint(greaterThanOrEqualTo: buttons.trailingAnchor, constant: 8)
        ])
    }

    private func keyCap(_ text: String) -> NSView {
        let cap = ShelfSurface(ShelfColor.paper, stroke: ShelfColor.line, radius: 5)
        let key = label(text, size: 11, weight: .medium, color: ShelfColor.muted)
        place(key, in: cap)
        NSLayoutConstraint.activate([
            key.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 5),
            key.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -5),
            key.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
            cap.heightAnchor.constraint(equalToConstant: 22)
        ])
        return cap
    }

    private func keyHint(_ key: String, _ name: String) -> NSView {
        contentStack([keyCap(key), label(name, size: 12, color: ShelfColor.muted)], spacing: 7)
    }

    func showResults(count: Int, filter: ClipFilter, searching: Bool, message: String?, hotkey: Bool) {
        filters.enumerated().forEach { index, button in button.isCurrent = index == filter.rawValue }
        status.stringValue = message ?? "\(count) \(count == 1 ? "clip" : "clips")"
        noHistory.stringValue = searching || filter != .all ? "No matching clips" : "Copied text and images will appear here."
        noHistory.isHidden = count > 0
        shortcut.stringValue = hotkey ? "Open ClipShelf" : "Shortcut unavailable"
    }

    func showPreview(_ clip: Clip?) {
        previewTitle.stringValue = clip?.title ?? "No clip selected"
        previewDetail.stringValue = clip.map {
            "\($0.subtitle) · Copied \($0.date.formatted(.relative(presentation: .named)))"
        } ?? " "
        pin.setCaption(clip?.pinned == true ? "Unpin" : "Pin")
        [pin, delete, copy].forEach { $0.isEnabled = clip != nil }

        guard previewID != clip?.id else {
            if clip == nil { image.isHidden = true; previewScroll.isHidden = true }
            return
        }
        previewID = clip?.id
        image.image = clip?.image.flatMap { NSImage(data: $0) }
        image.isHidden = image.image == nil
        previewScroll.isHidden = image.image != nil || clip == nil
        previewText.string = clip?.text ?? ""
        previewText.textColor = ShelfColor.ink
        previewText.font = .systemFont(ofSize: 14)
        previewText.scrollToBeginningOfDocument(nil)
    }
}
