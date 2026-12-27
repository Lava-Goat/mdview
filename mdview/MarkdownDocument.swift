// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit

@objc(MarkdownDocument)
final class MarkdownDocument: NSDocument {
    static let markdownType = "net.daringfireball.markdown"

    /// The byte encodings mdview reads. An edited document is written back in the
    /// encoding it arrived in, so a UTF-16 or BOM-prefixed file stays that way.
    enum TextEncoding: Equatable {
        case utf8, utf8BOM, utf16LittleEndian, utf16BigEndian
        static func detect(_ data: Data) -> TextEncoding {
            if data.starts(with: [0xFF, 0xFE]) { return .utf16LittleEndian }
            if data.starts(with: [0xFE, 0xFF]) { return .utf16BigEndian }
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { return .utf8BOM }
            return .utf8
        }
        var byteOrderMark: Data {
            switch self {
            case .utf8: return Data()
            case .utf8BOM: return Data([0xEF, 0xBB, 0xBF])
            case .utf16LittleEndian: return Data([0xFF, 0xFE])
            case .utf16BigEndian: return Data([0xFE, 0xFF])
            }
        }
        var stringEncoding: String.Encoding {
            switch self {
            case .utf8, .utf8BOM: return .utf8
            case .utf16LittleEndian: return .utf16LittleEndian
            case .utf16BigEndian: return .utf16BigEndian
            }
        }
    }

    var markdown = ""
    private(set) var encoding: TextEncoding = .utf8
    private var originalData: Data?
    private var originalText: String?
    override class var autosavesInPlace: Bool { true }
    override class var preservesVersions: Bool { true }
    override var autosavingFileType: String? { Self.markdownType }

    override init() {
        super.init()
        hasUndoManager = true
        // Documents created directly (the welcome guide) need a type for Save to offer .md.
        fileType = Self.markdownType
    }
    override func makeWindowControllers() {
        addWindowController(MarkdownWindowController(markdownDocument: self))
    }
    override func data(ofType typeName: String) throws -> Data {
        // Swift String equality folds canonically equivalent Unicode sequences.
        // A source edit can intentionally change just the underlying scalars.
        if let originalData, let originalText, markdown.utf8.elementsEqual(originalText.utf8) { return originalData }
        guard !markdown.utf8.contains(0), let body = markdown.data(using: encoding.stringEncoding) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return encoding.byteOrderMark + body
    }
    override func read(from data: Data, ofType typeName: String) throws {
        let detected = TextEncoding.detect(data)
        let payload = data.dropFirst(detected.byteOrderMark.count)
        // Foundation silently drops the last byte of odd-length UTF-16 input.
        guard (detected == .utf8 || detected == .utf8BOM || payload.count.isMultiple(of: 2)),
              let text = String(data: payload, encoding: detected.stringEncoding), !text.utf8.contains(0) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadInapplicableStringEncodingError, userInfo: [NSLocalizedDescriptionKey: "This file isn’t readable Markdown.", NSLocalizedRecoverySuggestionErrorKey: "Save the file as UTF-8 or UTF-16 text, then open it again."])
        }
        markdown = text
        encoding = detected
        originalText = text
        originalData = data
        for controller in windowControllers { (controller as? MarkdownWindowController)?.reloadDocument() }
    }
    func acceptChange(_ value: String) {
        guard !value.utf8.elementsEqual(markdown.utf8) else { return }
        markdown = value
        updateChangeCount(.changeDone)
    }
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let controller = windowControllers.first as? MarkdownWindowController else {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        controller.flushEditorResult { [self] error in
            if let error {
                NSApp.presentError(error)
                reportCancelledClose(to: delegate, selector: shouldCloseSelector, contextInfo: contextInfo)
                return
            }
            canCloseAfterFlushing(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }
    // Close All and Quit wait for this three-argument NSDocument callback even on failure.
    func reportCancelledClose(to delegate: Any, selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let selector, let receiver = delegate as? NSObject, receiver.responds(to: selector),
              let implementation = receiver.method(for: selector) else { return }
        typealias Reply = @convention(c) (AnyObject, Selector, NSDocument, ObjCBool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(implementation, to: Reply.self)(receiver, selector, self, false, contextInfo)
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
    override var fileURL: URL? {
        didSet {
            guard oldValue?.deletingLastPathComponent() != fileURL?.deletingLastPathComponent() else { return }
            DispatchQueue.main.async { [weak self] in
                for controller in self?.windowControllers ?? [] { (controller as? MarkdownWindowController)?.documentLocationChanged() }
            }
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
