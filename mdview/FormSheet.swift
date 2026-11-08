// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit

/// A compact sheet that asks for one or two values. Sheets, not alerts, are the Mac
/// convention for collecting input: the first field is focused, Return confirms,
/// Escape cancels, and the buttons sit at the lower right.
final class FormSheet: NSViewController {
    struct Field {
        let label: String
        let placeholder: String
        var value = ""
    }
    private let heading: String
    private let message: String?
    private let confirmTitle: String
    private let fields: [Field]
    private var inputs: [NSTextField] = []
    private var completion: (([String]?) -> Void)?

    static func present(on window: NSWindow, title: String, message: String? = nil, confirm: String, fields: [Field], completion: @escaping ([String]?) -> Void) {
        let controller = FormSheet(title: title, message: message, confirm: confirm, fields: fields, completion: completion)
        let sheet = NSWindow(contentViewController: controller)
        sheet.styleMask = [.titled]
        sheet.title = title
        window.beginSheet(sheet)
    }

    private init(title: String, message: String?, confirm: String, fields: [Field], completion: @escaping ([String]?) -> Void) {
        heading = title
        self.message = message
        confirmTitle = confirm
        self.fields = fields
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        let title = NSTextField(labelWithString: heading)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(title)
        if let message {
            let info = NSTextField(wrappingLabelWithString: message)
            info.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            info.textColor = .secondaryLabelColor
            info.preferredMaxLayoutWidth = 420
            stack.addArrangedSubview(info)
        }
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        for field in fields {
            let label = NSTextField(labelWithString: field.label + ":")
            let input = NSTextField(string: field.value)
            input.placeholderString = field.placeholder
            input.widthAnchor.constraint(equalToConstant: 340).isActive = true
            inputs.append(input)
            grid.addRow(with: [label, input])
        }
        stack.addArrangedSubview(grid)
        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 12
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: confirmTitle, target: self, action: #selector(confirm(_:)))
        confirm.keyEquivalent = "\r"
        for button in [cancel, confirm] {
            button.bezelStyle = .rounded
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        }
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(cancel)
        buttons.addArrangedSubview(confirm)
        stack.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        for (index, input) in inputs.enumerated() where index + 1 < inputs.count { input.nextKeyView = inputs[index + 1] }
        view = stack
        preferredContentSize = stack.fittingSize
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.initialFirstResponder = inputs.first
        view.window?.makeFirstResponder(inputs.first)
    }
    @objc private func cancel(_ sender: Any?) { finish(nil) }
    @objc private func confirm(_ sender: Any?) { finish(inputs.map { $0.stringValue }) }
    private func finish(_ values: [String]?) {
        guard let window = view.window else { return }
        window.sheetParent?.endSheet(window)
        completion?(values)
        completion = nil
    }
}
