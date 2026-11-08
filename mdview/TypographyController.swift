// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit

extension Notification.Name {
    static let mdviewTypographyChanged = Notification.Name("mdviewTypographyChanged")
}

/// Which of the two text views a font setting is for: the rendered reading view, or
/// the Markdown source editor. Each has its own typeface, size, and line spacing.
enum TypographyTarget {
    case reading, source
    var familyKey: String { self == .reading ? "fontFamily" : "sourceFontFamily" }
    var faceKey: String { self == .reading ? "fontFace" : "sourceFontFace" }
    var displayNameKey: String { self == .reading ? "fontDisplayName" : "sourceFontDisplayName" }
    var sizeKey: String { self == .reading ? "fontSize" : "sourceFontSize" }
    var lineHeightKey: String { self == .reading ? "lineHeight" : "sourceLineHeight" }
    var title: String { self == .reading ? "Reading font" : "Source font" }
}

enum TypographySettings {
    /// Where settings live. Tests point this at a scratch suite.
    static var store: UserDefaults = .standard
    static let defaults: [String: Any] = [
        "fontFamily": "serif", "fontFace": "", "fontDisplayName": "", "fontSize": 18.0, "lineHeight": 1.68, "contentWidth": 720.0, "theme": "system",
        "sourceFontFamily": "mono", "sourceFontFace": "", "sourceFontDisplayName": "", "sourceFontSize": 15.0, "sourceLineHeight": 1.45
    ]
    static let fractionalKeys: Set<String> = ["lineHeight", "sourceLineHeight"]
    static var current: [String: Any] {
        var settings = defaults
        for key in defaults.keys { if let value = store.object(forKey: "typography.\(key)") { settings[key] = value } }
        return settings
    }
    static func set(_ key: String, _ value: Any) {
        store.set(value, forKey: "typography.\(key)")
        for target in [TypographyTarget.reading, .source] where key == target.familyKey {
            store.removeObject(forKey: "typography.\(target.faceKey)")
            store.removeObject(forKey: "typography.\(target.displayNameKey)")
        }
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func setFont(_ font: NSFont, for target: TypographyTarget = .reading) {
        store.set(font.familyName ?? font.fontName, forKey: "typography.\(target.familyKey)")
        store.set(font.fontName, forKey: "typography.\(target.faceKey)")
        store.set(font.displayName ?? font.fontName, forKey: "typography.\(target.displayNameKey)")
        store.set(min(144, max(6, Double(font.pointSize))), forKey: "typography.\(target.sizeKey)")
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func reset() {
        for key in defaults.keys { store.removeObject(forKey: "typography.\(key)") }
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    /// The font a family preset or an installed face name resolves to. Presets are the
    /// three system designs; anything else is a family name, falling back to the system font.
    static func resolvedFont(family: String, face: String, size: CGFloat) -> NSFont {
        if !face.isEmpty, let font = NSFont(name: face, size: size) { return font }
        let system = NSFont.systemFont(ofSize: size)
        switch family {
        case "serif": return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        case "sans": return system
        case "mono": return .monospacedSystemFont(ofSize: size, weight: .regular)
        default: return NSFont(name: family, size: size) ?? system
        }
    }
    static func font(for target: TypographyTarget) -> NSFont {
        let settings = current
        return resolvedFont(family: settings[target.familyKey] as? String ?? defaults[target.familyKey] as! String,
                            face: settings[target.faceKey] as? String ?? "",
                            size: CGFloat(settings[target.sizeKey] as? Double ?? defaults[target.sizeKey] as! Double))
    }
}


/// A named set of every typography setting, for switching between reading setups.
struct TypographyStyle {
    let name: String
    let settings: [String: Any]
    func matches(_ other: [String: Any]) -> Bool { (settings as NSDictionary).isEqual(to: other) }
}

enum TypographyStyles {
    static let stylesKey = "typography.styles", currentKey = "typography.currentStyle"
    /// Starter styles, written once so the menu is never empty. They are ordinary styles afterwards.
    static let starters: [TypographyStyle] = [
        TypographyStyle(name: "Default", settings: TypographySettings.defaults),
        TypographyStyle(name: "Paper", settings: TypographySettings.defaults.merging(["fontFamily": "Georgia", "fontSize": 19.0, "lineHeight": 1.75, "contentWidth": 680.0, "theme": "light", "sourceFontFamily": "Menlo", "sourceFontSize": 14.0]) { $1 }),
        TypographyStyle(name: "Night Reading", settings: TypographySettings.defaults.merging(["fontSize": 20.0, "lineHeight": 1.8, "contentWidth": 640.0, "theme": "dark"]) { $1 }),
        TypographyStyle(name: "Compact", settings: TypographySettings.defaults.merging(["fontFamily": "sans", "fontSize": 15.0, "lineHeight": 1.5, "contentWidth": 900.0, "sourceFontSize": 13.0, "sourceLineHeight": 1.3]) { $1 })
    ]
    static var all: [TypographyStyle] {
        guard let stored = TypographySettings.store.array(forKey: stylesKey) as? [[String: Any]] else {
            write(starters)
            return starters
        }
        return stored.compactMap { entry in
            guard let name = entry["name"] as? String, let settings = entry["settings"] as? [String: Any] else { return nil }
            return TypographyStyle(name: name, settings: settings)
        }
    }
    private static func write(_ styles: [TypographyStyle]) {
        TypographySettings.store.set(styles.map { ["name": $0.name, "settings": $0.settings] }, forKey: stylesKey)
    }
    /// The last style applied, if the settings still match it exactly.
    static var current: TypographyStyle? {
        guard let name = TypographySettings.store.string(forKey: currentKey), let style = all.first(where: { $0.name == name }) else { return nil }
        return style.matches(TypographySettings.current) ? style : nil
    }
    /// The last style applied, whether or not the settings have drifted since.
    static var lastApplied: TypographyStyle? {
        guard let name = TypographySettings.store.string(forKey: currentKey) else { return nil }
        return all.first { $0.name == name }
    }
    static func save(_ name: String, settings: [String: Any] = TypographySettings.current) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var styles = all.filter { $0.name != trimmed }
        styles.append(TypographyStyle(name: trimmed, settings: settings))
        write(styles)
        TypographySettings.store.set(trimmed, forKey: currentKey)
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func delete(_ name: String) {
        write(all.filter { $0.name != name })
        if TypographySettings.store.string(forKey: currentKey) == name { TypographySettings.store.removeObject(forKey: currentKey) }
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func apply(_ style: TypographyStyle) {
        for key in TypographySettings.defaults.keys { TypographySettings.store.removeObject(forKey: "typography.\(key)") }
        for (key, value) in style.settings where TypographySettings.defaults[key] != nil { TypographySettings.store.set(value, forKey: "typography.\(key)") }
        TypographySettings.store.set(style.name, forKey: currentKey)
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    /// Asks for a name and saves the current settings under it. Uses a sheet on the
    /// document window when there is one, so it reads like every other Mac save prompt.
    static func promptToSave(on window: NSWindow?) {
        let suggestion = lastApplied?.name ?? ""
        guard let window else {
            let alert = NSAlert(); alert.messageText = "Save Typography Style"; alert.informativeText = "Name the current typography settings."
            alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); field.stringValue = suggestion; alert.accessoryView = field
            if alert.runModal() == .alertFirstButtonReturn { save(field.stringValue) }
            return
        }
        FormSheet.present(on: window, title: "Save Typography Style", message: "The reading and source settings are saved together under this name.", confirm: "Save", fields: [.init(label: "Name", placeholder: "My reading setup", value: suggestion)]) { values in
            if let name = values?.first { save(name) }
        }
    }
}

// The font manager holds its target weakly. Keep the display-font action target
// alive independently of the transient typography popover.
final class DisplayFontController: NSObject, NSFontChanging {
    static let shared = DisplayFontController()
    private(set) var target: TypographyTarget = .reading
    private var observer: NSObjectProtocol?
    private var converting = false
    private override init() {
        super.init()
        observer = NotificationCenter.default.addObserver(forName: .mdviewTypographyChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.converting, NSFontPanel.sharedFontPanelExists,
                  NSFontPanel.shared.isVisible else { return }
            NSFontManager.shared.setSelectedFont(TypographySettings.font(for: self.target), isMultiple: false)
        }
    }
    @objc func showFonts(_ sender: Any?) { showFonts(for: .reading, sender: sender) }
    func showFonts(for target: TypographyTarget, sender: Any?) {
        self.target = target
        let documentWindow = NSApp.mainWindow
        let wasVisible = NSFontPanel.sharedFontPanelExists && NSFontPanel.shared.isVisible
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(TypographySettings.font(for: target), isMultiple: false)
        manager.orderFrontFontPanel(sender)
        let note = NSTextField(labelWithString: "\(target.title) · applies to all documents")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.alignment = .center
        note.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        NSFontPanel.shared.accessoryView = note
        let panel = NSFontPanel.shared
        if let documentWindow, let screen = documentWindow.screen,
           !wasVisible || panel.screen != screen {
            let visible = screen.visibleFrame
            let x = min(max(documentWindow.frame.maxX - panel.frame.width - 16, visible.minX), visible.maxX - panel.frame.width)
            let y = min(max(documentWindow.frame.maxY - panel.frame.height - 80, visible.minY), visible.maxY - panel.frame.height)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.makeKeyAndOrderFront(sender)
    }
    func changeFont(_ sender: NSFontManager?) {
        guard let sender else { return }
        converting = true
        defer { converting = false }
        TypographySettings.setFont(sender.convert(TypographySettings.font(for: target)), for: target)
    }
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask { [.collection, .face, .size] }
}

final class TypographyController: NSViewController {
    /// A typeface pop-up for one target: curated presets, the installed face if one is chosen, and the Fonts panel.
    private struct FontChooser {
        let target: TypographyTarget
        let popup = NSPopUpButton()
        let presets: [(title: String, family: String)]
    }
    private let readingFonts = FontChooser(target: .reading, presets: [("New York · Serif", "serif"), ("San Francisco · Sans", "sans"), ("SF Mono · Monospaced", "mono"), ("Georgia", "Georgia"), ("Charter", "Charter"), ("Palatino", "Palatino"), ("Avenir Next", "Avenir Next"), ("Helvetica Neue", "Helvetica Neue")])
    private let sourceFonts = FontChooser(target: .source, presets: [("SF Mono · Monospaced", "mono"), ("San Francisco · Sans", "sans"), ("New York · Serif", "serif"), ("Menlo", "Menlo"), ("Monaco", "Monaco"), ("Courier New", "Courier New")])
    private let themeControl = NSSegmentedControl(labels: ["Auto", "Light", "Dark"], trackingMode: .selectOne, target: nil, action: nil)
    private let stylePopup = NSPopUpButton()
    private var sliders: [String: NSSlider] = [:]
    private var sliderRanges: [String: ClosedRange<Double>] = [:]
    private var values: [String: NSTextField] = [:]
    private var observer: NSObjectProtocol?
    override func loadView() {
        view = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22), stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)])
        let styleRow = NSStackView(); styleRow.orientation = .horizontal; styleRow.spacing = 10
        let heading = NSTextField(labelWithString: "Typography"); heading.font = .systemFont(ofSize: 15, weight: .semibold)
        stylePopup.target = self; stylePopup.action = #selector(styleChanged(_:))
        stylePopup.setAccessibilityLabel("Typography style")
        stylePopup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        styleRow.addArrangedSubview(heading); styleRow.addArrangedSubview(NSView()); styleRow.addArrangedSubview(stylePopup)
        stylePopup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        stack.addArrangedSubview(styleRow); styleRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(16, after: styleRow)
        addHeading("Reading", prominent: false, to: stack)
        addChooser(readingFonts, to: stack)
        addSlider("fontSize", title: "Text size", range: 12...32, to: stack)
        addSlider("lineHeight", title: "Line spacing", range: 1.25...2.0, to: stack)
        addSlider("contentWidth", title: "Page width", range: 480...1000, to: stack)
        themeControl.segmentStyle = .rounded
        themeControl.target = self; themeControl.action = #selector(themeChanged(_:))
        themeControl.setAccessibilityLabel("Appearance")
        stack.addArrangedSubview(themeControl)
        themeControl.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(18, after: themeControl)
        addHeading("Source", prominent: false, to: stack)
        addChooser(sourceFonts, to: stack)
        addSlider("sourceFontSize", title: "Text size", range: 10...28, to: stack)
        addSlider("sourceLineHeight", title: "Line spacing", range: 1.1...2.0, to: stack)
        let footer = NSStackView(); footer.orientation = .horizontal
        let note = NSTextField(labelWithString: "Applies to all documents")
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        let reset = NSButton(title: "Reset", target: self, action: #selector(reset(_:))); reset.bezelStyle = .rounded; reset.controlSize = .small
        footer.addArrangedSubview(note); footer.addArrangedSubview(NSView()); footer.addArrangedSubview(reset)
        stack.addArrangedSubview(footer); footer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(16, after: sliders["sourceLineHeight"]!.superview!)
        updateControls()
        observer = NotificationCenter.default.addObserver(forName: .mdviewTypographyChanged, object: nil, queue: .main) { [weak self] _ in self?.updateControls() }
        view.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 340, height: stack.fittingSize.height + 40)
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    private func addHeading(_ title: String, prominent: Bool, to stack: NSStackView) {
        let heading = NSTextField(labelWithString: title)
        heading.font = prominent ? .systemFont(ofSize: 15, weight: .semibold) : .systemFont(ofSize: 12, weight: .semibold)
        heading.textColor = prominent ? .labelColor : .secondaryLabelColor
        stack.addArrangedSubview(heading)
    }
    private func addChooser(_ chooser: FontChooser, to stack: NSStackView) {
        populate(chooser)
        chooser.popup.target = self; chooser.popup.action = #selector(fontChanged(_:))
        chooser.popup.setAccessibilityLabel(chooser.target == .reading ? "Reading typeface" : "Source typeface")
        stack.addArrangedSubview(chooser.popup)
        chooser.popup.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func populate(_ chooser: FontChooser) {
        let popup = chooser.popup
        popup.removeAllItems()
        for preset in chooser.presets {
            popup.addItem(withTitle: preset.title)
            popup.lastItem?.representedObject = preset.family
        }
        let settings = TypographySettings.current
        if let face = settings[chooser.target.faceKey] as? String, !face.isEmpty {
            popup.menu?.addItem(.separator())
            let title = settings[chooser.target.displayNameKey] as? String ?? face
            popup.addItem(withTitle: title.isEmpty ? face : title)
            popup.lastItem?.tag = 1
        }
        popup.menu?.addItem(.separator())
        popup.addItem(withTitle: "Choose Installed Font…")
        popup.lastItem?.tag = 2
    }
    private func addSlider(_ key: String, title: String, range: ClosedRange<Double>, to stack: NSStackView) {
        let row = NSStackView(); row.orientation = .horizontal
        let label = NSTextField(labelWithString: title); label.font = .systemFont(ofSize: 12)
        label.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let slider = NSSlider(value: range.lowerBound, minValue: range.lowerBound, maxValue: range.upperBound, target: self, action: #selector(sliderChanged(_:)))
        slider.identifier = .init(key); slider.isContinuous = true; slider.controlSize = .small; slider.setAccessibilityLabel(title)
        let value = NSTextField(labelWithString: "")
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); value.textColor = .secondaryLabelColor; value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 38).isActive = true
        row.addArrangedSubview(label); row.addArrangedSubview(slider); row.addArrangedSubview(value)
        sliders[key] = slider; sliderRanges[key] = range; values[key] = value
        stack.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func populateStyles() {
        stylePopup.removeAllItems()
        let styles = TypographyStyles.all, current = TypographyStyles.current, last = TypographyStyles.lastApplied
        for style in styles {
            stylePopup.addItem(withTitle: style.name)
            stylePopup.lastItem?.representedObject = style.name
        }
        if current == nil {
            stylePopup.menu?.addItem(.separator())
            stylePopup.addItem(withTitle: "Custom")
            stylePopup.lastItem?.isEnabled = false
            stylePopup.lastItem?.tag = 9
        }
        stylePopup.menu?.addItem(.separator())
        stylePopup.addItem(withTitle: "Save Settings as Style…"); stylePopup.lastItem?.tag = 1
        if let last, current == nil { stylePopup.addItem(withTitle: "Update “\(last.name)”"); stylePopup.lastItem?.tag = 2 }
        if let name = (current ?? last)?.name { stylePopup.addItem(withTitle: "Delete “\(name)”"); stylePopup.lastItem?.tag = 3 }
        if let current { stylePopup.selectItem(at: styles.firstIndex { $0.name == current.name } ?? 0) }
        else { stylePopup.selectItem(withTag: 9) }
    }
    @objc private func styleChanged(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem else { return }
        switch item.tag {
        case 1: view.window?.performClose(nil); TypographyStyles.promptToSave(on: NSApp.mainWindow)
        case 2: if let last = TypographyStyles.lastApplied { TypographyStyles.save(last.name) }
        case 3: if let name = (TypographyStyles.current ?? TypographyStyles.lastApplied)?.name { TypographyStyles.delete(name) }
        default:
            if let name = item.representedObject as? String, let style = TypographyStyles.all.first(where: { $0.name == name }) { TypographyStyles.apply(style) }
        }
        updateControls()
    }
    private func updateControls() {
        let settings = TypographySettings.current
        populateStyles()
        for chooser in [readingFonts, sourceFonts] {
            populate(chooser)
            if let face = settings[chooser.target.faceKey] as? String, !face.isEmpty { chooser.popup.selectItem(withTag: 1) }
            else {
                let family = settings[chooser.target.familyKey] as? String ?? ""
                chooser.popup.selectItem(at: chooser.presets.firstIndex { $0.family == family } ?? 0)
            }
        }
        themeControl.selectedSegment = ["system", "light", "dark"].firstIndex(of: settings["theme"] as? String ?? "system") ?? 0
        for (key, slider) in sliders {
            let value = settings[key] as? Double ?? TypographySettings.defaults[key] as? Double ?? 0
            // A size chosen in the Fonts panel can lie outside the slider's usual range.
            if let range = sliderRanges[key] { slider.minValue = min(range.lowerBound, value); slider.maxValue = max(range.upperBound, value) }
            slider.doubleValue = value
            updateValue(key, slider.doubleValue)
        }
    }
    private func updateValue(_ key: String, _ value: Double) {
        values[key]?.stringValue = TypographySettings.fractionalKeys.contains(key) ? String(format: "%.2f", value) : "\(Int(value))"
    }
    @objc private func fontChanged(_ sender: NSPopUpButton) {
        guard let chooser = [readingFonts, sourceFonts].first(where: { $0.popup === sender }) else { return }
        if sender.selectedItem?.tag == 2 {
            updateControls()
            DisplayFontController.shared.showFonts(for: chooser.target, sender: sender)
        } else if let family = sender.selectedItem?.representedObject as? String {
            TypographySettings.set(chooser.target.familyKey, family)
        }
    }
    @objc private func themeChanged(_ sender: NSSegmentedControl) { TypographySettings.set("theme", ["system", "light", "dark"][sender.selectedSegment]) }
    @objc private func sliderChanged(_ sender: NSSlider) {
        guard let key = sender.identifier?.rawValue else { return }
        var value = sender.doubleValue
        if !TypographySettings.fractionalKeys.contains(key) { value = value.rounded() }
        updateValue(key, value); TypographySettings.set(key, value)
    }
    @objc private func reset(_ sender: Any?) {
        TypographySettings.reset()
        updateControls()
    }
}
