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

/// Settings still being tried out, as two sections of the Appearance tab, which scrolls
enum BetaAppearanceSettings {
    static func makeViews() -> [NSView] {
        let accent = TableGroupView(title: "Accent color (beta)", width: SettingsWindow.contentWidth)
        accent.addRow(TableGroupView.Row(leftTitle: "Own accent color", subTitle: "Left: light mode. Right: dark mode.",
            rightViews: [makeColorWell("accentColorLight"), makeColorWell("accentColorDark"),
                         LabelAndControl.makeSwitch("customAccentColor")]))
        accent.addRow(TableGroupView.Row(leftTitle: "Accent opacity", subTitle: "The selected card's frame and fill.",
            rightViews: makeSlider("accentOpacity", 10, 100, "%")))
        accent.addRow(TableGroupView.Row(leftTitle: "Preview frame opacity", subTitle: "The frame around the full-size preview.",
            rightViews: makeSlider("previewBorderOpacity", 0, 100, "%")))
        let size = TableGroupView(title: "Precise size (beta)", width: SettingsWindow.contentWidth)
        size.addRow(TableGroupView.Row(leftTitle: "Precise size",
            subTitle: "Thumbnails style. While on, it replaces the Small, Medium and Large sizes above.",
            rightViews: [LabelAndControl.makeSwitch("preciseSize")]))
        size.addRow(TableGroupView.Row(leftTitle: "Rows", subTitle: "How many rows of cards fit in the switcher.",
            rightViews: makeSlider("preciseRows", 1, 6, "")))
        size.addRow(TableGroupView.Row(leftTitle: "Switcher height", rightViews: makeSlider("preciseSwitcherHeight", 40, 100, "% of screen")))
        size.addRow(TableGroupView.Row(leftTitle: "Switcher width", rightViews: makeSlider("preciseSwitcherWidth", 40, 100, "% of screen")))
        size.addRow(TableGroupView.Row(leftTitle: "Space between cards", rightViews: makeSlider("preciseWindowGap", 0, 40, "pt")))
        size.addRow(TableGroupView.Row(leftTitle: "Space between rows", rightViews: makeSlider("preciseRowGap", 0, 40, "pt")))
        size.addRow(TableGroupView.Row(leftTitle: "Icon size", rightViews: makeSlider("preciseIconSize", 12, 40, "pt")))
        size.addRow(TableGroupView.Row(leftTitle: "Text size", rightViews: makeSlider("preciseFontSize", 11, 22, "pt")))
        let edge = TableGroupView(title: "Window edge (beta)", width: SettingsWindow.contentWidth)
        for (theme, suffix) in [("light", "Light"), ("dark", "Dark")] {
            edge.addRow(TableGroupView.Row(leftTitle: "In \(theme) mode", subTitle: "Border color on the left.",
                rightViews: [makeColorWell("windowEdgeColor" + suffix), makeEdgeDropdown("windowEdge" + suffix)]))
            edge.addRow(TableGroupView.Row(leftTitle: "Border opacity in \(theme) mode",
                rightViews: makeSlider("windowEdgeOpacity" + suffix, 0, 100, "%")))
        }
        edge.addRow(TableGroupView.Row(leftTitle: "Border width", subTitle: "In pixels: 1 is the thinnest line the screen can show.",
            rightViews: makeSlider("windowEdgeWidth", 1, 8, "px")))
        edge.addRow(TableGroupView.Row(leftTitle: "Space to border", rightViews: makeSlider("windowEdgeGap", 0, 12, "pt")))
        return [accent, size, edge]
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

    private static func makeColorWell(_ key: String) -> NSColorWell {
        let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 24))
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        well.color = NSColor(hexString: CachedUserDefaults.string(key)) ?? .systemAccentColor
        well.onAction = { control in Preferences.set(key, (control as! NSColorWell).color.hexString) }
        return well
    }

    /// One look for every beta slider: same track width, no tick marks, value in a fixed-width column
    static func makeSlider(_ key: String, _ min: Double, _ max: Double, _ unit: String) -> [NSView] {
        let views = LabelAndControl.makeLabelWithSlider("", key, min, max, 0, false, unit, width: 160)
        // a change rebuilds the switcher's layout: once on release, not on every step of a drag
        (views[1] as! NSSlider).isContinuous = false
        let value = views[2] as! NSTextField
        value.alignment = .right
        value.fit(96, value.fittingSize.height)
        return [views[1], value]
    }
}
