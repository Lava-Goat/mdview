// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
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

@MainActor
final class EncodingPreservationTests: XCTestCase {
    private let markdownType = "net.daringfireball.markdown"

    func testEditedUTF8BOMDocumentKeepsItsBOM() throws {
        let document = MarkdownDocument()
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Data("# Original\n".utf8))
        try document.read(from: bytes, ofType: markdownType)
        document.acceptChange("# Revised\n")
        let saved = try document.data(ofType: markdownType)
        XCTAssertEqual(saved.prefix(3), Data([0xEF, 0xBB, 0xBF]))
        XCTAssertEqual(String(decoding: saved.dropFirst(3), as: UTF8.self), "# Revised\n")
    }

    func testEditedUTF16DocumentsKeepTheirEncoding() throws {
        for (bom, encoding) in [(Data([0xFF, 0xFE]), String.Encoding.utf16LittleEndian), (Data([0xFE, 0xFF]), .utf16BigEndian)] {
            let document = MarkdownDocument()
            var bytes = bom
            bytes.append(try XCTUnwrap("# Original\r\n".data(using: encoding)))
            try document.read(from: bytes, ofType: markdownType)
            document.acceptChange("# Revised 日本語\r\n")
            let saved = try document.data(ofType: markdownType)
            XCTAssertEqual(saved.prefix(2), bom)
            XCTAssertEqual(String(data: saved.dropFirst(2), encoding: encoding), "# Revised 日本語\r\n")
        }
    }

    func testPlainUTF8StaysPlainUTF8() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("# Original\n".utf8), ofType: markdownType)
        document.acceptChange("# Revised\n")
        XCTAssertEqual(try document.data(ofType: markdownType), Data("# Revised\n".utf8))
    }

    func testDirectlyCreatedDocumentHasMarkdownType() {
        XCTAssertEqual(MarkdownDocument().fileType, markdownType, "The welcome guide must be saveable as Markdown.")
    }
}

final class SourceOutlineTests: XCTestCase {
    func testATXHeadingsWithClosingHashesAndLevels() {
        let source = "# Title #\n\ntext\n\n## Second ##   \n####### not a heading\n#NoSpace\n###### Six\n"
        let headings = SourceOutline.headings(in: source)
        XCTAssertEqual(headings.map(\.title), ["Title", "Second", "Six"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 6])
        XCTAssertEqual((source as NSString).substring(with: headings[1].range), "## Second ##   ")
    }

    func testHeadingsInsideFencesAndFrontMatterAreIgnored() {
        let source = "---\ntitle: Front\n---\n# Real\n```sh\n# comment\n```\n~~~\n## hidden\n~~~\n## After\n"
        XCTAssertEqual(SourceOutline.headings(in: source).map(\.title), ["Real", "After"])
    }

    func testSetextHeadingsAndThematicBreaks() {
        let source = "Intro\n=====\n\n---\n\nSub\n---\n- item\n---\n"
        let headings = SourceOutline.headings(in: source)
        XCTAssertEqual(headings.map { "\($0.level):\($0.title)" }, ["1:Intro", "2:Sub"])
        XCTAssertEqual((source as NSString).substring(with: headings[0].range), "Intro\n=====")
    }

    func testIndentedCodeIsNotAHeading() {
        XCTAssertTrue(SourceOutline.headings(in: "    # code\n").isEmpty)
        XCTAssertEqual(SourceOutline.headings(in: "   # ok\n").map(\.title), ["ok"])
    }

    func testWordCountMatchesEditorRules() {
        XCTAssertEqual(MarkdownWindowController.wordCount("Don’t count punctuation — only words, 3 of them? Café."), 9)
        XCTAssertEqual(MarkdownWindowController.readingStatus(words: 1), "1 word  ·  1 min read")
        XCTAssertEqual(MarkdownWindowController.readingStatus(words: 660), "660 words  ·  3 min read")
    }
}

@MainActor
final class TypographyTests: XCTestCase {
    private let suite = "com.jonerik.mdview.tests.typography"
    override func setUp() {
        super.setUp()
        TypographySettings.store = UserDefaults(suiteName: suite)!
        TypographySettings.store.removePersistentDomain(forName: suite)
    }
    override func tearDown() {
        TypographySettings.store.removePersistentDomain(forName: suite)
        TypographySettings.store = .standard
        super.tearDown()
    }

    func testPresetsAndInstalledFacesResolve() {
        XCTAssertEqual(TypographySettings.resolvedFont(family: "mono", face: "", size: 15).pointSize, 15)
        XCTAssertTrue(TypographySettings.resolvedFont(family: "mono", face: "", size: 15).isFixedPitch)
        XCTAssertFalse(TypographySettings.resolvedFont(family: "sans", face: "", size: 15).isFixedPitch, "The system font must be available for the source view too.")
        XCTAssertEqual(TypographySettings.resolvedFont(family: "Menlo", face: "", size: 13).familyName, "Menlo")
        XCTAssertEqual(TypographySettings.resolvedFont(family: "No Such Family", face: "No Such Face", size: 12).pointSize, 12)
    }

    func testSourceViewHasItsOwnDefaults() {
        XCTAssertEqual(TypographySettings.current["sourceFontFamily"] as? String, "mono")
        XCTAssertEqual(TypographySettings.current["sourceFontSize"] as? Double, 15)
        XCTAssertTrue(TypographySettings.font(for: .source).isFixedPitch)
        TypographySettings.set("sourceFontFamily", "sans")
        XCTAssertFalse(TypographySettings.font(for: .source).isFixedPitch)
        XCTAssertTrue(TypographySettings.font(for: .reading).pointSize == 18, "Changing the source font must not touch the reading font.")
    }

    func testChoosingAFamilyClearsTheInstalledFaceForThatTargetOnly() {
        TypographySettings.setFont(NSFont(name: "Menlo-Bold", size: 14)!, for: .source)
        TypographySettings.setFont(NSFont(name: "Georgia-Italic", size: 20)!, for: .reading)
        TypographySettings.set("sourceFontFamily", "mono")
        XCTAssertEqual(TypographySettings.current["sourceFontFace"] as? String, "")
        XCTAssertEqual(TypographySettings.current["fontFace"] as? String, "Georgia-Italic")
    }

    func testStylesSaveApplyMatchAndDelete() {
        XCTAssertEqual(TypographyStyles.all.map(\.name), ["Default", "Paper", "Night Reading", "Compact"], "Starter styles are seeded once.")
        TypographySettings.set("fontSize", 24.0)
        TypographySettings.set("sourceFontFamily", "sans")
        TypographyStyles.save("  Big and Plain  ")
        XCTAssertEqual(TypographyStyles.current?.name, "Big and Plain")
        TypographySettings.set("fontSize", 25.0)
        XCTAssertNil(TypographyStyles.current, "Edited settings no longer match the saved style.")
        XCTAssertEqual(TypographyStyles.lastApplied?.name, "Big and Plain")
        TypographyStyles.apply(TypographyStyles.all.first { $0.name == "Big and Plain" }!)
        XCTAssertEqual(TypographySettings.current["fontSize"] as? Double, 24)
        XCTAssertEqual(TypographySettings.current["sourceFontFamily"] as? String, "sans")
        TypographyStyles.apply(TypographyStyles.all.first { $0.name == "Default" }!)
        XCTAssertEqual(TypographySettings.current["sourceFontFamily"] as? String, "mono")
        TypographyStyles.delete("Big and Plain")
        XCTAssertFalse(TypographyStyles.all.contains { $0.name == "Big and Plain" })
        XCTAssertEqual(TypographyStyles.current?.name, "Default")
    }

    func testSavingWithAnExistingNameReplacesIt() {
        TypographySettings.set("contentWidth", 800.0)
        TypographyStyles.save("Paper")
        XCTAssertEqual(TypographyStyles.all.filter { $0.name == "Paper" }.count, 1)
        XCTAssertEqual(TypographyStyles.all.first { $0.name == "Paper" }?.settings["contentWidth"] as? Double, 800)
    }
}
