import Cocoa

/// A window that blocks the rest of its app shares one card with the window it covers: that window faded
/// underneath, the dialog on top where it really sits. Selecting the card focuses the dialog, which is where
/// the app sends focus anyway.
///
/// What makes a window blocking, with no list of apps:
/// - accessibility's `AXModal`, read in the same batch as the window's title;
/// - behaviour: AltTab focused another window of the app, and the app gave focus to this one instead.
///
/// A pairing lasts only while the dialog is more recently focused than the window under it: once that window
/// gets focus again, the dialog was not blocking it, and the two go back to separate cards.
final class ModalWindowCards {
    static let shared = ModalWindowCards()

    struct Card {
        let dialog: Window
        let parent: Window
        let evidence: String
    }

    private var cardsByDialog = [CGWindowID: Card]()
    /// Dialogs seen taking focus from another window of their app, and the window they took it from
    private var learnedParents = [CGWindowID: CGWindowID]()
    private var focusRequest = 0
    private static let focusSettleDelay = 0.8
    private static let fadedParentOpacity: Float = 0.45

    func card(for window: Window) -> Card? { window.cgWindowId.flatMap { cardsByDialog[$0] } }

    /// Watches where focus lands after AltTab focuses `window`: one look at state AltTab already keeps
    func noteFocusRequest(_ window: Window) {
        guard Preferences.groupModalWindows, let wid = window.cgWindowId else { return }
        let pid = window.application.pid
        focusRequest &+= 1
        let request = focusRequest
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.focusSettleDelay) { [weak self] in
            guard let self, request == self.focusRequest else { return }
            let context = AttentionEngine.currentUserContext
            guard context.pid == pid, let focused = context.wid, focused != wid,
                  let dialog = Windows.byWindowId[focused], !dialog.isFullscreen,
                  !(window.tabbedSiblingWids ?? []).contains(focused) else { return }
            self.learnedParents[focused] = wid
            WindowDetailsLog.note("learned: focusing \(wid) of \(window.application.localizedName ?? "?") landed on \(focused)")
        }
    }

    /// Runs on every show, over windows already in memory: no AX or WindowServer call
    func applyProjection() {
        cardsByDialog.removeAll(keepingCapacity: true)
        learnedParents = learnedParents.filter { Windows.byWindowId[$0.key] != nil }
        guard Preferences.groupModalWindows else { return }
        for dialog in Windows.list where dialog.shouldShowTheUser && !dialog.isFullscreen && !dialog.isMinimized {
            guard let wid = dialog.cgWindowId else { continue }
            let isModal = dialog.semanticSurface?.isModal == true
            guard isModal || learnedParents[wid] != nil,
                  let parent = parentWindow(of: dialog, preferred: learnedParents[wid]) else { continue }
            guard dialog.lastFocusOrder < parent.lastFocusOrder else {
                learnedParents[wid] = nil
                continue
            }
            parent.shouldShowTheUser = false
            cardsByDialog[wid] = Card(dialog: dialog, parent: parent, evidence: isModal ? "AXModal" : "focus redirect")
        }
        WindowDetailsLog.writeSnapshot(cardsByDialog, learnedParents)
    }

    /// The window a dialog covers: the one it was seen blocking, else the most recently focused window of the
    /// same app under its centre, else that app's most recently focused window
    private func parentWindow(of dialog: Window, preferred: CGWindowID?) -> Window? {
        let siblings = Windows.list.filter {
            $0 !== dialog && $0.application.pid == dialog.application.pid && !$0.isWindowlessApp && !$0.isMinimized
                && $0.cgWindowId.map { cardsByDialog[$0] == nil } ?? false
        }.sorted { $0.lastFocusOrder < $1.lastFocusOrder }
        if let preferred, let parent = siblings.first(where: { $0.cgWindowId == preferred }) { return parent }
        guard let center = dialog.frame.map({ CGPoint(x: $0.midX, y: $0.midY) }) else { return siblings.first }
        return siblings.first { $0.frame?.contains(center) == true } ?? siblings.first
    }

    func previewSize(for window: Window) -> NSSize? {
        guard let card = card(for: window), let area = Self.area(card) else { return nil }
        return area.size
    }

    private static func area(_ card: Card) -> CGRect? {
        guard let dialog = card.dialog.thumbnailArea, let parent = card.parent.thumbnailArea else { return nil }
        return dialog.union(parent)
    }

    /// Draws the parent faded and the dialog over it, both where they sit relative to each other
    func configurePresentation(in view: TileView, for window: Window) {
        view.modalCardLayers.forEach { $0.removeFromSuperlayer() }
        view.modalCardLayers.removeAll()
        guard let card = card(for: window), !view.thumbnail.isHidden, let area = Self.area(card),
              area.width > 0, area.height > 0 else { return }
        let canvas = view.thumbnail.frame
        let scale = min(canvas.width / area.width, canvas.height / area.height)
        view.thumbnail.isHidden = true
        for (member, opacity) in [(card.parent, Self.fadedParentOpacity), (card.dialog, Float(1))] {
            guard let frame = member.thumbnailArea else { continue }
            let layer = LightImageLayer()
            if member.thumbnail == nil { layer.contentsGravity = .resizeAspect }
            layer.updateContents(member.thumbnail ?? .cgImage(member.icon),
                NSSize(width: max(1, frame.width * scale), height: max(1, frame.height * scale)))
            layer.frame.origin = CGPoint(x: canvas.midX + (frame.minX - area.midX) * scale,
                                         y: canvas.midY + (frame.minY - area.midY) * scale)
            layer.opacity = opacity
            view.layer?.addSublayer(layer)
            view.modalCardLayers.append(layer)
        }
    }
}

/// Beta diagnostics: what AltTab knows about every window, written on each show while the setting is on
enum WindowDetailsLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AltTab/window-details.txt")
    private static var notes = [String]()
    private static let queue = DispatchQueue(label: "window-details-log", qos: .utility)

    static func deleteIfOff() {
        guard !Preferences.windowDetailsLog else { return }
        notes.removeAll()
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    static func note(_ line: String) {
        guard Preferences.windowDetailsLog else { return }
        notes = Array((notes + ["\(Date()) \(line)"]).suffix(50))
    }

    static func writeSnapshot(_ cards: [CGWindowID: ModalWindowCards.Card], _ learned: [CGWindowID: CGWindowID]) {
        guard Preferences.windowDetailsLog else { return }
        var lines = ["AltTab window details, \(Date())", "",
                     "app | wid | title | role/subrole | modal | main | focus rank | frame | shown | card"]
        for window in Windows.list.sorted(by: { $0.lastFocusOrder < $1.lastFocusOrder }) {
            let wid = window.cgWindowId ?? 0
            let semantic = window.semanticSurface
            let card = cards[wid].map { "dialog over \($0.parent.cgWindowId ?? 0) (\($0.evidence))" }
                ?? cards.values.first(where: { $0.parent === window }).map { "under \($0.dialog.cgWindowId ?? 0)" } ?? ""
            lines.append([window.application.localizedName ?? "?", "\(wid)", "\"\(window.title)\"",
                          "\(semantic?.role ?? "-")/\(semantic?.subrole ?? "-")", "\(semantic?.isModal.map(String.init) ?? "-")",
                          "\(window.isMainWindow)", "\(window.lastFocusOrder)",
                          window.frame.map { NSStringFromRect($0) } ?? "-", "\(window.shouldShowTheUser)", card]
                .joined(separator: " | "))
        }
        lines += ["", "learned: \(learned.map { "\($0.key) over \($0.value)" }.joined(separator: ", "))", ""] + notes
        let text = lines.joined(separator: "\n")
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
