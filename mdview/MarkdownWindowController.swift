// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit
import WebKit
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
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

/// Serves `mdview-file:` image requests from the document's folder. Files are read off
/// the main thread; the task callbacks themselves must happen on it, and a task WebKit
/// has stopped must not be touched again.
final class LocalImageHandler: NSObject, WKURLSchemeHandler {
    weak var document: MarkdownDocument?
    static let maximumBytes = 30_000_000
    private var pending = Set<ObjectIdentifier>()
    private let queue = DispatchQueue(label: "com.jonerik.mdview.images", qos: .userInitiated, attributes: .concurrent)

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let folder = document?.fileURL?.deletingLastPathComponent() else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        pending.insert(id)
        queue.async { [weak self] in
            let result = Self.load(url, relativeTo: folder)
            DispatchQueue.main.async {
                guard let self, self.pending.remove(id) != nil else { return }
                switch result {
                case .success(let payload):
                    urlSchemeTask.didReceive(URLResponse(url: url, mimeType: payload.mimeType, expectedContentLength: payload.data.count, textEncodingName: nil))
                    urlSchemeTask.didReceive(payload.data)
                    urlSchemeTask.didFinish()
                case .failure(let error):
                    urlSchemeTask.didFailWithError(error)
                }
            }
        }
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) { pending.remove(ObjectIdentifier(urlSchemeTask as AnyObject)) }

    /// The local file an image URL names, or nil when it lies outside the document's folder.
    static func resolve(_ url: URL, relativeTo folder: URL) -> URL? {
        let relative = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let file = (url.host == "absolute" ? URL(fileURLWithPath: url.path) : folder.appendingPathComponent(relative)).standardizedFileURL.resolvingSymlinksInPath()
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        return file.path.hasPrefix(base.path + "/") ? file : nil
    }
    private static func load(_ url: URL, relativeTo folder: URL) -> Result<(data: Data, mimeType: String), Error> {
        guard let file = resolve(url, relativeTo: folder),
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maximumBytes,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return .failure(URLError(.noPermissionsToReadFile)) }
        return .success((data, type.preferredMIMEType ?? "application/octet-stream"))
    }
}

/// The editor's web view. Files dragged from the Finder are handed to the document
/// window instead of WebKit, which would otherwise navigate away from the editor.
final class EditorWebView: WKWebView {
    var fileDropHandler: (([URL]) -> Bool)?
    private var webKitHandlesDrag = false
    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        webKitHandlesDrag = fileURLs(sender).isEmpty
        return webKitHandlesDrag ? super.draggingEntered(sender) : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { webKitHandlesDrag ? super.draggingUpdated(sender) : .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { if webKitHandlesDrag { super.draggingExited(sender) } }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { webKitHandlesDrag ? super.prepareForDragOperation(sender) : true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        webKitHandlesDrag ? super.performDragOperation(sender) : (fileDropHandler?(fileURLs(sender)) ?? false)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { if webKitHandlesDrag { super.concludeDragOperation(sender) } }
}

final class MarkdownWindowController: NSWindowController, NSToolbarDelegate, NSToolbarItemValidation, WKNavigationDelegate, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation, NSFontChanging {
    /// One row of the outline sidebar: a heading in the web editor (`id`) or in the source text (`range`).
    private struct OutlineEntry: Equatable {
        let title: String
        let level: Int
        var id: String? = nil
        var range: NSRange? = nil
    }
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]
    nonisolated private static let wordPattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+(?:['’][\\p{L}\\p{N}]+)*")

    weak var markdownDocument: MarkdownDocument?
    private let split = NSSplitViewController()
    private let sidebar = NSViewController()
    private let content = NSViewController()
    private let headingTable = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "Markdown")
    private let modeLabel = NSTextField(labelWithString: "Preview")
    private let findBar = NSStackView()
    private let searchField = NSSearchField()
    private let matchLabel = NSTextField(labelWithString: "")
    private let sourceScroll = NSScrollView()
    private let sourceText = NSTextView()
    private var webView: EditorWebView!
    private let editorURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")
    private var modeGroup: NSToolbarItemGroup?
    private var formatGroup: NSToolbarItemGroup?
    private var insertItem: NSMenuToolbarItem?
    private var typographyItem: NSToolbarItem?
    private var typographyPopover: NSPopover?
    private var webHeadings: [OutlineEntry] = []
    private var outline: [OutlineEntry] = [] { didSet { if outline != oldValue { headingTable.reloadData() } } }
    private var ready = false
    private var webRevision = 0
    private var loadingWebDocument = false
    private var webUnavailable = false
    private var isLoadingSource = false
    private var sourceLineEnding = "\n"
    private var sourceMatches: SourceMatches?
    private var webNeedsReload = false
    private var canUndoWeb = false
    private var canRedoWeb = false
    private var mode = 0
    private var modeTransition = 0
    private var prefsObserver: NSObjectProtocol?
    private var selection: [String: Any] = [:]
    private var lastFindQuery = ""
    private var sourceStatusWork: DispatchWorkItem?
    private var sourceRevision = 0

    init(markdownDocument: MarkdownDocument) {
        self.markdownDocument = markdownDocument
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: 720, height: 500)
        window.title = "Untitled"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.tabbingMode = .preferred
        window.collectionBehavior.insert(.fullScreenPrimary)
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
        webView = EditorWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.setAccessibilityLabel("Markdown document")
        webView.setAccessibilityIdentifier("markdownEditor")
        webView.fileDropHandler = { [weak self] urls in self?.handleDroppedFiles(urls) ?? false }
        buildSidebar()
        buildContent()
        let sideItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sideItem.minimumThickness = 170; sideItem.maximumThickness = 320
        sideItem.canCollapse = true
        sideItem.isCollapsed = true
        split.addSplitViewItem(sideItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: content))
        window?.contentViewController = split
        let toolbar = NSToolbar(identifier: "mdview.DocumentToolbar.v2")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
        applyAppearance()
        if let editorURL {
            webView.loadFileURL(editorURL, allowingReadAccessTo: editorURL.deletingLastPathComponent())
        } else {
            useSourceAfterWebFailure()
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
        matchLabel.font = .systemFont(ofSize: 11); matchLabel.textColor = .secondaryLabelColor
        matchLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [matchLabel,previous,next,done] { (view as? NSButton)?.bezelStyle = .rounded; findBar.addArrangedSubview(view) }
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

    // MARK: Toolbar

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar,.sidebarTrackingSeparator,.mode,.format,.insert,.typography,.search,.flexibleSpace,.space] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar,.sidebarTrackingSeparator,.mode,.flexibleSpace,.format,.insert,.typography,.search] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        // The customization palette asks for copies too; only items entering the toolbar
        // become the controls this window drives.
        switch identifier {
        case .mode:
            let group = NSToolbarItemGroup(itemIdentifier: identifier, titles: ["Preview","Edit","Source"], selectionMode: .selectOne, labels: ["Preview","Edit","Source"], target: self, action: #selector(modeChanged(_:)))
            group.label = "View"; group.paletteLabel = "View"
            group.selectedIndex = mode
            for (index, tip) in ["Read the rendered document (⌘1)","Edit directly on the page (⌘2)","Edit Markdown source (⌘3)"].enumerated() where index < group.subitems.count { group.subitems[index].toolTip = tip }
            group.view?.setAccessibilityLabel("Document view")
            group.view?.setAccessibilityIdentifier("documentMode")
            if flag { modeGroup = group }
            return group
        case .format:
            let images = ["bold","italic","chevron.left.forwardslash.chevron.right"].map { NSImage(systemSymbolName: $0, accessibilityDescription: $0)! }
            let group = NSToolbarItemGroup(itemIdentifier: identifier, images: images, selectionMode: .momentary, labels: ["Bold","Italic","Code"], target: self, action: #selector(formatSegment(_:)))
            group.label = "Format"; group.paletteLabel = "Format"
            for (index, tip) in ["Bold (⌘B)","Italic (⌘I)","Inline Code (⇧⌘E)"].enumerated() where index < group.subitems.count { group.subitems[index].toolTip = tip }
            group.isEnabled = mode != 2
            if flag { formatGroup = group }
            return group
        case .insert:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "Insert"; item.paletteLabel = "Insert"; item.toolTip = "Insert or change a block"
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Insert")
            item.showsIndicator = true
            item.autovalidates = false
            item.menu = insertMenu()
            item.isEnabled = mode != 2
            if flag { insertItem = item }
            return item
        case .typography:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Typography"; item.paletteLabel = "Typography"; item.toolTip = "Adjust typeface, size, and page layout (⌘,)"
            item.image = NSImage(systemSymbolName: "textformat.size", accessibilityDescription: "Typography")
            item.target = self; item.action = #selector(showTypography(_:))
            if flag { typographyItem = item }
            return item
        case .search:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Find"; item.paletteLabel = "Find"; item.toolTip = "Find in document (⌘F)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
            item.target = self; item.action = #selector(showFind(_:))
            return item
        default:
            return nil
        }
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        item.itemIdentifier == .format ? mode != 2 : true
    }
    private func insertMenu() -> NSMenu {
        let menu = NSMenu(title: "Insert")
        for (label,command) in [("Heading 1","heading:1"),("Heading 2","heading:2"),("Heading 3","heading:3"),("Paragraph","paragraph"),("Bulleted List","bulletList"),("Numbered List","orderedList"),("Checklist","taskList"),("Block Quote","blockquote"),("Code Block","codeBlock"),("Divider","horizontalRule"),("Table","table")] {
            let entry = NSMenuItem(title: label, action: #selector(insertMenuCommand(_:)), keyEquivalent: "")
            entry.representedObject = command; entry.target = self; menu.addItem(entry)
        }
        menu.addItem(.separator())
        let link = NSMenuItem(title: "Link…", action: #selector(insertLink(_:)), keyEquivalent: ""); link.target = self; menu.addItem(link)
        let image = NSMenuItem(title: "Image…", action: #selector(insertImage(_:)), keyEquivalent: ""); image.target = self; menu.addItem(image)
        return menu
    }

    // MARK: Editor bridge

    private func js(_ method: String, _ arguments: [Any] = [], completion: ((Any?, Error?) -> Void)? = nil) {
        guard ready else { completion?(nil,nil); return }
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
            ready = true
            webUnavailable = false
            loadWebDocument()
            applyAppearance()
        case "change":
            if ready, !loadingWebDocument, mode != 2, let markdown = body["markdown"] as? String { markdownDocument?.acceptChange(markdown) }
        case "outline":
            webHeadings = (body["headings"] as? [[String: Any]] ?? []).map { OutlineEntry(title: $0["title"] as? String ?? "Untitled section", level: $0["level"] as? Int ?? 1, id: $0["id"] as? String) }
            if mode != 2 { outline = webHeadings }
        case "selection": selection = body
        case "status":
            canUndoWeb = body["canUndo"] as? Bool ?? false; canRedoWeb = body["canRedo"] as? Bool ?? false
            if mode != 2 {
                statusLabel.stringValue = Self.readingStatus(words: body["words"] as? Int ?? 0)
                showMatches(total: body["matches"] as? Int ?? 0, current: body["matchIndex"] as? Int ?? 0)
            }
        case "openLink": if let raw = body["url"] as? String { openLink(raw) }
        case "error": statusLabel.stringValue = "Couldn’t render this document; showing its text"
        default: break
        }
    }
    static func readingStatus(words: Int) -> String {
        "\(words.formatted()) \(words == 1 ? "word" : "words")  ·  \(max(1,Int(ceil(Double(words)/220)))) min read"
    }
    nonisolated static func wordCount(_ text: String) -> Int {
        wordPattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
    func reloadDocument() {
        guard let doc = markdownDocument else { return }
        if mode == 2 { loadSourceText(doc.markdown) }
        loadWebDocument()
    }
    private func loadWebDocument(preserveHistory: Bool = false) {
        guard ready, let doc = markdownDocument else { return }
        webRevision += 1
        let revision = webRevision
        loadingWebDocument = true
        webNeedsReload = false
        js("load", [["markdown": doc.markdown, "baseURL": "mdview-file:///", "preserveHistory": preserveHistory]]) { [weak self] result, error in
            guard let self, self.webRevision == revision else { return }
            self.loadingWebDocument = false
            if error != nil || result as? Bool != true { self.useSourceAfterWebFailure() }
        }
        if !preserveHistory { js("setMode", [mode == 1 ? "edit" : "read"]) }
    }
    // A failed load can leave the previous document in the page. Never save that
    // buffer or let a late callback replace the most recent native copy.
    private func useSourceAfterWebFailure() {
        webRevision += 1
        modeTransition += 1
        ready = false
        loadingWebDocument = false
        webUnavailable = true
        if mode != 2 {
            loadSourceText(markdownDocument?.markdown ?? "")
            finishMode(2)
        }
        modeLabel.stringValue = "Editor unavailable · Check the last changes in Source"
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { useSourceAfterWebFailure() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        useSourceAfterWebFailure()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        useSourceAfterWebFailure()
    }
    private func loadSourceText(_ text: String) {
        isLoadingSource = true
        sourceMatches = nil
        sourceLineEnding = text.first(where: { $0 == "\r\n" || $0 == "\r" || $0 == "\n" }).map(String.init) ?? "\n"
        sourceText.string = Self.normalizedNewlines(text)
        sourceText.undoManager?.removeAllActions()
        applySourceTypography()
        isLoadingSource = false
        if mode == 2 { updateSourceStatus() }
    }
    private static func normalizedNewlines(_ text: String) -> String {
        guard text.utf8.contains(13) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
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
        let revision = webRevision
        js("getMarkdown") { [weak self] result,error in
            guard let self, self.webRevision == revision, !self.loadingWebDocument, self.mode != 2 else {
                completion(CocoaError(.userCancelled))
                return
            }
            if let error { completion(error); return }
            guard let value = result as? String else {
                completion(NSError(domain: "mdview", code: 1, userInfo: [NSLocalizedDescriptionKey: "The editor could not prepare this document for saving.", NSLocalizedRecoverySuggestionErrorKey: "Keep this window open and try saving again."]))
                return
            }
            self.markdownDocument?.acceptChange(value)
            completion(nil)
        }
    }

    // MARK: Modes

    private func setMode(_ value: Int) {
        modeTransition += 1
        let transition = modeTransition
        guard value != mode else { modeGroup?.selectedIndex = mode; return }
        if value == 2 {
            flushEditorResult { [weak self] error in
                guard let self, transition == self.modeTransition else { return }
                if let error { self.modeGroup?.selectedIndex = self.mode; NSApp.presentError(error); return }
                self.loadSourceText(self.markdownDocument?.markdown ?? "")
                self.finishMode(value)
            }
        } else {
            if webUnavailable {
                guard let editorURL else { modeGroup?.selectedIndex = mode; return }
                webView.loadFileURL(editorURL, allowingReadAccessTo: editorURL.deletingLastPathComponent())
            }
            if mode == 2 && webNeedsReload {
                loadWebDocument(preserveHistory: true)
            }
            sourceRevision += 1
            sourceStatusWork?.cancel()
            sourceStatusWork = nil
            sourceMatches = nil
            finishMode(value)
        }
    }
    private func finishMode(_ value: Int) {
        mode = value; modeGroup?.selectedIndex = value
        sourceScroll.isHidden = value != 2; webView.isHidden = value == 2
        formatGroup?.isEnabled = value != 2; insertItem?.isEnabled = value != 2
        modeLabel.stringValue = ["Preview", "Visual editing", "Markdown source"][value]
        js("setMode", [value == 1 ? "edit" : "read"])
        if value == 2 {
            updateSourceStatus()
            window?.makeFirstResponder(sourceText)
        } else {
            outline = webHeadings
            window?.makeFirstResponder(webView); if value == 1 { js("focus") }
        }
        if !findBar.isHidden, !searchField.stringValue.isEmpty { lastFindQuery = ""; searchChanged(nil) }
    }
    @objc private func modeChanged(_ sender: Any?) {
        guard let group = sender as? NSToolbarItemGroup else { return }
        setMode(group.selectedIndex)
    }
    @objc func selectMode(_ sender: NSMenuItem) { setMode(sender.tag) }
    @objc func toggleOutline(_ sender: Any?) { split.toggleSidebar(sender) }
    @objc private func formatSegment(_ sender: Any?) {
        guard let group = sender as? NSToolbarItemGroup, (0..<3).contains(group.selectedIndex) else { return }
        command(["bold","italic","code"][group.selectedIndex])
    }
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

    // MARK: Source editing

    func textDidChange(_ notification: Notification) {
        guard mode == 2, !isLoadingSource else { return }
        sourceMatches = nil
        var value = Self.normalizedNewlines(sourceText.string)
        if sourceLineEnding != "\n" { value = value.replacingOccurrences(of: "\n", with: sourceLineEnding) }
        markdownDocument?.acceptChange(value)
        webNeedsReload = true
        updateSourceStatus(delay: 0.2)
    }
    private func updateSourceStatus(delay: TimeInterval = 0) {
        guard mode == 2 else { return }
        sourceStatusWork?.cancel()
        sourceRevision += 1
        let revision = sourceRevision
        let text = sourceText.string
        // Parse an immutable snapshot off the main thread. A completed scan can
        // arrive after a new edit or after switching back to the web outline.
        let work = DispatchWorkItem { [weak self] in
            let words = Self.wordCount(text)
            let headings = SourceOutline.headings(in: text)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.mode == 2, revision == self.sourceRevision else { return }
                self.statusLabel.stringValue = Self.readingStatus(words: words)
                self.outline = headings.map { OutlineEntry(title: $0.title, level: $0.level, range: $0.range) }
                self.sourceStatusWork = nil
                if !self.findBar.isHidden, !self.searchField.stringValue.isEmpty, self.sourceMatches == nil {
                    let matches = SourceMatches(self.searchField.stringValue, in: text)
                    self.sourceMatches = matches
                    self.showMatches(total: matches.ranges.count, current: 0)
                }
            }
        }
        sourceStatusWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Outline

    func numberOfRows(in tableView: NSTableView) -> Int { outline.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = outline[row]
        let cell = (tableView.makeView(withIdentifier: OutlineCellView.identifier, owner: nil) as? OutlineCellView) ?? OutlineCellView()
        cell.configure(title: entry.title, level: entry.level)
        return cell
    }
    // Arrow keys and assistive technologies change the selection without a click.
    func tableViewSelectionDidChange(_ notification: Notification) { navigateToSelectedHeading() }
    @objc private func selectHeading(_ sender: Any?) { navigateToSelectedHeading() }
    private func navigateToSelectedHeading() {
        let row = headingTable.selectedRow
        guard row >= 0, row < outline.count else { return }
        let entry = outline[row]
        if mode == 2, let range = entry.range {
            let length = (sourceText.string as NSString).length
            sourceText.setSelectedRange(NSRange(location: min(range.location, length), length: 0))
            // Scrolling from the end first brings the heading to the top of the view.
            sourceText.scrollRangeToVisible(NSRange(location: length, length: 0))
            if range.location <= length {
                sourceText.scrollRangeToVisible(NSRange(location: range.location, length: min(range.length, length - range.location)))
            }
            window?.makeFirstResponder(sourceText)
        } else if let id = entry.id {
            js("scrollToHeading", [id])
        }
    }

    // MARK: Find

    @objc func showFind(_ sender: Any?) { findBar.isHidden = false; window?.makeFirstResponder(searchField) }
    @objc private func hideFind(_ sender: Any?) {
        findBar.isHidden = true; lastFindQuery = ""; matchLabel.stringValue = ""; js("find", [""])
        window?.makeFirstResponder(mode == 2 ? sourceText : webView)
    }
    @objc private func searchChanged(_ sender: Any?) {
        let query = searchField.stringValue
        // Return in the field repeats the action with the same text: step to the next match.
        if !query.isEmpty, query == lastFindQuery { findNext(sender); return }
        lastFindQuery = query
        if mode == 2 { findInSource(backwards: false, initial: true) }
        else { js("find", [query]) }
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
    @objc func useSelectionForFind(_ sender: Any?) {
        if mode == 2 {
            let range = sourceText.selectedRange()
            guard range.length > 0 else { NSSound.beep(); return }
            startFind(with: (sourceText.string as NSString).substring(with: range))
        } else {
            js("selectedText") { [weak self] result, _ in
                guard let text = result as? String, !text.isEmpty else { NSSound.beep(); return }
                self?.startFind(with: text)
            }
        }
    }
    private func startFind(with text: String) {
        showFind(nil)
        searchField.stringValue = text
        lastFindQuery = ""
        searchChanged(nil)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField, commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if searchField.stringValue.isEmpty { hideFind(nil) }
        else { searchField.stringValue = ""; lastFindQuery = ""; searchChanged(nil) }
        return true
    }
    /// "2 of 5" while a query is active, in the TextEdit find-bar style.
    private func showMatches(total: Int, current: Int) {
        guard !findBar.isHidden, !searchField.stringValue.isEmpty else { matchLabel.stringValue = ""; return }
        matchLabel.stringValue = total == 0 ? "Not found" : current > 0 ? "\(current) of \(total)" : "\(total) \(total == 1 ? "match" : "matches")"
    }
    private func findInSource(backwards: Bool, initial: Bool = false) {
        let needle = searchField.stringValue
        guard !needle.isEmpty else { sourceMatches = nil; matchLabel.stringValue = ""; return }
        if sourceMatches?.query != needle { sourceMatches = SourceMatches(needle, in: sourceText.string) }
        let selection = initial ? NSRange(location: 0, length: 0) : sourceText.selectedRange()
        guard let matches = sourceMatches, let index = matches.index(from: selection, backwards: backwards) else {
            showMatches(total: 0, current: 0)
            NSSound.beep()
            return
        }
        showMatches(total: matches.ranges.count, current: index + 1)
        sourceText.setSelectedRange(matches.ranges[index])
        sourceText.scrollRangeToVisible(matches.ranges[index])
    }

    // MARK: Inserting

    @objc func insertLink(_ sender: Any?) {
        guard let window else { return }
        if mode != 1 { setMode(1) }
        FormSheet.present(on: window, title: "Insert Link", message: "The selected text becomes the link. With nothing selected, the address is inserted.", confirm: "Insert", fields: [.init(label: "Address", placeholder: "https://example.com")]) { [weak self] values in
            guard let href = values?.first?.trimmingCharacters(in: .whitespaces), !href.isEmpty else { return }
            self?.command("link", ["href": href])
        }
    }
    @objc func insertImage(_ sender: Any?) {
        guard let window else { return }
        if mode != 1 { setMode(1) }
        FormSheet.present(on: window, title: "Insert Image", message: "Use a web address or a path relative to this Markdown file.", confirm: "Insert", fields: [.init(label: "Image", placeholder: "images/photo.jpg or https://…"), .init(label: "Description", placeholder: "Describes the image for accessibility")]) { [weak self] values in
            guard let values, let src = values.first?.trimmingCharacters(in: .whitespaces), !src.isEmpty else { return }
            self?.command("image", ["src": src, "alt": values.count > 1 ? values[1] : ""])
        }
    }
    /// Files dropped on the editor: Markdown opens in its own window; anything inside the
    /// document's folder is referenced relatively, as an image or a link.
    private func handleDroppedFiles(_ urls: [URL]) -> Bool {
        var handled = false
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if Self.markdownExtensions.contains(ext) {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _,_,error in if let error { NSApp.presentError(error) } }
                handled = true
            } else if let relative = relativePath(to: url) {
                if UTType(filenameExtension: ext)?.conforms(to: .image) == true { command("image", ["src": relative, "alt": url.deletingPathExtension().lastPathComponent]) }
                else { command("link", ["href": relative, "text": url.lastPathComponent]) }
                handled = true
            } else {
                statusLabel.stringValue = markdownDocument?.fileURL == nil ? "Save the document before adding local files" : "Only files inside the document’s folder can be added"
                NSSound.beep()
            }
        }
        return handled
    }
    /// A Markdown-safe path from the document's folder to `file`, or nil when `file` is outside it.
    private func relativePath(to file: URL) -> String? {
        guard let folder = markdownDocument?.fileURL?.deletingLastPathComponent() else { return nil }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(base + "/") else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "()")
        return path.dropFirst(base.count + 1).split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }.joined(separator: "/")
    }

    // MARK: Appearance and printing

    @objc func showTypography(_ sender: Any?) {
        if let popover = typographyPopover, popover.isShown { popover.performClose(sender); return }
        let popover = NSPopover(); popover.behavior = .transient; popover.contentViewController = TypographyController()
        typographyPopover = popover
        if let item = typographyItem, let toolbar = window?.toolbar, toolbar.isVisible, toolbar.items.contains(item) { popover.show(relativeTo: item) }
        else if let view = window?.contentView { popover.show(relativeTo: NSRect(x: view.bounds.midX,y: view.bounds.maxY-12,width: 1,height: 1),of: view,preferredEdge: .minY) }
    }
    // Font-panel validation follows the document responder chain, independently
    // of NSFontManager's explicit display-font action target.
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask { [.collection, .face, .size] }
    private func applyAppearance() {
        let settings = TypographySettings.current
        js("setAppearance", [settings])
        if mode == 2 { applySourceTypography(settings) }
        sourceText.textColor = .textColor; sourceText.backgroundColor = .textBackgroundColor
        let theme = settings["theme"] as? String ?? "system"
        window?.appearance = theme == "light" ? NSAppearance(named: .aqua) : theme == "dark" ? NSAppearance(named: .darkAqua) : nil
    }
    /// The source editor has its own typeface, size and line spacing. A plain-text view
    /// takes the font for all its text; the paragraph style must be applied to the storage too.
    private func applySourceTypography(_ settings: [String: Any] = TypographySettings.current) {
        let font = TypographySettings.font(for: .source)
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = CGFloat(settings["sourceLineHeight"] as? Double ?? 1.45)
        sourceText.font = font
        sourceText.defaultParagraphStyle = style
        sourceText.typingAttributes = [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.textColor]
        if let storage = sourceText.textStorage, storage.length > 0 {
            storage.addAttributes([.font: font, .paragraphStyle: style], range: NSRange(location: 0, length: storage.length))
        }
    }
    /// The Fonts panel edits whichever view is showing: the source editor in Source view, else the reading view.
    @objc func chooseFont(_ sender: Any?) { DisplayFontController.shared.showFonts(for: mode == 2 ? .source : .reading, sender: sender) }
    private func changeTextSize(by delta: Double?) {
        let target: TypographyTarget = mode == 2 ? .source : .reading
        let standard = TypographySettings.defaults[target.sizeKey] as! Double
        let current = TypographySettings.current[target.sizeKey] as? Double ?? standard
        TypographySettings.set(target.sizeKey, delta.map { min(144, max(6, current + $0)) } ?? standard)
    }
    @objc func increaseTextSize(_ sender: Any?) { changeTextSize(by: 1) }
    @objc func decreaseTextSize(_ sender: Any?) { changeTextSize(by: -1) }
    @objc func resetTextSize(_ sender: Any?) { changeTextSize(by: nil) }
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

    // MARK: Links and navigation

    private func openLink(_ raw: String) {
        guard let url = URL(string: raw) else { return }
        if ["http","https","mailto","tel"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        else if let base = markdownDocument?.fileURL?.deletingLastPathComponent(), url.scheme == nil || url.scheme == "mdview-file" || url.isFileURL {
            let file: URL
            if url.isFileURL || url.host == "absolute" { file = URL(fileURLWithPath: url.path).standardizedFileURL }
            else if url.scheme == "mdview-file" { file = base.appendingPathComponent(String(url.path.dropFirst())).standardizedFileURL }
            else { file = URL(string: raw, relativeTo: base.appendingPathComponent("", isDirectory: true))?.absoluteURL.standardizedFileURL ?? base }
            if Self.markdownExtensions.contains(file.pathExtension.lowercased()) {
                NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { _,_,error in if let error { NSApp.presentError(error) } }
            }
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if navigationAction.navigationType == .linkActivated { openLink(url.absoluteString); decisionHandler(.cancel); return }
        // Only the bundled editor page may load here. Anything else, such as a file WebKit
        // would navigate to on its own, is refused so the editor stays in place.
        let isEditor = url.absoluteString == "about:blank" || (url.isFileURL && url.standardizedFileURL.path == editorURL?.standardizedFileURL.path)
        decisionHandler(navigationAction.navigationType == .other && isEditor ? .allow : .cancel)
    }

    // MARK: Validation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoAction(_:)): return mode == 2 ? sourceText.undoManager?.canUndo == true : canUndoWeb
        case #selector(redoAction(_:)): return mode == 2 ? sourceText.undoManager?.canRedo == true : canRedoWeb
        case #selector(toggleOutline(_:)):
            menuItem.title = split.splitViewItems[0].isCollapsed ? "Show Outline" : "Hide Outline"; return true
        case #selector(selectMode(_:)): menuItem.state = menuItem.tag == mode ? .on : .off; return true
        case #selector(chooseFont(_:)): menuItem.title = mode == 2 ? "Choose Source Font…" : "Choose Reading Font…"; return true
        case #selector(formatCommand(_:)), #selector(insertLink(_:)), #selector(insertImage(_:)):
            return mode != 2
        default: return true
        }
    }
}

/// Use the same non-overlapping results for counts and for both directions of Find.
struct SourceMatches {
    let query: String
    private(set) var ranges: [NSRange] = []

    init(_ query: String, in source: String) {
        self.query = query
        guard !query.isEmpty else { return }
        let text = source as NSString
        var cursor = 0
        while cursor < text.length {
            let hit = text.range(of: query, options: .caseInsensitive, range: NSRange(location: cursor, length: text.length - cursor))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            ranges.append(hit)
            cursor = NSMaxRange(hit)
        }
    }

    func index(from selection: NSRange, backwards: Bool) -> Int? {
        guard !ranges.isEmpty else { return nil }
        var low = 0, high = ranges.count
        while low < high {
            let mid = low + (high - low) / 2
            let before = backwards ? NSMaxRange(ranges[mid]) <= selection.location : ranges[mid].location < NSMaxRange(selection)
            if before { low = mid + 1 } else { high = mid }
        }
        return backwards ? (low + ranges.count - 1) % ranges.count : low % ranges.count
    }
}

/// An outline row: heading text indented by level, reused by the table view.
final class OutlineCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("outlineCell")
    private let label = NSTextField(labelWithString: "")
    private var leading: NSLayoutConstraint!
    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        leading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6)
        NSLayoutConstraint.activate([leading, label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(title: String, level: Int) {
        label.stringValue = title
        label.font = .systemFont(ofSize: 12, weight: level == 1 ? .semibold : .regular)
        leading.constant = CGFloat(max(0, level - 1)) * 10 + 6
    }
}
