import Cocoa

/// What this fork adds, in one tab of its own: AeroSpace workspace cards, windows that share a card, colors, edges
/// and sizes. Colors and edges are kept per theme, and only the sections of the theme AltTab itself is set to are
/// shown: both when it follows the system.
enum ExtrasTab {
    static func initTab() -> NSView {
        let aeroSpace = TableGroupView(title: "AeroSpace workspaces", width: SettingsWindow.contentWidth)
        aeroSpace.addRow(TableGroupView.Row(leftTitle: "Group AeroSpace workspaces 2–5",
            subTitle: "Workspaces 2–5 become one card each. Other windows stay as they are.",
            rightViews: [LabelAndControl.makeSwitch("aeroSpaceWorkspaceCards")]))
        aeroSpace.addRow(TableGroupView.Row(leftTitle: "AeroSpace card style",
            rightViews: [LabelAndControl.makeDropdown("aeroSpaceCardStyle", AeroSpaceCardStylePreference.allCases)]))
        aeroSpace.addRow(TableGroupView.Row(leftTitle: "Gap between windows in a card",
            rightViews: makeNumberField("aeroSpaceCardGap", 0, 12, "pt")))
        aeroSpace.addRow(TableGroupView.Row(leftTitle: "AeroSpace card icon",
            subTitle: "Two panes for up to two windows, three tiles from three.",
            rightViews: [LabelAndControl.makeSwitch("aeroSpaceCardIcon")]))
        let shared = TableGroupView(title: "Windows in one card", width: SettingsWindow.contentWidth)
        shared.addRow(TableGroupView.Row(leftTitle: "Group dialogs with their window",
            subTitle: "A window that blocks its app is shown on top of the window it covers, as one card.",
            rightViews: [LabelAndControl.makeSwitch("groupModalWindows")]))
        let openExceptions = NSButton(title: "Choose apps…", target: nil, action: nil)
        openExceptions.bezelStyle = .rounded
        openExceptions.onAction = { _ in SettingsWindow.shared?.navigateToSection("exceptions") }
        shared.addRow(TableGroupView.Row(leftTitle: "Stack windows of chosen apps",
            subTitle: "Turned on per app in Exceptions. Each such app gets one card while a shortcut shows windows of several apps, the window used last on top.",
            rightViews: [openExceptions]))
        let diagnostics = TableGroupView(title: "Diagnostics", width: SettingsWindow.contentWidth)
        diagnostics.addRow(TableGroupView.Row(leftTitle: "Window details log",
            subTitle: "On each ⌘Tab, writes what AltTab knows about each window to ~/Library/Logs/AltTab/window-details.txt. Turning it off deletes that file.",
            rightViews: [LabelAndControl.makeSwitch("windowDetailsLog", extraAction: { _ in WindowDetailsLog.deleteIfOff() })]))
        let views: [NSView] = [aeroSpace, shared] + makeAppearanceViews() + [diagnostics]
        let view = TableGroupSetView(originalViews: views, titleTableGroupSpacing: 15, padding: 0, bottomPadding: 0)
        refreshThemeTables()
        return view
    }

    private static weak var lightTable: NSView?
    private static weak var darkTable: NSView?

    private static func makeAppearanceViews() -> [NSView] {
        let common = TableGroupView(title: "Colors and edges", width: SettingsWindow.contentWidth)
        common.addRow(TableGroupView.Row(leftTitle: "Own accent color", subTitle: "Its color is set per theme below.",
            rightViews: [LabelAndControl.makeSwitch("customAccentColor")]))
        common.addRow(TableGroupView.Row(leftTitle: "Accent opacity", subTitle: "The selected card's frame and fill.",
            rightViews: makeNumberField("accentOpacity", 10, 100, "%")))
        common.addRow(TableGroupView.Row(leftTitle: "Preview frame opacity", subTitle: "The frame around the full-size preview.",
            rightViews: makeNumberField("previewBorderOpacity", 0, 100, "%")))
        common.addRow(TableGroupView.Row(leftTitle: "Border width and space",
            subTitle: "Width in pixels, where 1 is the thinnest line. Space in points, between window and border.",
            rightViews: makeNumberField("windowEdgeWidth", 1, 8, "px") + makeNumberField("windowEdgeGap", 0, 12, "pt")))
        let light = makeThemeTable("Light theme", "Light")
        let dark = makeThemeTable("Dark theme", "Dark")
        lightTable = light
        darkTable = dark
        let size = TableGroupView(title: "Precise size", width: SettingsWindow.contentWidth)
        size.addRow(TableGroupView.Row(leftTitle: "Precise size",
            subTitle: "Thumbnails style. While on, it replaces the Small, Medium and Large sizes above.",
            rightViews: [LabelAndControl.makeSwitch("preciseSize")]))
        size.addRow(TableGroupView.Row(leftTitle: "Rows", subTitle: "How many rows of cards fit in the switcher.",
            rightViews: makeNumberField("preciseRows", 1, 6)))
        size.addRow(TableGroupView.Row(leftTitle: "Switcher width and height", subTitle: "In % of the screen.",
            rightViews: makeNumberField("preciseSwitcherWidth", 40, 100) + makeNumberField("preciseSwitcherHeight", 40, 100, "%")))
        size.addRow(TableGroupView.Row(leftTitle: "Space between cards and rows",
            rightViews: makeNumberField("preciseWindowGap", 0, 40) + makeNumberField("preciseRowGap", 0, 40, "pt")))
        size.addRow(TableGroupView.Row(leftTitle: "Icon and text size",
            rightViews: makeNumberField("preciseIconSize", 12, 40) + makeNumberField("preciseFontSize", 11, 22, "pt")))
        return [common, light, dark, size]
    }

    /// Called once the sections are in place, and when AltTab's theme setting changes
    static func refreshThemeTables() {
        let theme = Preferences.appearanceTheme
        setVisible(lightTable, theme != .dark)
        setVisible(darkTable, theme != .light)
    }

    private static func setVisible(_ table: NSView?, _ visible: Bool) {
        guard let table else { return }
        table.isHidden = !visible
        // the stack holding the sections puts a spacer above each titled one
        guard let stack = table.superview as? NSStackView, let index = stack.arrangedSubviews.firstIndex(of: table), index > 0 else { return }
        stack.arrangedSubviews[index - 1].isHidden = !visible
    }

    private static func makeThemeTable(_ title: String, _ suffix: String) -> TableGroupView {
        let table = TableGroupView(title: title, width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: "Accent color", rightViews: [makeColorWell("accentColor" + suffix)]))
        table.addRow(TableGroupView.Row(leftTitle: "Around windows", rightViews: [makeEdgeDropdown("windowEdge" + suffix)]))
        table.addRow(TableGroupView.Row(leftTitle: "Border color and opacity",
            rightViews: [makeColorWell("windowEdgeColor" + suffix)] + makeNumberField("windowEdgeOpacity" + suffix, 0, 100, "%")))
        table.addRow(TableGroupView.Row(leftTitle: "App icon shadow", rightViews: [LabelAndControl.makeSwitch("appIconShadow" + suffix)]))
        return table
    }

    private static func makeColorWell(_ key: String) -> NSColorWell {
        let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 24))
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        well.color = NSColor(hexString: CachedUserDefaults.string(key)) ?? .systemAccentColor
        well.onAction = { control in Preferences.set(key, (control as! NSColorWell).color.hexString) }
        return well
    }

    private static func makeEdgeDropdown(_ key: String) -> NSPopUpButton {
        let dropdown = PopupButtonLikeSystemSettings()
        dropdown.addItems(withTitles: WindowEdge.allCases.map { $0.title })
        dropdown.selectItem(at: WindowEdge.allCases.firstIndex { $0.rawValue == CachedUserDefaults.string(key) } ?? 0)
        dropdown.onAction = { control in
            Preferences.set(key, WindowEdge.allCases[(control as! NSPopUpButton).indexOfSelectedItem].rawValue)
        }
        return dropdown
    }

    /// A number to type, with −/+ beside it; out-of-range input snaps to the nearest limit
    static func makeNumberField(_ key: String, _ min: Int, _ max: Int, _ unit: String? = nil) -> [NSView] {
        let value = Swift.min(max, Swift.max(min, CachedUserDefaults.int(key)))
        let field = NSTextField(string: String(value))
        field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 40).isActive = true
        field.cell?.sendsActionOnEndEditing = true
        let stepper = NSStepper()
        stepper.minValue = Double(min)
        stepper.maxValue = Double(max)
        stepper.increment = 1
        stepper.integerValue = value
        let save = { [weak field, weak stepper] (value: Int) in
            let clamped = Swift.min(max, Swift.max(min, value))
            field?.stringValue = String(clamped)
            stepper?.integerValue = clamped
            // read as an Int: the cache keeps a key's first-read type, and `string()` force-casts it
            guard clamped != CachedUserDefaults.int(key) else { return }
            Preferences.set(key, String(clamped))
        }
        stepper.onAction = { control in save((control as! NSStepper).integerValue) }
        field.onAction = { control in save(Int((control as! NSTextField).stringValue.filter(\.isNumber)) ?? min) }
        guard let unit else { return [field, stepper] }
        let label = NSTextField(labelWithString: unit)
        label.textColor = .secondaryLabelColor
        return [field, stepper, label]
    }
}
