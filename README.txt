mdview 1.3.1

A Markdown reader and editor for macOS and KDE Plasma.

Linux / KDE Plasma 6
See linux/README.md for the Qt 6 build, desktop integration and shortcuts.
Both versions use the bundled editor in mdview/Editor.

macOS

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

Download
The latest release is at https://github.com/Lava-Goat/mdview/releases/latest
On a Mac with Apple silicon running macOS 14 or later, download
mdview-1.3.1-arm64.zip, open it, and drag mdview.app into Applications.
The app is signed with a Developer ID and notarized by Apple. Choose
mdview > Make Default Markdown App to open .md files in it.

For KDE Plasma 6 on Debian 13, download the .deb for your processor (amd64
for Intel or AMD, arm64 for 64-bit Arm) and open it in Discover. The Linux
source and build instructions are on the kde branch in linux/README.md.

Changes in 1.3
Large tables open faster, and Find and word counting do less work on each
edit. The visual editor keeps line breaks in tables, indentation in nested
code fences and complete image descriptions. Source and Preview agree on
headings after an opening divider. If the visual editor fails to load, the
app returns to Source with the last synchronized text. Check recent edits
before saving. On the Mac, zoom now follows the active view.

Requirements for building
To build from source you need Xcode 16 or later. This version was built
with Xcode 27.

Build in Xcode
The Xcode project and the compiled editor are checked in, so Xcode is the
only tool you need.
  1. Clone this repository and open mdview.xcodeproj in Xcode.
  2. Choose Product > Run (Command-R).

Signing
By default the app is signed to run locally, which needs no Apple account
and no change to the project. To sign with your own team, create
Config/Local.xcconfig with these two lines (Git ignores the file):
  DEVELOPMENT_TEAM = <your team ID>
  CODE_SIGN_IDENTITY = Apple Development
Builds in Xcode, in Terminal and by build.sh all use it. The defaults
live in Config/Signing.xcconfig.

Build in Terminal
This command builds an Apple silicon (arm64) Release app:
  xcodebuild -project mdview.xcodeproj -scheme mdview \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath .build/DerivedData build
The app appears at .build/DerivedData/Build/Products/Release/mdview.app.

Install
Quit mdview if it is running, then run:
  ./Scripts/install.sh
The script copies the Release app built above into /Applications, makes
mdview the default app for Markdown files, and opens it. To install a
build from somewhere else, such as Xcode's build folder (Product > Show
Build Folder in Finder), pass the path to its mdview.app. To keep your
current Markdown app, drag mdview.app into Applications instead; mdview >
Make Default Markdown App can switch it later.

Regenerate the project and editor
To rebuild everything from source, install Xcode, Node with npm, and
XcodeGen, then run:
  ./Scripts/build.sh
The script installs the locked npm packages, bundles the offline editor,
regenerates the Xcode project from project.yml, and builds an arm64
Release app in .build/DerivedData, signed as described under Signing. To
build elsewhere, set MDVIEW_DERIVED_DATA for both build.sh and install.sh.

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
