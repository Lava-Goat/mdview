// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit

extension Notification.Name {
    static let mdviewTypographyChanged = Notification.Name("mdviewTypographyChanged")
}

enum TypographySettings {
    static let defaults: [String: Any] = ["fontFamily":"serif","fontFace":"","fontDisplayName":"","fontSize":18.0,"lineHeight":1.68,"contentWidth":720.0,"theme":"system"]
    static var current: [String: Any] {
        var settings = defaults
        for key in defaults.keys { if let value = UserDefaults.standard.object(forKey: "typography.\(key)") { settings[key] = value } }
        return settings
    }
    static func set(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: "typography.\(key)")
        if key == "fontFamily" {
            UserDefaults.standard.removeObject(forKey: "typography.fontFace")
            UserDefaults.standard.removeObject(forKey: "typography.fontDisplayName")
        }
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func setFont(_ font: NSFont) {
        UserDefaults.standard.set(font.familyName ?? font.fontName, forKey: "typography.fontFamily")
        UserDefaults.standard.set(font.fontName, forKey: "typography.fontFace")
        UserDefaults.standard.set(font.displayName ?? font.fontName, forKey: "typography.fontDisplayName")
        UserDefaults.standard.set(min(144, max(6, Double(font.pointSize))), forKey: "typography.fontSize")
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
    static func reset() {
        for key in defaults.keys { UserDefaults.standard.removeObject(forKey: "typography.\(key)") }
        NotificationCenter.default.post(name: .mdviewTypographyChanged, object: nil)
    }
}

// The font manager holds its target weakly. Keep the display-font action target
// alive independently of the transient typography popover.
final class DisplayFontController: NSObject, NSFontChanging {
    static let shared = DisplayFontController()
    private var observer: NSObjectProtocol?
    private var converting = false
    private override init() {
        super.init()
        observer = NotificationCenter.default.addObserver(forName: .mdviewTypographyChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.converting, NSFontPanel.sharedFontPanelExists,
                  NSFontPanel.shared.isVisible else { return }
            NSFontManager.shared.setSelectedFont(self.selectedFont, isMultiple: false)
        }
    }
    private var selectedFont: NSFont {
        let settings = TypographySettings.current
        let size = CGFloat(settings["fontSize"] as? Double ?? 18)
        if let face = settings["fontFace"] as? String, !face.isEmpty,
           let font = NSFont(name: face, size: size) { return font }
        let family = settings["fontFamily"] as? String ?? "serif"
        switch family {
        case "serif":
            let system = NSFont.systemFont(ofSize: size)
            return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        case "sans": return .systemFont(ofSize: size)
        case "mono": return .monospacedSystemFont(ofSize: size, weight: .regular)
        default: return NSFont(name: family, size: size) ?? .systemFont(ofSize: size)
        }
    }
    @objc func showFonts(_ sender: Any?) {
        let documentWindow = NSApp.mainWindow
        let wasVisible = NSFontPanel.sharedFontPanelExists && NSFontPanel.shared.isVisible
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(selectedFont, isMultiple: false)
        manager.orderFrontFontPanel(sender)
        let note = NSTextField(labelWithString: "Reading font · applies to all documents")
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
        TypographySettings.setFont(sender.convert(selectedFont))
    }
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask { [.collection, .face, .size] }
}

final class TypographyController: NSViewController {
    private let fontPopup = NSPopUpButton()
    private let themeControl = NSSegmentedControl(labels: ["Auto","Light","Dark"], trackingMode: .selectOne, target: nil, action: nil)
    private var sliders: [String: NSSlider] = [:]
    private var values: [String: NSTextField] = [:]
    private var observer: NSObjectProtocol?
    private let fonts = ["serif","sans","mono","Georgia","Charter","Palatino","Avenir Next","Helvetica Neue"]
    override func loadView() {
        view = NSView(frame: NSRect(x: 0,y: 0,width: 330,height: 285))
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor,constant: 22),stack.trailingAnchor.constraint(equalTo: view.trailingAnchor,constant: -22),stack.topAnchor.constraint(equalTo: view.topAnchor,constant: 20),stack.bottomAnchor.constraint(equalTo: view.bottomAnchor,constant: -20)])
        let heading = NSTextField(labelWithString: "Typography")
        heading.font = .systemFont(ofSize: 15,weight: .semibold)
        stack.addArrangedSubview(heading)
        populateFonts()
        fontPopup.target = self; fontPopup.action = #selector(fontChanged(_:))
        fontPopup.setAccessibilityLabel("Reading typeface")
        stack.addArrangedSubview(fontPopup)
        fontPopup.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        addSlider("fontSize", title: "Text size", range: 12...32, to: stack)
        addSlider("lineHeight", title: "Line spacing", range: 1.25...2.0, to: stack)
        addSlider("contentWidth", title: "Page width", range: 480...1000, to: stack)
        themeControl.segmentStyle = .rounded
        themeControl.target = self; themeControl.action = #selector(themeChanged(_:))
        themeControl.setAccessibilityLabel("Appearance")
        stack.addArrangedSubview(themeControl)
        themeControl.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let footer = NSStackView(); footer.orientation = .horizontal
        let note = NSTextField(labelWithString: "Applies to all documents")
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        let reset = NSButton(title: "Reset",target: self,action: #selector(reset(_:))); reset.bezelStyle = .rounded; reset.controlSize = .small
        footer.addArrangedSubview(note); footer.addArrangedSubview(NSView()); footer.addArrangedSubview(reset)
        stack.addArrangedSubview(footer); footer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        updateControls()
        observer = NotificationCenter.default.addObserver(forName: .mdviewTypographyChanged, object: nil, queue: .main) { [weak self] _ in self?.updateControls() }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    private func populateFonts() {
        fontPopup.removeAllItems()
        let titles = ["New York · Serif","San Francisco · Sans","SF Mono · Monospaced","Georgia","Charter","Palatino","Avenir Next","Helvetica Neue"]
        for (index, title) in titles.enumerated() {
            fontPopup.addItem(withTitle: title)
            fontPopup.lastItem?.representedObject = fonts[index]
        }
        let settings = TypographySettings.current
        if let face = settings["fontFace"] as? String, !face.isEmpty {
            fontPopup.menu?.addItem(.separator())
            let title = settings["fontDisplayName"] as? String ?? face
            fontPopup.addItem(withTitle: title.isEmpty ? face : title)
            fontPopup.lastItem?.tag = 1
        }
        fontPopup.menu?.addItem(.separator())
        fontPopup.addItem(withTitle: "Choose Installed Font…")
        fontPopup.lastItem?.tag = 2
    }
    private func addSlider(_ key: String, title: String, range: ClosedRange<Double>, to stack: NSStackView) {
        let row = NSStackView(); row.orientation = .horizontal
        let label = NSTextField(labelWithString: title); label.font = .systemFont(ofSize: 12)
        label.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let slider = NSSlider(value: range.lowerBound,minValue: range.lowerBound,maxValue: range.upperBound,target: self,action: #selector(sliderChanged(_:)))
        slider.identifier = .init(key); slider.isContinuous = true; slider.controlSize = .small; slider.setAccessibilityLabel(title)
        let value = NSTextField(labelWithString: "")
        value.font = .monospacedDigitSystemFont(ofSize: 11,weight: .regular); value.textColor = .secondaryLabelColor; value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 38).isActive = true
        row.addArrangedSubview(label); row.addArrangedSubview(slider); row.addArrangedSubview(value)
        sliders[key] = slider; values[key] = value
        stack.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func updateControls() {
        let settings = TypographySettings.current
        populateFonts()
        if let face = settings["fontFace"] as? String, !face.isEmpty { fontPopup.selectItem(withTag: 1) }
        else { fontPopup.selectItem(at: fonts.firstIndex(of: settings["fontFamily"] as? String ?? "serif") ?? 0) }
        themeControl.selectedSegment = ["system","light","dark"].firstIndex(of: settings["theme"] as? String ?? "system") ?? 0
        for (key,slider) in sliders {
            let value = settings[key] as? Double ?? 18
            if key == "fontSize" { slider.minValue = min(slider.minValue, value); slider.maxValue = max(slider.maxValue, value) }
            slider.doubleValue = value
            updateValue(key,slider.doubleValue)
        }
    }
    private func updateValue(_ key: String, _ value: Double) {
        values[key]?.stringValue = key == "lineHeight" ? String(format: "%.2f",value) : "\(Int(value))"
    }
    @objc private func fontChanged(_ sender: NSPopUpButton) {
        if sender.selectedItem?.tag == 2 {
            updateControls()
            DisplayFontController.shared.showFonts(sender)
        } else if let family = sender.selectedItem?.representedObject as? String {
            TypographySettings.set("fontFamily", family)
        }
    }
    @objc private func themeChanged(_ sender: NSSegmentedControl) { TypographySettings.set("theme",["system","light","dark"][sender.selectedSegment]) }
    @objc private func sliderChanged(_ sender: NSSlider) {
        guard let key = sender.identifier?.rawValue else { return }
        var value = sender.doubleValue
        if key != "lineHeight" { value = value.rounded() }
        updateValue(key,value); TypographySettings.set(key,value)
    }
    @objc private func reset(_ sender: Any?) {
        sliders["fontSize"]?.minValue = 12
        sliders["fontSize"]?.maxValue = 32
        TypographySettings.reset()
        updateControls()
    }
}
