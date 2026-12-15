import Cocoa

/// The windows of apps the user picked share one card while a shortcut shows windows of several apps: the window
/// focused last on top, older ones behind it, each a step up and to the right. The card stands for the top window,
/// so choosing it focuses that one; the others are one shortcut away, set to show only the active app.
///
/// Dialog cards and AeroSpace workspace cards are made first, and their windows stay out of a stack, as do
/// minimized and fullscreen windows.
final class AppWindowStacks {
    static let shared = AppWindowStacks()

    /// Windows of one app, the most recently focused first: the first one is the card
    private var stacksByTop = [CGWindowID: [Window]]()
    private static let drawnLimit = 3
    private static let backOpacities: [Float] = [1, 0.8, 0.6]

    func stack(for window: Window) -> [Window]? { window.cgWindowId.flatMap { stacksByTop[$0] } }

    /// Runs on every show, over windows already in memory: no AX or WindowServer call
    func applyProjection() {
        stacksByTop.removeAll(keepingCapacity: true)
        // picked per app in Exceptions, matched by bundle-id prefix like the other exception rules
        let ids = Preferences.exceptions.filter { $0.stack && !$0.bundleIdentifier.isEmpty }.map { $0.bundleIdentifier }
        guard !ids.isEmpty, Self.showsSeveralApps else { return }
        let candidates = Windows.list.filter { window in
            window.shouldShowTheUser && !window.isWindowlessApp && !window.isMinimized && !window.isFullscreen
                && window.cgWindowId != nil
                && window.application.bundleIdentifier.map { id in ids.contains { id.hasPrefix($0) } } == true
                && ModalWindowCards.shared.card(for: window) == nil
                && AeroSpaceWorkspaceCards.shared.card(for: window) == nil
        }
        for windows in Dictionary(grouping: candidates, by: { $0.application.pid }).values where windows.count > 1 {
            let ordered = windows.sorted { $0.lastFocusOrder < $1.lastFocusOrder }
            ordered.dropFirst().forEach { $0.shouldShowTheUser = false }
            stacksByTop[ordered[0].cgWindowId!] = ordered
        }
    }

    /// Only the active app, or the app under the cursor, is one app: its windows stay apart
    private static var showsSeveralApps: Bool {
        let apps = Preferences.appsToShow[SwitcherSession.activeShortcutIndex]
        return apps != .active && apps != .appUnderCursor
    }

    /// The card takes the top window's shape
    func previewSize(for window: Window) -> NSSize? {
        guard stack(for: window) != nil else { return nil }
        return window.thumbnailArea?.size ?? window.size
    }

    /// Draws the stack in the thumbnail's place: each window fitted to the same box, the older ones behind
    func configurePresentation(in view: TileView, for window: Window) {
        view.stackCardLayers.forEach { $0.removeFromSuperlayer() }
        view.stackCardLayers.removeAll()
        guard let stack = stack(for: window), !view.thumbnail.isHidden else { return }
        let canvas = view.thumbnail.frame
        guard canvas.width > 0, canvas.height > 0 else { return }
        let drawn = Array(stack.prefix(Self.drawnLimit))
        let steps = CGFloat(drawn.count - 1)
        let step = (max(4, min(canvas.width, canvas.height) * 0.05)).rounded()
        let box = CGSize(width: canvas.width - steps * step, height: canvas.height - steps * step)
        guard box.width > 0, box.height > 0 else { return }
        view.thumbnail.isHidden = true
        let shadow = WindowEdge.current == .shadow ? TileView.makeThumbnailShadow(Appearance.imagesShadowColor) : nil
        for (depth, member) in drawn.enumerated().reversed() {
            let source = member.thumbnailArea?.size ?? member.size ?? box
            let scale = min(box.width / max(1, source.width), box.height / max(1, source.height))
            let size = NSSize(width: max(1, source.width * scale), height: max(1, source.height * scale))
            // the box of the window `depth` places back, then the window centred in it
            let boxOrigin = CGPoint(x: canvas.minX + CGFloat(depth) * step, y: canvas.minY + (steps - CGFloat(depth)) * step)
            let layer = LightImageLayer()
            if member.thumbnail == nil { layer.contentsGravity = .resizeAspect }
            layer.updateContents(member.thumbnail ?? .cgImage(member.icon), size)
            layer.frame.origin = CGPoint(x: boxOrigin.x + (box.width - size.width) / 2, y: boxOrigin.y + (box.height - size.height) / 2)
            layer.opacity = Self.backOpacities[depth]
            layer.applyShadow(shadow)
            view.layer?.addSublayer(layer)
            view.stackCardLayers.append(layer)
        }
    }
}
