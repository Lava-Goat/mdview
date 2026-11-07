import AppKit
import UniformTypeIdentifiers
import CoreServices

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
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
    private func buildMenus() {
        let root = NSMenu()
        NSApp.mainMenu = root
        let app = submenu("mdview", in: root)
        app.addItem(item("About mdview", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        app.addItem(.separator())
        app.addItem(item("Typography…", #selector(MarkdownWindowController.showTypography(_:)), ","))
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
        file.addItem(.separator())
        file.addItem(item("Revert to Saved…", #selector(NSDocument.revertToSaved(_:))))
        file.addItem(.separator())
        file.addItem(item("Print…", #selector(MarkdownWindowController.printDocument(_:)), "p"))

        let edit = submenu("Edit", in: root)
        edit.addItem(item("Undo", #selector(MarkdownWindowController.undoAction(_:)), "z"))
        edit.addItem(item("Redo", #selector(MarkdownWindowController.redoAction(_:)), "z", modifiers: [.command,.shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", modifiers: [.command,.option,.shift]))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(item("Find…", #selector(MarkdownWindowController.showFind(_:)), "f"))
        edit.addItem(item("Find Next", #selector(MarkdownWindowController.findNext(_:)), "g"))
        edit.addItem(item("Find Previous", #selector(MarkdownWindowController.findPrevious(_:)), "g", modifiers: [.command,.shift]))

        let format = submenu("Format", in: root)
        command(format, "Bold", "bold", "b")
        command(format, "Italic", "italic", "i")
        command(format, "Strikethrough", "strike", "x", modifiers: [.command,.shift])
        command(format, "Inline Code", "code", "e")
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
        view.addItem(item("Show Outline", #selector(MarkdownWindowController.toggleOutline(_:)), "1", modifiers: [.command,.shift]))
        view.addItem(.separator())
        for (index,title) in ["Preview", "Visual Editor", "Markdown Source"].enumerated() {
            let menuItem = item(title, #selector(MarkdownWindowController.selectMode(_:)), "\(index+1)", modifiers: [.command])
            menuItem.tag = index
            view.addItem(menuItem)
        }
        view.addItem(.separator())
        view.addItem(item("Typography…", #selector(MarkdownWindowController.showTypography(_:))))
        view.addItem(item("Choose Display Font…", #selector(DisplayFontController.showFonts(_:)), "t", target: DisplayFontController.shared))
        view.addItem(item("Increase Text Size", #selector(MarkdownWindowController.increaseTextSize(_:)), "+"))
        view.addItem(item("Decrease Text Size", #selector(MarkdownWindowController.decreaseTextSize(_:)), "-"))
        view.addItem(item("Actual Text Size", #selector(MarkdownWindowController.resetTextSize(_:)), "0"))
        view.addItem(.separator())
        view.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command,.control]))
        let window = submenu("Window", in: root)
        NSApp.windowsMenu = window
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        let help = submenu("Help", in: root)
        help.addItem(item("mdview Guide", #selector(showGuide(_:)), target: self))
        NSApp.helpMenu = help
    }
    @objc private func makeDefault(_ sender: Any?) {
        let types = Set(["net.daringfireball.markdown", "public.markdown", UTType(filenameExtension: "md")?.identifier ?? "net.daringfireball.markdown"])
        var status: OSStatus = noErr
        for type in types {
            let result = LSSetDefaultRoleHandlerForContentType(type as CFString, .all, "com.jonerik.mdview" as CFString)
            if result != noErr { status = result }
        }
        let alert = NSAlert()
        alert.messageText = status == noErr ? "Markdown files open in mdview" : "Set mdview as your Markdown app"
        alert.informativeText = status == noErr ? "Double-click a .md file in Finder to open it here." : "In Finder, select a Markdown file, choose Get Info, select mdview under Open with, then click Change All."
        alert.runModal()
    }
    @objc private func showGuide(_ sender: Any?) {
        let doc = MarkdownDocument()
        doc.markdown = MarkdownDocument.welcome
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
    }
}
