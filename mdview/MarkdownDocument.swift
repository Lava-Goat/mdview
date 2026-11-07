import AppKit

@objc(MarkdownDocument)
final class MarkdownDocument: NSDocument {
    var markdown = ""
    private var originalData: Data?
    private var originalText: String?
    override class var autosavesInPlace: Bool { true }
    override class var preservesVersions: Bool { true }
    override var autosavingFileType: String? { "net.daringfireball.markdown" }

    override init() {
        super.init()
        hasUndoManager = true
    }
    override func makeWindowControllers() {
        addWindowController(MarkdownWindowController(markdownDocument: self))
    }
    override func data(ofType typeName: String) throws -> Data {
        if let originalData, markdown == originalText { return originalData }
        guard let data = markdown.data(using: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        return data
    }
    override func read(from data: Data, ofType typeName: String) throws {
        let text: String?
        if data.starts(with: [0xFF,0xFE]) || data.starts(with: [0xFE,0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            let payload = data.starts(with: [0xEF,0xBB,0xBF]) ? data.dropFirst(3) : data[...]
            text = String(data: payload, encoding: .utf8)
        }
        guard let text, !text.contains("\0") else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadInapplicableStringEncodingError, userInfo: [NSLocalizedDescriptionKey: "This file isn’t readable Markdown.", NSLocalizedRecoverySuggestionErrorKey: "Save the file as UTF-8 or UTF-16 text, then open it again."])
        }
        markdown = text
        originalText = text
        originalData = data
        for controller in windowControllers { (controller as? MarkdownWindowController)?.reloadDocument() }
    }
    func acceptChange(_ value: String) {
        guard value != markdown else { return }
        markdown = value
        updateChangeCount(.changeDone)
    }
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let controller = windowControllers.first as? MarkdownWindowController else {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        controller.flushEditorResult { [weak self] error in
            if let error { NSApp.presentError(error); return }
            self?.canCloseAfterFlushing(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }
    private func canCloseAfterFlushing(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        guard let controller = windowControllers.first as? MarkdownWindowController else {
            super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
            return
        }
        controller.flushEditorResult { [weak self] error in
            guard let self else { completionHandler(CocoaError(.userCancelled)); return }
            if let error { completionHandler(error); return }
            self.saveAfterFlushing(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
        }
    }
    private func saveAfterFlushing(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
    }
    override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: absoluteOriginalContentsURL)
        DispatchQueue.main.async { [weak self] in
            for controller in self?.windowControllers ?? [] { (controller as? MarkdownWindowController)?.documentLocationChanged() }
        }
    }
    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        savePanel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        savePanel.allowsOtherFileTypes = true
        if fileURL == nil { savePanel.nameFieldStringValue = "Untitled.md" }
        return true
    }
    static let welcome = """
    # A little room to think.

    Welcome to **mdview**. A quiet place for Markdown, with the familiarity of a Mac app.

    ## Read beautifully

    Your words deserve a little breathing room. Open a Markdown document and settle into a thoughtful reading view, with crisp headings, generous spacing, and typography that feels right at home.

    > Simplicity is about making room for what matters.

    ## Make it yours

    Choose **Typography** in the toolbar to find your favorite typeface, set a comfortable text size, and adjust the width of the page. Your reading preferences follow you from one document to the next.

    ## Edit what you see

    Switch to **Edit** to write directly on the page. Select a phrase and press **⌘B** for bold or **⌘I** for italic. The **Format** menu has headings, lists, links, tables, and more.

    - [x] A familiar Mac document window
    - [x] Beautiful reading, in light or dark
    - [ ] Your next great idea

    Prefer working with Markdown? **Source** is always one click away. Your documents remain ordinary `.md` files.

    ## A few useful shortcuts

    | Action | Shortcut |
    | :--- | :--- |
    | Open a document | ⌘O |
    | Save your changes | ⌘S |
    | Find in a document | ⌘F |
    | Add a link | ⌘K |
    | Adjust typography | ⌘, |

    ```swift
    let idea = "Something worth writing down."
    print(idea)
    ```

    ---

    Start with **File → New**, or open a Markdown file to make yourself at home.
    """
}
