// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit
import UniformTypeIdentifiers

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let styleMenu = NSMenu(title: "Typography Style")
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        _ = NSDocumentController.shared
        delegate.buildMenus()
        app.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            if NSDocumentController.shared.documents.isEmpty {
                let doc = MarkdownDocument()
                if !UserDefaults.standard.bool(forKey: "hasLaunched") {
                    doc.markdown = MarkdownDocument.welcome
                    UserDefaults.standard.set(true, forKey: "hasLaunched")
                }
                NSDocumentController.shared.addDocument(doc)
                doc.makeWindowControllers()
                doc.showWindows()
            }
        }
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSDocumentController.shared.newDocument(self) }
        return true
    }
    private func item(_ title: String, _ action: Selector?, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }
    private func submenu(_ title: String, in root: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        root.addItem(parent)
        return menu
    }
    private func command(_ menu: NSMenu, _ title: String, _ name: String, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command, payload: [String: Any] = [:]) {
        let entry = item(title, #selector(MarkdownWindowController.formatCommand(_:)), key, modifiers: modifiers)
        entry.representedObject = ["name": name, "payload": payload]
        menu.addItem(entry)
    }
    // The menu bar follows the standard macOS layout: the system fills in Open Recent,
    // the Revert To versions, window tabs, and the Edit menu's Emoji and Dictation items.
    private func buildMenus() {
        let root = NSMenu()
        NSApp.mainMenu = root
        let app = submenu("mdview", in: root)
        app.addItem(item("About mdview", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        app.addItem(.separator())
        app.addItem(item("Settings…", #selector(MarkdownWindowController.showTypography(_:)), ","))
        app.addItem(item("Make Default Markdown App", #selector(makeDefault(_:)), target: self))
        app.addItem(.separator())
        let services = submenu("Services", in: app)
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(item("Hide mdview", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command,.option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("Quit mdview", #selector(NSApplication.terminate(_:)), "q"))

        let file = submenu("File", in: root)
        file.addItem(item("New", #selector(NSDocumentController.newDocument(_:)), "n"))
        file.addItem(item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"))
        file.addItem(.separator())
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(item("Save", #selector(NSDocument.save(_:)), "s"))
        file.addItem(item("Save As…", #selector(NSDocument.saveAs(_:)), "s", modifiers: [.command,.shift]))
        file.addItem(item("Duplicate", #selector(NSDocument.duplicate(_:))))
        file.addItem(item("Rename…", #selector(NSDocument.rename(_:))))
        file.addItem(item("Move To…", #selector(NSDocument.move(_:))))
        let revert = submenu("Revert To", in: file)
        revert.addItem(item("Last Saved", #selector(NSDocument.revertToSaved(_:))))
        revert.addItem(item("Browse All Versions…", #selector(NSDocument.browseVersions(_:))))
        file.addItem(.separator())
        file.addItem(item("Page Setup…", #selector(NSDocument.runPageLayout(_:)), "p", modifiers: [.command,.shift]))
        file.addItem(item("Print…", #selector(MarkdownWindowController.printDocument(_:)), "p"))

        let edit = submenu("Edit", in: root)
        edit.addItem(item("Undo", #selector(MarkdownWindowController.undoAction(_:)), "z"))
        edit.addItem(item("Redo", #selector(MarkdownWindowController.redoAction(_:)), "z", modifiers: [.command,.shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", modifiers: [.command,.option,.shift]))
        edit.addItem(item("Delete", #selector(NSText.delete(_:))))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        let find = submenu("Find", in: edit)
        find.addItem(item("Find…", #selector(MarkdownWindowController.showFind(_:)), "f"))
        find.addItem(item("Find Next", #selector(MarkdownWindowController.findNext(_:)), "g"))
        find.addItem(item("Find Previous", #selector(MarkdownWindowController.findPrevious(_:)), "g", modifiers: [.command,.shift]))
        find.addItem(item("Use Selection for Find", #selector(MarkdownWindowController.useSelectionForFind(_:)), "e"))
        let spelling = submenu("Spelling and Grammar", in: edit)
        spelling.addItem(item("Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:)), ":"))
        spelling.addItem(item("Check Document Now", #selector(NSText.checkSpelling(_:)), ";"))
        spelling.addItem(.separator())
        spelling.addItem(item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))))
        spelling.addItem(item("Check Grammar With Spelling", #selector(NSTextView.toggleGrammarChecking(_:))))
        spelling.addItem(item("Correct Spelling Automatically", #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))))
        let transformations = submenu("Transformations", in: edit)
        transformations.addItem(item("Make Upper Case", #selector(NSResponder.uppercaseWord(_:))))
        transformations.addItem(item("Make Lower Case", #selector(NSResponder.lowercaseWord(_:))))
        transformations.addItem(item("Capitalize", #selector(NSResponder.capitalizeWord(_:))))
        let speech = submenu("Speech", in: edit)
        speech.addItem(item("Start Speaking", #selector(NSTextView.startSpeaking(_:))))
        speech.addItem(item("Stop Speaking", #selector(NSTextView.stopSpeaking(_:))))

        let format = submenu("Format", in: root)
        command(format, "Bold", "bold", "b")
        command(format, "Italic", "italic", "i")
        command(format, "Strikethrough", "strike", "x", modifiers: [.command,.shift])
        command(format, "Inline Code", "code", "e", modifiers: [.command,.shift])
        format.addItem(.separator())
        command(format, "Paragraph", "paragraph", "0", modifiers: [.command,.option])
        for level in 1...6 { command(format, "Heading \(level)", "heading", "\(level)", modifiers: [.command,.option], payload: ["level": level]) }
        format.addItem(.separator())
        command(format, "Bulleted List", "bulletList", "7", modifiers: [.command,.shift])
        command(format, "Numbered List", "orderedList", "8", modifiers: [.command,.shift])
        command(format, "Checklist", "taskList", "9", modifiers: [.command,.shift])
        command(format, "Block Quote", "blockquote")
        command(format, "Code Block", "codeBlock")
        command(format, "Divider", "horizontalRule")
        format.addItem(.separator())
        format.addItem(item("Link…", #selector(MarkdownWindowController.insertLink(_:)), "k"))
        format.addItem(item("Image…", #selector(MarkdownWindowController.insertImage(_:)), "i", modifiers: [.command,.shift]))
        let table = submenu("Table", in: format)
        command(table, "Insert Table", "table")
        command(table, "Add Row", "addRow")
        command(table, "Add Column", "addColumn")
        command(table, "Delete Table", "deleteTable")

        let view = submenu("View", in: root)
        view.addItem(item("Show Outline", #selector(MarkdownWindowController.toggleOutline(_:)), "s", modifiers: [.command,.control]))
        view.addItem(.separator())
        for (index,title) in ["Preview", "Visual Editor", "Markdown Source"].enumerated() {
            let menuItem = item(title, #selector(MarkdownWindowController.selectMode(_:)), "\(index+1)", modifiers: [.command])
            menuItem.tag = index
            view.addItem(menuItem)
        }
        view.addItem(.separator())
        view.addItem(item("Choose Reading Font…", #selector(MarkdownWindowController.chooseFont(_:)), "t"))
        let styleItem = NSMenuItem(title: "Typography Style", action: nil, keyEquivalent: "")
        styleMenu.delegate = self
        styleItem.submenu = styleMenu
        view.addItem(styleItem)
        view.addItem(item("Increase Text Size", #selector(MarkdownWindowController.increaseTextSize(_:)), "+"))
        view.addItem(item("Decrease Text Size", #selector(MarkdownWindowController.decreaseTextSize(_:)), "-"))
        view.addItem(item("Actual Text Size", #selector(MarkdownWindowController.resetTextSize(_:)), "0"))
        view.addItem(.separator())
        view.addItem(item("Show Toolbar", #selector(NSWindow.toggleToolbarShown(_:)), "t", modifiers: [.command,.option]))
        view.addItem(item("Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:))))
        view.addItem(.separator())
        view.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command,.control]))

        let window = submenu("Window", in: root)
        NSApp.windowsMenu = window
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))

        let help = submenu("Help", in: root)
        help.addItem(item("mdview Help", #selector(showGuide(_:)), "?", target: self))
        NSApp.helpMenu = help
    }
    // The style submenu lists the saved styles each time it opens, with the active one checked.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === styleMenu else { return }
        menu.removeAllItems()
        let current = TypographyStyles.current?.name
        for style in TypographyStyles.all {
            let entry = item(style.name, #selector(applyTypographyStyle(_:)), target: self)
            entry.representedObject = style.name
            entry.state = style.name == current ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(item("Save Current Settings as Style…", #selector(saveTypographyStyle(_:)), target: self))
    }
    @objc private func applyTypographyStyle(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let style = TypographyStyles.all.first(where: { $0.name == name }) else { return }
        TypographyStyles.apply(style)
    }
    @objc private func saveTypographyStyle(_ sender: Any?) { TypographyStyles.promptToSave(on: NSApp.mainWindow) }
    @objc private func makeDefault(_ sender: Any?) {
        var types: [UTType] = [UTType("net.daringfireball.markdown"), UTType("public.markdown"), UTType(filenameExtension: "md")].compactMap { $0 }
        types = Array(Set(types))
        let group = DispatchGroup()
        var failure: Error?
        for type in types {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
                DispatchQueue.main.async { if let error { failure = error }; group.leave() }
            }
        }
        group.notify(queue: .main) {
            let alert = NSAlert()
            alert.messageText = failure == nil ? "Markdown files open in mdview" : "Set mdview as your Markdown app"
            alert.informativeText = failure == nil ? "Double-click a .md file in Finder to open it here." : "In Finder, select a Markdown file, choose Get Info, select mdview under Open with, then click Change All."
            alert.runModal()
        }
    }
    @objc private func showGuide(_ sender: Any?) {
        let doc = MarkdownDocument()
        doc.markdown = MarkdownDocument.welcome
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
    }
}
