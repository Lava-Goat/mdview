// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit
import CoreServices
import UniformTypeIdentifiers
let bundleID = "com.jonerik.mdview" as CFString
var identifiers = Set(["net.daringfireball.markdown", "public.markdown"])
for ext in ["md", "markdown", "mdown", "mkd", "mkdn"] {
    if let identifier = UTType(filenameExtension: ext)?.identifier { identifiers.insert(identifier) }
}
for identifier in identifiers.sorted() {
    let result = LSSetDefaultRoleHandlerForContentType(identifier as CFString, .all, bundleID)
    if result != noErr { fputs("Could not set \(identifier): \(result)\n", stderr); exit(1) }
}
print("Registered mdview as the default Markdown app. Finder may take a moment to refresh its association cache.")
