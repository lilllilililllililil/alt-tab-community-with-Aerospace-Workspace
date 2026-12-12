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
        let betaView = TableGroupSetView(originalViews: [Self.makeBetaTable()], padding: 0)
        return TableGroupSetView(originalViews: [illustratedImageView, showHideView, advancedView, betaView], padding: 0)
    }

    private static func makeBetaTable() -> TableGroupView {
        let table = TableGroupView(title: "Beta", width: CustomizeStyleSheet.width)
        table.addRow(TableGroupView.Row(leftTitle: "Custom accent color",
            rightViews: [LabelAndControl.makeSwitch("customAccentColor")]))
        table.addRow(TableGroupView.Row(leftTitle: "Accent color in light mode", rightViews: [makeColorWell("accentColorLight")]))
        table.addRow(TableGroupView.Row(leftTitle: "Accent color in dark mode", rightViews: [makeColorWell("accentColorDark")]))
        table.addRow(TableGroupView.Row(leftTitle: "Precise size", subTitle: "Thumbnails style. Replaces the Small, Medium and Large sizes.",
            rightViews: [LabelAndControl.makeSwitch("preciseSize")]))
        table.addRow(TableGroupView.Row(leftTitle: "Thumbnail height",
            rightViews: makeSlider("preciseThumbnailHeight", 10, 40, "% of screen")))
        table.addRow(TableGroupView.Row(leftTitle: "Icon size", rightViews: makeSlider("preciseIconSize", 12, 40, "pt")))
        table.addRow(TableGroupView.Row(leftTitle: "Text size", rightViews: makeSlider("preciseFontSize", 11, 22, "pt")))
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

    private static func makeSlider(_ key: String, _ min: Double, _ max: Double, _ unit: String) -> [NSView] {
        let views = LabelAndControl.makeLabelWithSlider("", key, min, max, Int(max - min) + 1, true, unit, width: 140)
        let value = views[2] as! NSTextField
        value.alignment = .right
        value.fit(90, value.fittingSize.height)
        return [views[1], value]
    }

    private func showTitlesIllustratedImage() {
        illustratedImageView.highlight(true, Preferences.showTitles.image.name)
    }
}
