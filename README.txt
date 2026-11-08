mdview 1.2

A native macOS document app for reading and editing Markdown.

Use Preview for reading, Edit to write directly on the rendered page, or
Source for the Markdown text (Command-1, 2, 3). Typography in the toolbar
(also mdview > Settings…, Command-comma) controls the reading view's
typeface, size, line spacing, page width, and light/dark appearance, and
separately the Source view's typeface, size, and line spacing, so source
can be set in SF Mono, the system font, a serif, or any installed face.
Choose Installed Font… in either typeface menu opens the native macOS
Fonts panel; View > Choose Reading Font… (Command-T) opens it for the
view you are looking at. Settings persist across documents and launches.
The Style menu at the top of the popover, and View > Typography Style,
save the whole set of settings under a name and switch between saved
styles; a few starter styles are included and can be changed or deleted.
The Format menu and toolbar support headings, bold, italic, strikethrough,
inline code (Shift-Command-E), fenced code, quotes, lists, checklists,
links, images, and tables. Drop a Markdown file on a window to open it;
drop an image or other file from the document's folder to insert a
reference to it. Links open in Preview with a click, and while editing
with Command-click.
The outline sidebar (Control-Command-S) lists headings in every view and
scrolls to them, including in Source. Find is Command-F: Return steps to
the next match, Escape clears and then closes the bar, and Command-E
uses the selection. Print is Command-P; Page Setup is Shift-Command-P.

Documents use standard macOS Open, Save, Save As, Duplicate, Rename,
Move, recent documents, autosave, versioning, and multiple windows/tabs.
Unchanged documents preserve their original bytes, including BOMs and
line endings. Edited documents keep the encoding they were opened with
(UTF-8, UTF-8 with BOM, or UTF-16 with its byte order mark) and their
line endings. Visual edits may normalize the Markdown spelling of the
block being edited. Unmodified blocks retain their source. Raw HTML, front matter, and unsupported
extensions are preserved as inert content and can be edited in Source.
Images resolve relative to the document; local images must live inside
its folder (or a descendant). Inline scripts in Markdown do not execute.

Installation
The completed app is installed at /Applications/mdview.app and registered
as this Mac's default Markdown app. For another installation, extract
mdview.zip, drag mdview.app to Applications, then use mdview > Make Default
Markdown App. This is Apple Development signed using the local Xcode
account, with hardened runtime. It is not notarized for public distribution.
It is universal (Apple silicon and Intel), targeting macOS 14 or newer.
Actual native UI tests ran on this Apple silicon Mac with macOS 27.0.1.

Build from source
Open mdview.xcodeproj in Xcode and select the mdview scheme.
The compiled editor is included at mdview/Editor for immediate Xcode builds.
To regenerate everything, install Xcode, Node/npm, and XcodeGen, then run:
  ./Scripts/build.sh
The script installs locked npm packages, bundles the offline editor,
regenerates the Xcode project, and builds a signed universal Release app.
Build output stays in .build/DerivedData inside the checkout. To use another
location, set MDVIEW_DERIVED_DATA for both build.sh and install.sh.
It uses the development team selected on this machine, 7229RDFA76.
Adjust DEVELOPMENT_TEAM in project.yml to use a different account.
To install a freshly built version, quit mdview and run:
  ./Scripts/install.sh

Tests
  (cd WebEditor && npm ci && npm test)
  xcodebuild -project mdview.xcodeproj -scheme mdview \
    -destination 'platform=macOS,arch=arm64' test

Architecture
AppKit/NSDocument handles native windows, controls, menus, persistence,
printing, and file registration. A bundled ProseMirror editor in WKWebView
handles structured rich editing and Markdown conversion. NSTextView
provides the optional source editor. No server or network connection is
needed for the editor. Remote images/links may access the network.
Open-source licenses are bundled in the app and editor directory.

License
Copyright © 2026 Lava Goat Software. mdview is free software: you can
redistribute it and/or modify it under the terms of the GNU Affero General
Public License as published by the Free Software Foundation, either version
3 of the License, or (at your option) any later version. It is distributed
WITHOUT ANY WARRANTY; see LICENSE for the full text. Bundled third-party
components keep their own licenses, listed in the app and in mdview/Editor.
