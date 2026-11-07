import AppKit
import WebKit
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
    static let outline = Self("mdview.outline")
    static let mode = Self("mdview.mode")
    static let format = Self("mdview.format")
    static let insert = Self("mdview.insert")
    static let typography = Self("mdview.typography")
    static let search = Self("mdview.search")
}

final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var owner: MarkdownWindowController?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) { owner?.receive(message) }
}

final class LocalImageHandler: NSObject, WKURLSchemeHandler {
    weak var document: MarkdownDocument?
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let folder = document?.fileURL?.deletingLastPathComponent() else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let relative = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let file = (url.host == "absolute" ? URL(fileURLWithPath: url.path) : folder.appendingPathComponent(relative)).standardizedFileURL.resolvingSymlinksInPath()
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(base.path + "/"),
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              let values = try? file.resourceValues(forKeys: [.fileSizeKey]), (values.fileSize ?? 0) <= 30_000_000,
              let data = try? Data(contentsOf: file) else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile)); return
        }
        urlSchemeTask.didReceive(URLResponse(url: url, mimeType: type.preferredMIMEType ?? "application/octet-stream", expectedContentLength: data.count, textEncodingName: nil))
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

final class MarkdownWindowController: NSWindowController, NSToolbarDelegate, WKNavigationDelegate, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation, NSFontChanging {
    weak var markdownDocument: MarkdownDocument?
    private let split = NSSplitViewController()
    private let sidebar = NSViewController()
    private let content = NSViewController()
    private let headingTable = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "Markdown")
    private let modeLabel = NSTextField(labelWithString: "Preview")
    private let findBar = NSStackView()
    private let searchField = NSSearchField()
    private let sourceScroll = NSScrollView()
    private let sourceText = NSTextView()
    private var webView: WKWebView!
    private var modeControl: NSSegmentedControl!
    private var typographyButton: NSButton?
    private var typographyPopover: NSPopover?
    private var formattingControl: NSSegmentedControl?
    private var insertButton: NSPopUpButton?
    private var headings: [[String: Any]] = []
    private var ready = false
    private var isLoadingSource = false
    private var webNeedsReload = false
    private var canUndoWeb = false
    private var canRedoWeb = false
    private var mode = 0
    private var modeTransition = 0
    private var prefsObserver: NSObjectProtocol?
    private var selection: [String: Any] = [:]
    private var sourceFindRange = NSRange(location: 0, length: 0)

    init(markdownDocument: MarkdownDocument) {
        self.markdownDocument = markdownDocument
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: 720, height: 500)
        window.title = "Untitled"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.tabbingMode = .preferred
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildWindow()
        // Attaching a view controller can resize a programmatic window to its fitting size.
        // Establish the reading size after the split view and toolbar are installed.
        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let chromeHeight = window.frame.height - window.contentRect(forFrameRect: window.frame).height
        window.setContentSize(NSSize(width: min(1100, visibleFrame.width - 64), height: min(820, visibleFrame.height - chromeHeight - 64)))
        window.center()
        window.setFrameAutosaveName("mdview.DocumentWindow.v2")
        prefsObserver = NotificationCenter.default.addObserver(forName: .mdviewTypographyChanged, object: nil, queue: .main) { [weak self] _ in self?.applyAppearance() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let prefsObserver { NotificationCenter.default.removeObserver(prefsObserver) } }

    private func buildWindow() {
        let config = WKWebViewConfiguration()
        let proxy = WeakScriptHandler(); proxy.owner = self
        config.userContentController.add(proxy, name: "mdview")
        let images = LocalImageHandler(); images.document = markdownDocument
        config.setURLSchemeHandler(images, forURLScheme: "mdview-file")
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.setAccessibilityLabel("Markdown document")
        webView.setAccessibilityIdentifier("markdownEditor")
        buildSidebar()
        buildContent()
        let sideItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sideItem.minimumThickness = 170; sideItem.maximumThickness = 320
        sideItem.canCollapse = true
        sideItem.isCollapsed = true
        split.addSplitViewItem(sideItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: content))
        window?.contentViewController = split
        let toolbar = NSToolbar(identifier: "mdview.DocumentToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
        applyAppearance()
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.loadHTMLString("<html><body><h1>Editor resources missing</h1><p>Rebuild mdview with the bundled Editor folder.</p></body></html>", baseURL: nil)
        }
    }
    private func buildSidebar() {
        sidebar.view = NSView()
        let title = NSTextField(labelWithString: "Outline")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        let column = NSTableColumn(identifier: .init("heading"))
        column.resizingMask = .autoresizingMask
        headingTable.addTableColumn(column)
        headingTable.headerView = nil
        headingTable.style = .sourceList
        headingTable.rowSizeStyle = .medium
        headingTable.backgroundColor = .clear
        headingTable.delegate = self; headingTable.dataSource = self
        headingTable.target = self; headingTable.action = #selector(selectHeading(_:))
        headingTable.setAccessibilityLabel("Document outline")
        scroll.documentView = headingTable
        for view in [title,scroll] { view.translatesAutoresizingMaskIntoConstraints = false; sidebar.view.addSubview(view) }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: sidebar.view.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: sidebar.view.topAnchor, constant: 18),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: sidebar.view.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: sidebar.view.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: sidebar.view.bottomAnchor)
        ])
    }
    private func buildContent() {
        content.view = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical; stack.spacing = 0; stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: content.view.leadingAnchor),stack.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),stack.topAnchor.constraint(equalTo: content.view.topAnchor),stack.bottomAnchor.constraint(equalTo: content.view.bottomAnchor)])
        findBar.orientation = .horizontal; findBar.spacing = 8
        findBar.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
        searchField.placeholderString = "Find in document"
        searchField.delegate = self
        searchField.target = self; searchField.action = #selector(searchChanged(_:))
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityLabel("Find in document")
        findBar.addArrangedSubview(searchField)
        let previous = NSButton(image: NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "Previous match")!, target: self, action: #selector(findPrevious(_:)))
        let next = NSButton(image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Next match")!, target: self, action: #selector(findNext(_:)))
        let done = NSButton(title: "Done", target: self, action: #selector(hideFind(_:)))
        for button in [previous,next,done] { button.bezelStyle = .rounded; findBar.addArrangedSubview(button) }
        findBar.isHidden = true
        stack.addArrangedSubview(findBar)
        let stage = NSView()
        stage.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(stage)
        sourceScroll.hasVerticalScroller = true
        sourceScroll.autohidesScrollers = true
        sourceScroll.borderType = .noBorder
        sourceScroll.documentView = sourceText
        sourceText.isRichText = false
        sourceText.usesFontPanel = false
        sourceText.isAutomaticQuoteSubstitutionEnabled = false
        sourceText.isAutomaticDashSubstitutionEnabled = false
        sourceText.isAutomaticTextReplacementEnabled = false
        sourceText.isAutomaticSpellingCorrectionEnabled = false
        sourceText.isContinuousSpellCheckingEnabled = false
        sourceText.allowsUndo = true
        sourceText.isVerticallyResizable = true
        sourceText.isHorizontallyResizable = false
        sourceText.autoresizingMask = [.width]
        sourceText.textContainer?.widthTracksTextView = true
        sourceText.textContainerInset = NSSize(width: 36, height: 32)
        sourceText.delegate = self
        sourceText.setAccessibilityLabel("Markdown source")
        sourceText.setAccessibilityIdentifier("markdownSource")
        sourceScroll.isHidden = true
        for view in [webView!,sourceScroll] {
            view.translatesAutoresizingMaskIntoConstraints = false; stage.addSubview(view)
            NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: stage.topAnchor),view.bottomAnchor.constraint(equalTo: stage.bottomAnchor),view.leadingAnchor.constraint(equalTo: stage.leadingAnchor),view.trailingAnchor.constraint(equalTo: stage.trailingAnchor)])
        }
        let status = NSStackView()
        status.orientation = .horizontal; status.spacing = 12
        status.edgeInsets = NSEdgeInsets(top: 7, left: 20, bottom: 7, right: 20)
        modeLabel.font = .systemFont(ofSize: 11, weight: .medium); modeLabel.textColor = .tertiaryLabelColor
        statusLabel.font = .systemFont(ofSize: 11); statusLabel.textColor = .secondaryLabelColor
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.addArrangedSubview(modeLabel); status.addArrangedSubview(spacer); status.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(status)
        for view in [findBar,stage,status] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stage.setContentHuggingPriority(.defaultLow, for: .vertical)
        status.setContentHuggingPriority(.required, for: .vertical)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.outline,.mode,.format,.insert,.typography,.search,.flexibleSpace,.space] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.outline,.mode,.flexibleSpace,.format,.insert,.typography,.search] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        switch identifier {
        case .outline:
            item.label = "Outline"; item.toolTip = "Show or hide the document outline (⇧⌘1)"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Outline")
            item.target = self; item.action = #selector(toggleOutline(_:))
        case .mode:
            item.label = "View"
            modeControl = NSSegmentedControl(labels: ["Preview","Edit","Source"], trackingMode: .selectOne, target: self, action: #selector(modeChanged(_:)))
            modeControl.segmentStyle = .rounded; modeControl.selectedSegment = mode
            modeControl.setToolTip("Read the rendered document", forSegment: 0)
            modeControl.setToolTip("Edit directly on the page", forSegment: 1)
            modeControl.setToolTip("Edit Markdown source", forSegment: 2)
            modeControl.setAccessibilityLabel("Document view")
            modeControl.setAccessibilityIdentifier("documentMode")
            item.view = modeControl
        case .format:
            item.label = "Format"; item.toolTip = "Format selected text"
            let control = NSSegmentedControl(images: ["bold","italic","chevron.left.forwardslash.chevron.right"].map { NSImage(systemSymbolName: $0, accessibilityDescription: $0)! }, trackingMode: .momentary, target: self, action: #selector(formatSegment(_:)))
            control.segmentStyle = .rounded
            for (index,title) in ["Bold (⌘B)","Italic (⌘I)","Inline Code (⌘E)"].enumerated() { control.setWidth(32, forSegment: index); control.setToolTip(title, forSegment: index) }
            control.isEnabled = mode == 1
            formattingControl = control; item.view = control
        case .insert:
            item.label = "Insert"; item.toolTip = "Insert or change a block"
            let button = NSPopUpButton(frame: .zero, pullsDown: true)
            button.bezelStyle = .texturedRounded
            button.addItem(withTitle: "Insert")
            button.item(at: 0)?.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Insert")
            for (label,command) in [("Heading 1","heading:1"),("Heading 2","heading:2"),("Heading 3","heading:3"),("Paragraph","paragraph"),("Bulleted List","bulletList"),("Numbered List","orderedList"),("Checklist","taskList"),("Block Quote","blockquote"),("Code Block","codeBlock"),("Divider","horizontalRule"),("Table","table")] {
                let entry = NSMenuItem(title: label, action: #selector(insertMenuCommand(_:)), keyEquivalent: "")
                entry.representedObject = command; entry.target = self; button.menu?.addItem(entry)
            }
            button.menu?.addItem(.separator())
            let link = NSMenuItem(title: "Link…", action: #selector(insertLink(_:)), keyEquivalent: ""); link.target = self; button.menu?.addItem(link)
            let image = NSMenuItem(title: "Image…", action: #selector(insertImage(_:)), keyEquivalent: ""); image.target = self; button.menu?.addItem(image)
            button.isEnabled = mode == 1; insertButton = button; item.view = button
        case .typography:
            item.label = "Typography"; item.toolTip = "Adjust typeface, size, and page layout (⌘,)"
            let button = NSButton(image: NSImage(systemSymbolName: "textformat.size", accessibilityDescription: "Typography")!, target: self, action: #selector(showTypography(_:)))
            button.bezelStyle = .texturedRounded; button.setAccessibilityIdentifier("typographyButton"); typographyButton = button; item.view = button
        case .search:
            item.label = "Find"; item.toolTip = "Find in document (⌘F)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
            item.target = self; item.action = #selector(showFind(_:))
        default: return nil
        }
        return item
    }
    private func js(_ method: String, _ arguments: [Any] = [], completion: ((Any?, Error?) -> Void)? = nil) {
        guard ready || method == "load" else { completion?(nil,nil); return }
        guard let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.fragmentsAllowed]), let json = String(data: data, encoding: .utf8) else { completion?(nil,nil); return }
        webView.evaluateJavaScript("window.mdview && window.mdview.\(method)(...\(json))", completionHandler: completion)
    }
    private func command(_ name: String, _ payload: [String: Any] = [:]) {
        if mode != 1 { setMode(1) }
        js("command", [name,payload])
    }
    func receive(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true; reloadDocument(); applyAppearance()
        case "change":
            if mode != 2, let markdown = body["markdown"] as? String { markdownDocument?.acceptChange(markdown) }
        case "outline":
            headings = body["headings"] as? [[String: Any]] ?? []
            headingTable.reloadData()
        case "selection": selection = body
        case "status":
            canUndoWeb = body["canUndo"] as? Bool ?? false; canRedoWeb = body["canRedo"] as? Bool ?? false
            let words = body["words"] as? Int ?? 0
            statusLabel.stringValue = "\(words.formatted()) \(words == 1 ? "word" : "words")  ·  \(max(1,Int(ceil(Double(words)/220)))) min read"
        case "openLink": if let raw = body["url"] as? String { openLink(raw) }
        default: break
        }
    }
    func reloadDocument() {
        guard let doc = markdownDocument else { return }
        isLoadingSource = true
        sourceText.string = doc.markdown
        sourceText.undoManager?.removeAllActions()
        isLoadingSource = false
        if ready {
            js("load", [["markdown": doc.markdown,"baseURL":"mdview-file:///"]])
            js("setMode", [mode == 1 ? "edit" : "read"])
            webNeedsReload = false
        }
    }
    func documentLocationChanged() { if ready { js("setBaseURL", ["mdview-file:///"]) } }
    func flushEditor(completion: @escaping () -> Void) {
        flushEditorResult { error in
            if let error { NSApp.presentError(error); return }
            completion()
        }
    }
    func flushEditorResult(completion: @escaping (Error?) -> Void) {
        guard ready, mode != 2 else { completion(nil); return }
        js("getMarkdown") { [weak self] result,error in
            if let error { completion(error); return }
            guard let value = result as? String else {
                completion(NSError(domain: "mdview", code: 1, userInfo: [NSLocalizedDescriptionKey: "The editor could not prepare this document for saving.", NSLocalizedRecoverySuggestionErrorKey: "Keep this window open and try saving again."]))
                return
            }
            self?.markdownDocument?.acceptChange(value)
            completion(nil)
        }
    }
    private func setMode(_ value: Int) {
        modeTransition += 1
        let transition = modeTransition
        guard value != mode else { modeControl?.selectedSegment = mode; return }
        if value == 2 {
            flushEditorResult { [weak self] error in
                guard let self, transition == self.modeTransition else { return }
                if let error { self.modeControl?.selectedSegment = self.mode; NSApp.presentError(error); return }
                self.isLoadingSource = true
                self.sourceText.string = self.markdownDocument?.markdown ?? ""
                self.sourceText.undoManager?.removeAllActions()
                self.isLoadingSource = false
                self.finishMode(value)
            }
        } else {
            if mode == 2 && webNeedsReload {
                js("load", [["markdown": markdownDocument?.markdown ?? "", "baseURL": "mdview-file:///", "preserveHistory": true]])
                webNeedsReload = false
            }
            finishMode(value)
        }
    }
    private func finishMode(_ value: Int) {
        mode = value; modeControl?.selectedSegment = value
        sourceScroll.isHidden = value != 2; webView.isHidden = value == 2
        formattingControl?.isEnabled = value == 1; insertButton?.isEnabled = value == 1
        modeLabel.stringValue = ["Preview", "Visual editing", "Markdown source"][value]
        js("setMode", [value == 1 ? "edit" : "read"])
        if value == 2 { window?.makeFirstResponder(sourceText) }
        else { window?.makeFirstResponder(webView); if value == 1 { js("focus") } }
    }
    @objc private func modeChanged(_ sender: NSSegmentedControl) { setMode(sender.selectedSegment) }
    @objc func selectMode(_ sender: NSMenuItem) { setMode(sender.tag) }
    @objc func toggleOutline(_ sender: Any?) { split.splitViewItems[0].animator().isCollapsed.toggle() }
    @objc private func formatSegment(_ sender: NSSegmentedControl) { command(["bold","italic","code"][sender.selectedSegment]) }
    @objc func formatCommand(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any], let name = info["name"] as? String else { return }
        command(name, info["payload"] as? [String: Any] ?? [:])
    }
    @objc private func insertMenuCommand(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        let parts = value.split(separator: ":")
        if parts.count == 2 { command(String(parts[0]), ["level": Int(parts[1]) ?? 1]) }
        else { command(value) }
    }
    @objc func undoAction(_ sender: Any?) {
        if mode == 2 { sourceText.undoManager?.undo() }
        else if canUndoWeb { js("command", ["undo"]) }
    }
    @objc func redoAction(_ sender: Any?) {
        if mode == 2 { sourceText.undoManager?.redo() }
        else if canRedoWeb { js("command", ["redo"]) }
    }
    func textDidChange(_ notification: Notification) {
        guard !isLoadingSource else { return }
        markdownDocument?.acceptChange(sourceText.string)
        webNeedsReload = true
        let words = sourceText.string.split(whereSeparator: \.isWhitespace).count
        statusLabel.stringValue = "\(words.formatted()) words  ·  UTF-8"
    }
    func numberOfRows(in tableView: NSTableView) -> Int { headings.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: headings[row]["title"] as? String ?? "Untitled")
        label.font = .systemFont(ofSize: 12, weight: (headings[row]["level"] as? Int ?? 1) == 1 ? .semibold : .regular)
        label.lineBreakMode = .byTruncatingTail
        let cell = NSTableCellView(); cell.textField = label; cell.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        let depth = max(0,(headings[row]["level"] as? Int ?? 1)-1)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: CGFloat(depth*10+6)),label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }
    @objc private func selectHeading(_ sender: Any?) {
        guard headingTable.selectedRow >= 0, let id = headings[headingTable.selectedRow]["id"] else { return }
        if mode == 2 { setMode(0) }
        js("scrollToHeading", [id])
    }
    @objc func showFind(_ sender: Any?) { findBar.isHidden = false; window?.makeFirstResponder(searchField) }
    @objc private func hideFind(_ sender: Any?) { findBar.isHidden = true; js("find", [""]); window?.makeFirstResponder(mode == 2 ? sourceText : webView) }
    @objc private func searchChanged(_ sender: Any?) {
        if mode == 2 { findInSource(backwards: false, initial: true) }
        else { js("find", [searchField.stringValue]) }
    }
    @objc func findNext(_ sender: Any?) {
        if findBar.isHidden { showFind(sender) }
        if mode == 2 { findInSource(backwards: false) }
        else { js("command", ["findNext"]) }
    }
    @objc func findPrevious(_ sender: Any?) {
        if findBar.isHidden { showFind(sender) }
        if mode == 2 { findInSource(backwards: true) }
        else { js("command", ["findPrevious"]) }
    }
    private func findInSource(backwards: Bool, initial: Bool = false) {
        let needle = searchField.stringValue; guard !needle.isEmpty else { return }
        let text = sourceText.string as NSString
        let selection = initial ? NSRange(location: 0,length: 0) : sourceText.selectedRange()
        let start = min(text.length,NSMaxRange(selection))
        let range = backwards ? NSRange(location: 0,length: min(selection.location,text.length)) : NSRange(location: start,length: text.length-start)
        let options: NSString.CompareOptions = backwards ? [.caseInsensitive,.backwards] : [.caseInsensitive]
        var found = text.range(of: needle, options: options, range: range)
        if found.location == NSNotFound { found = text.range(of: needle, options: options) }
        if found.location != NSNotFound { sourceText.setSelectedRange(found); sourceText.scrollRangeToVisible(found) }
        else { NSSound.beep() }
    }
    @objc func insertLink(_ sender: Any?) {
        if mode != 1 { setMode(1) }
        let alert = NSAlert(); alert.messageText = "Insert Link"; alert.informativeText = "Add a destination for the selected text."
        alert.addButton(withTitle: "Insert"); alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0,y: 0,width: 340,height: 26)); field.placeholderString = "https://example.com"; alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn, !field.stringValue.isEmpty { self?.command("link", ["href":field.stringValue]) }
        }
    }
    @objc func insertImage(_ sender: Any?) {
        if mode != 1 { setMode(1) }
        let alert = NSAlert(); alert.messageText = "Insert Image"; alert.informativeText = "Use a web address or a path relative to this Markdown file."
        alert.addButton(withTitle: "Insert"); alert.addButton(withTitle: "Cancel")
        let fields = NSStackView(); fields.orientation = .vertical; fields.spacing = 10
        let src = NSTextField(frame: NSRect(x: 0,y: 0,width: 340,height: 26)); src.placeholderString = "images/photo.jpg or https://…"
        let alt = NSTextField(frame: NSRect(x: 0,y: 0,width: 340,height: 26)); alt.placeholderString = "Image description (accessibility)"
        fields.addArrangedSubview(src); fields.addArrangedSubview(alt); fields.frame = NSRect(x: 0,y: 0,width: 340,height: 64)
        src.widthAnchor.constraint(equalToConstant: 340).isActive = true
        alt.widthAnchor.constraint(equalToConstant: 340).isActive = true
        alert.accessoryView = fields; alert.window.initialFirstResponder = src
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn, !src.stringValue.isEmpty { self?.command("image", ["src":src.stringValue,"alt":alt.stringValue]) }
        }
    }
    @objc func showTypography(_ sender: Any?) {
        if let popover = typographyPopover, popover.isShown { popover.performClose(sender); return }
        let popover = NSPopover(); popover.behavior = .transient; popover.contentViewController = TypographyController()
        typographyPopover = popover
        if let button = typographyButton { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        else if let view = window?.contentView { popover.show(relativeTo: NSRect(x: view.bounds.midX,y: view.bounds.maxY-12,width: 1,height: 1),of: view,preferredEdge: .minY) }
    }
    // Font-panel validation follows the document responder chain, independently
    // of NSFontManager's explicit display-font action target.
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask { [.collection, .face, .size] }
    private func applyAppearance() {
        let settings = TypographySettings.current
        js("setAppearance", [settings])
        sourceText.font = .monospacedSystemFont(ofSize: CGFloat(max(8,(settings["fontSize"] as? Double ?? 18)-3)), weight: .regular)
        sourceText.textColor = .textColor; sourceText.backgroundColor = .textBackgroundColor
        let theme = settings["theme"] as? String ?? "system"
        window?.appearance = theme == "light" ? NSAppearance(named: .aqua) : theme == "dark" ? NSAppearance(named: .darkAqua) : nil
    }
    @objc func increaseTextSize(_ sender: Any?) { TypographySettings.set("fontSize", min(144,(TypographySettings.current["fontSize"] as? Double ?? 18)+1)) }
    @objc func decreaseTextSize(_ sender: Any?) { TypographySettings.set("fontSize", max(6,(TypographySettings.current["fontSize"] as? Double ?? 18)-1)) }
    @objc func resetTextSize(_ sender: Any?) { TypographySettings.set("fontSize", 18.0) }
    @objc func printDocument(_ sender: Any?) {
        guard let window else { return }
        if mode == 2 { setMode(0) }
        flushEditor { [weak self] in
            guard let self else { return }
            let info = (self.markdownDocument?.printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
            info.topMargin = 40; info.bottomMargin = 40; info.leftMargin = 44; info.rightMargin = 44
            let operation = self.webView.printOperation(with: info)
            operation.showsPrintPanel = true; operation.showsProgressPanel = true
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }
    private func openLink(_ raw: String) {
        guard let url = URL(string: raw) else { return }
        if ["http","https","mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        else if let base = markdownDocument?.fileURL?.deletingLastPathComponent(), url.scheme == nil || url.scheme == "mdview-file" || url.isFileURL {
            let file: URL
            if url.isFileURL || url.host == "absolute" { file = URL(fileURLWithPath: url.path).standardizedFileURL }
            else if url.scheme == "mdview-file" { file = base.appendingPathComponent(String(url.path.dropFirst())).standardizedFileURL }
            else { file = URL(string: raw, relativeTo: base.appendingPathComponent("", isDirectory: true))?.absoluteURL.standardizedFileURL ?? base }
            if ["md","markdown","mdown"].contains(file.pathExtension.lowercased()) {
                NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { _,_,error in if let error { NSApp.presentError(error) } }
            }
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url { openLink(url.absoluteString); decisionHandler(.cancel) }
        else if navigationAction.navigationType == .other && navigationAction.request.url?.isFileURL == true { decisionHandler(.allow) }
        else { decisionHandler(.cancel) }
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoAction(_:)): return mode == 2 ? sourceText.undoManager?.canUndo == true : canUndoWeb
        case #selector(redoAction(_:)): return mode == 2 ? sourceText.undoManager?.canRedo == true : canRedoWeb
        case #selector(toggleOutline(_:)):
            menuItem.title = split.splitViewItems[0].isCollapsed ? "Show Outline" : "Hide Outline"; return true
        case #selector(selectMode(_:)): menuItem.state = menuItem.tag == mode ? .on : .off; return true
        case #selector(formatCommand(_:)), #selector(insertLink(_:)), #selector(insertImage(_:)):
            return mode != 2
        default: return true
        }
    }
}
