import XCTest
import AppKit
@testable import mdview

@MainActor
final class MarkdownDocumentTests: XCTestCase {
    private let markdownType = "net.daringfireball.markdown"

    private func roundTrip(_ bytes: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let document = MarkdownDocument()
        try document.read(from: bytes, ofType: markdownType)
        XCTAssertEqual(try document.data(ofType: markdownType), bytes,
                       "Opening and saving an unchanged document must preserve its original bytes.",
                       file: file, line: line)
        XCTAssertFalse(document.isDocumentEdited, "Reading a document must not mark it edited.", file: file, line: line)
    }

    func testUTF8UnicodeAndMissingFinalNewlineStayExact() throws {
        try roundTrip(Data("# Café 日本語 👩🏽‍💻\n\nTwo  spaces and a tab\tremain.\n".utf8))
        try roundTrip(Data("# No final newline\n\nUntouched".utf8))
        try roundTrip(Data())
    }

    func testWindowsAndMixedLineEndingsStayExact() throws {
        try roundTrip(Data("# Windows\r\n\r\nA paragraph.  \r\nA hard break.\r\n".utf8))
        try roundTrip(Data("# Mixed\r\n\nOne\rTwo\n".utf8))
    }

    func testUTF8BOMStaysExact() throws {
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Data("# BOM\n\nCafé 👩🏽‍💻\n".utf8))
        try roundTrip(bytes)
    }

    func testUTF16LittleAndBigEndianStayExact() throws {
        let content = "# Unicode\r\n\r\nCafé 日本語 👩🏽‍💻\r\n"
        var littleEndian = Data([0xFF, 0xFE])
        littleEndian.append(try XCTUnwrap(content.data(using: .utf16LittleEndian)))
        var bigEndian = Data([0xFE, 0xFF])
        bigEndian.append(try XCTUnwrap(content.data(using: .utf16BigEndian)))
        try roundTrip(littleEndian)
        try roundTrip(bigEndian)
    }

    func testInvalidTextIsRejected() {
        let document = MarkdownDocument()
        XCTAssertThrowsError(try document.read(from: Data([0xFF, 0xFF, 0xFF]), ofType: markdownType),
                             "Invalid encoded text must be rejected instead of silently replacing bytes.")
    }

    func testReadingDifferentFilesDoesNotReusePreviousOriginalBytes() throws {
        let document = MarkdownDocument()
        let first = Data("# First\r\n".utf8)
        let second = Data("# Second\n".utf8)
        try document.read(from: first, ofType: markdownType)
        try document.read(from: second, ofType: markdownType)
        XCTAssertEqual(try document.data(ofType: markdownType), second)
    }

    func testAcceptedEditUpdatesSerializedDocumentAndEditedState() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("# Original\r\n".utf8), ofType: markdownType)
        document.acceptChange("# Revised\n\nVisual edit 👩🏽‍💻\n")
        XCTAssertTrue(document.isDocumentEdited)
        XCTAssertEqual(String(decoding: try document.data(ofType: markdownType), as: UTF8.self),
                       "# Revised\n\nVisual edit 👩🏽‍💻\n")
    }

    func testIdenticalEditorUpdateDoesNotMarkDocumentEdited() throws {
        let document = MarkdownDocument()
        let bytes = Data("# Unchanged\r\n".utf8)
        try document.read(from: bytes, ofType: markdownType)
        document.acceptChange(document.markdown)
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertEqual(try document.data(ofType: markdownType), bytes)
    }

    func testReturningToOriginalTextRecoversOriginalEncoding() throws {
        let document = MarkdownDocument()
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Data("# Original\r\n".utf8))
        try document.read(from: bytes, ofType: markdownType)
        let original = document.markdown
        document.acceptChange("# Temporary edit\n")
        document.acceptChange(original)
        XCTAssertEqual(try document.data(ofType: markdownType), bytes)
    }

}
