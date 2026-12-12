import Cocoa

class StatusIconsView: FlippedView {
    struct Icon {
        var symbol: String
        var tooltip: String?
        var visible = false
        var groupSize = 0
    }

    static let spaceIdx = 0
    static let hiddenIdx = 1
    static let fullscreenIdx = 2
    static let minimizedIdx = 3
    static let groupIdx = 4

    private static let defaultSymbols: [(Symbols, String?)] = [
        (.circledNumber0, nil),
        (.circledSlashSign, NSLocalizedString("App is hidden", comment: "")),
        (.circledPlusSign, NSLocalizedString("Window is fullscreen", comment: "")),
        (.circledMinusSign, NSLocalizedString("Window is minimized", comment: "")),
    ]

    var icons: [Icon]
    private var visibleCount = 0
    private var tooltipsDirty = true
    private var tooltipStrings: [NSView.ToolTipTag: String] = [:]
    /// Single-character cell size, recomputed on appearance changes for the layout cache
    var iconCellSize: NSSize

    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _windowChangedKeyState() {}
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _layoutSubtreeWithOldSize(_ oldSize: NSSize) {}

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: NSRect) {
        // the last one is drawn (`drawWindowGroup`), not taken from the icon font
        icons = Self.defaultSymbols.map { Icon(symbol: $0.0.rawValue, tooltip: $0.1) } + [Icon(symbol: "")]
        iconCellSize = Self.measureIconCellSize()
        super.init(frame: frame)
    }

    private static func measureIconCellSize() -> NSSize {
        let font = NSFont(name: "SF Pro Text", size: (Appearance.fontHeight * 0.85).rounded())!
        let measureAttrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: TileFontIconView.paragraphStyle]
        return NSAttributedString(string: Symbols.circledNumber0.rawValue, attributes: measureAttrs).size()
    }

    /// Re-apply appearance-baked metrics so a recycled instance survives an appearance change
    /// without being reallocated (which would free this tooltip owner; see TileView.reapplyAppearance).
    func reapplyAppearance() {
        iconCellSize = Self.measureIconCellSize()
        tooltipsDirty = true
    }

    static func cachedAttrString(for symbol: String) -> NSAttributedString {
        let size = Appearance.fontHeight
        let color = Appearance.fontColor
        let key = TileFontIconView.SymbolCacheKey(symbol: symbol, size: size, colorKey: TileFontIconView.symbolColorKey(color))
        if let cached = TileFontIconView.symbolCache[key] { return cached }
        let font = NSFont(name: "SF Pro Text", size: (size * 0.85).rounded())!
        let str = NSAttributedString(string: symbol, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: TileFontIconView.paragraphStyle,
        ])
        TileFontIconView.symbolCache[key] = str
        return str
    }

    required init?(coder: NSCoder) { fatalError() }

    var totalWidth: CGFloat { CGFloat(visibleCount) * TilesView.layoutCache.iconWidth }

    func update(isHidden: Bool, isFullscreen: Bool, isMinimized: Bool, showSpace: Bool, groupSize: Int = 0) {
        icons[Self.groupIdx].visible = groupSize > 0
        icons[Self.groupIdx].groupSize = groupSize
        icons[Self.groupIdx].tooltip = groupSize > 0 ? "AeroSpace workspace, windows: \(groupSize)" : nil
        icons[Self.hiddenIdx].visible = isHidden
        icons[Self.fullscreenIdx].visible = isFullscreen
        icons[Self.minimizedIdx].visible = isMinimized
        icons[Self.spaceIdx].visible = showSpace
        visibleCount = icons.count(where: { $0.visible })
    }

    func setSpaceStar() {
        icons[Self.spaceIdx].symbol = Symbols.circledStar.rawValue
        icons[Self.spaceIdx].tooltip = NSLocalizedString("Window is on every Space", comment: "")
    }

    func setSpaceNumber(_ number: Int) {
        icons[Self.spaceIdx].symbol = Self.symbolForSpace(number)
        icons[Self.spaceIdx].tooltip = String(format: NSLocalizedString("Window is on Space %d", comment: ""), number)
    }

    static func symbolForSpace(_ number: Int) -> String {
        let (base, offset) = number <= 9
            ? (Symbols.circledNumber0.rawValue, number * 2)
            : (Symbols.circledNumber10.rawValue, number - 10)
        return String(UnicodeScalar(Int(base.unicodeScalars.first!.value) + offset)!)
    }

    var spaceVisible: Bool { icons[Self.spaceIdx].visible }

    func layoutIcons(hWidth: CGFloat, hHeight: CGFloat, edgeInsets: CGFloat) {
        let indicatorSpace = totalWidth
        assignIfDifferent(&frame.size.width, indicatorSpace)
        assignIfDifferent(&frame.size.height, hHeight)
        let isLTR = App.shared.userInterfaceLayoutDirection == .leftToRight
        assignIfDifferent(&frame.origin.x, isLTR ? edgeInsets + hWidth - indicatorSpace : edgeInsets)
        assignIfDifferent(&frame.origin.y, edgeInsets)
        tooltipsDirty = true
        needsDisplay = true
    }

    func ensureTooltipsInstalled() {
        guard tooltipsDirty else { return }
        tooltipsDirty = false
        removeAllToolTips()
        tooltipStrings.removeAll()
        forEachVisibleIcon { icon, rect in
            guard let tooltip = icon.tooltip else { return }
            tooltipStrings[addToolTip(rect, owner: self, userData: nil)] = tooltip
        }
    }

    /// The tooltip rects and the glyphs must land in the same slots, so both get their geometry
    /// here: icons fill from the trailing edge inwards, one `iconWidth` cell each.
    private func forEachVisibleIcon(_ body: (Icon, NSRect) -> Void) {
        let iconWidth = TilesView.layoutCache.iconWidth
        let iconHeight = TilesView.layoutCache.iconHeight
        let isLTR = App.shared.userInterfaceLayoutDirection == .leftToRight
        let yOffset = ((frame.height - iconHeight) / 2).rounded()
        var offset = CGFloat(0)
        for icon in icons {
            guard icon.visible else { continue }
            offset += iconWidth
            let x = isLTR ? frame.width - offset : offset - iconWidth
            body(icon, NSRect(x: x, y: yOffset, width: iconWidth, height: iconHeight))
        }
    }

    // periphery:ignore - NSViewToolTipOwner, called by AppKit through the ObjC runtime
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        return tooltipStrings[tag] ?? ""
    }

    override func draw(_ dirtyRect: NSRect) {
        guard visibleCount > 0 else { return }
        forEachVisibleIcon { icon, rect in
            guard icon.groupSize == 0 else { return Self.drawWindowGroup(icon.groupSize, in: rect) }
            Self.cachedAttrString(for: icon.symbol).draw(at: rect.origin)
        }
    }

    /// Two panes for up to two windows, three tiles from three. Drawn to the measurements of the circled Space
    /// number beside it (bundled font at 11, 12 and 14 pt): circle diameter = point size, line = 0.09 of it,
    /// center 0.52 × point size − 1.6 below the cell's top. A square looks as large as a circle at 0.88 of it.
    private static func drawWindowGroup(_ windowCount: Int, in cell: NSRect) {
        let pointSize = (Appearance.fontHeight * 0.85).rounded()
        let line = pointSize * 0.09
        let side = pointSize * 0.88
        let box = NSRect(x: cell.midX - side / 2, y: cell.minY + pointSize * 0.52 - 1.6 - side / 2, width: side, height: side)
            .insetBy(dx: line / 2, dy: line / 2)
        let path = windowCount < 3 ? twoPanes(box) : threeTiles(box, gap: line * 1.8)
        path.lineWidth = line
        Appearance.fontColor.setStroke()
        path.stroke()
    }

    private static func twoPanes(_ box: NSRect) -> NSBezierPath {
        let path = NSBezierPath(roundedRect: box, xRadius: box.width * 0.24, yRadius: box.width * 0.24)
        path.move(to: NSPoint(x: box.midX, y: box.minY))
        path.line(to: NSPoint(x: box.midX, y: box.maxY))
        return path
    }

    private static func threeTiles(_ box: NSRect, gap: CGFloat) -> NSBezierPath {
        let size = (box.width - gap) / 2
        let path = NSBezierPath()
        for tile in [NSRect(x: box.minX, y: box.minY, width: size, height: box.height),
                     NSRect(x: box.maxX - size, y: box.minY, width: size, height: size),
                     NSRect(x: box.maxX - size, y: box.maxY - size, width: size, height: size)] {
            path.appendRoundedRect(tile, xRadius: size * 0.28, yRadius: size * 0.28)
        }
        return path
    }
}
