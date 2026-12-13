import Cocoa

class CustomizeStyleSheet: SheetWindow {
    // Local labels (rows owned by this sheet). The Show/Hide rows below are sourced from
    // `ShowHideIllustratedView`'s static constants so each NSLocalizedString call lives in
    // exactly one place across the codebase.
    private static let labelShowTitles = NSLocalizedString("Show titles", comment: "")
    private static let labelTitleTruncation = NSLocalizedString("Title truncation", comment: "")

    /// Pre-build search index for the open-button. See `SettingsSearchIndex.sheetSearchableStrings`.
    static let searchableStrings: [String] = [
        labelShowTitles,
        labelTitleTruncation,
        ShowHideIllustratedView.hideStatusIconsLabel,
        ShowHideIllustratedView.hideStatusIconsSubtitle,
        ShowHideIllustratedView.hideSpaceNumberLabelsLabel,
        ShowHideIllustratedView.hideSpace1NumberLabelLabel,
        ShowHideIllustratedView.hideColoredCirclesLabel,
        IllustratedImageThemeView.placeholderLabelText,
    ] + ShowTitlesPreference.allCases.map { $0.localizedString }
      + TitleTruncationPreference.allCases.map { $0.localizedString }

    static let illustratedImageWidth = width

    let style = Preferences.appearanceStyle
    var illustratedImageView: IllustratedImageThemeView!
    var showHideIllustratedView: ShowHideIllustratedView!

    override func makeContentView() -> NSView {
        // This sheet carries only the style-tied GLOBAL toggles. Anything per-shortcut
        // (`showAppsOrWindows`, `showTabsAsWindows`) belongs in `ControlsTab` instead.
        illustratedImageView = IllustratedImageThemeView(style, CustomizeStyleSheet.illustratedImageWidth)
        showHideIllustratedView = ShowHideIllustratedView(style, illustratedImageView)
        let showHideView = showHideIllustratedView.makeView()
        let advancedTable = TableGroupView(width: CustomizeStyleSheet.width)
        let showTitles = TableGroupView.Row(leftTitle: Self.labelShowTitles,
            rightViews: [LabelAndControl.makeDropdown(
                "showTitles", ShowTitlesPreference.allCases, extraAction: { [weak self] _ in
                    self?.showTitlesIllustratedImage()
                })])
        advancedTable.addRow(showTitles, onMouseEntered: { [weak self] _, _ in
            self?.showTitlesIllustratedImage()
        })
        let titleTruncation = TableGroupView.Row(leftTitle: Self.labelTitleTruncation,
            rightViews: LabelAndControl.makeRadioButtons("titleTruncation", TitleTruncationPreference.allCases))
        advancedTable.addRow(titleTruncation)
        advancedTable.onMouseExited = { [weak self] event, view in
            guard let self else { return }
            IllustratedImageThemeView.resetImage(self.illustratedImageView, event, view)
        }
        let advancedView = TableGroupSetView(originalViews: [advancedTable], padding: 0)
        return TableGroupSetView(originalViews: [illustratedImageView, showHideView, advancedView], padding: 0)
    }

    private func showTitlesIllustratedImage() {
        illustratedImageView.highlight(true, Preferences.showTitles.image.name)
    }
}

/// Settings still being tried out, as sections of the Appearance tab. Colors and edges are kept per theme, and
/// only the sections of the theme AltTab itself is set to are shown: both when it follows the system.
enum BetaAppearanceSettings {
    private static weak var lightTable: NSView?
    private static weak var darkTable: NSView?

    static func makeViews() -> [NSView] {
        let common = TableGroupView(title: "Colors and edges (beta)", width: SettingsWindow.contentWidth)
        common.addRow(TableGroupView.Row(leftTitle: "Own accent color", subTitle: "Its color is set per theme below.",
            rightViews: [LabelAndControl.makeSwitch("customAccentColor")]))
        common.addRow(TableGroupView.Row(leftTitle: "Accent opacity", subTitle: "The selected card's frame and fill.",
            rightViews: makeNumberField("accentOpacity", 10, 100, "%")))
        common.addRow(TableGroupView.Row(leftTitle: "Preview frame opacity", subTitle: "The frame around the full-size preview.",
            rightViews: makeNumberField("previewBorderOpacity", 0, 100, "%")))
        common.addRow(TableGroupView.Row(leftTitle: "Border width and space",
            subTitle: "Width in pixels, where 1 is the thinnest line. Space in points, between window and border.",
            rightViews: makeNumberField("windowEdgeWidth", 1, 8, "px") + makeNumberField("windowEdgeGap", 0, 12, "pt")))
        let light = makeThemeTable("Light theme (beta)", "Light")
        let dark = makeThemeTable("Dark theme (beta)", "Dark")
        lightTable = light
        darkTable = dark
        let size = TableGroupView(title: "Precise size (beta)", width: SettingsWindow.contentWidth)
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
