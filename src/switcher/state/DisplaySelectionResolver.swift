import Foundation

enum DisplaySelectionResolver {
    /// A focus change this soon after a click is that click's consequence, not a separate action: clicking the
    /// desktop activates Finder, whose key window can be on another display. The click already named the display.
    static let clickPrecedence: TimeInterval = 1

    static func preferredUuid(_ selectedUuid: String?, _ connectedUuids: [String], _ fallbackUuid: String?) -> String? {
        guard !connectedUuids.isEmpty else { return nil }
        if let selectedUuid, connectedUuids.contains(selectedUuid) { return selectedUuid }
        if let fallbackUuid, connectedUuids.contains(fallbackUuid) { return fallbackUuid }
        return connectedUuids.first
    }

    static func focusIsActivity(secondsSinceClick: TimeInterval) -> Bool {
        secondsSinceClick >= clickPrecedence
    }
}
