# mdview for KDE Plasma 6

Open a Markdown document from Dolphin, drop it on a window, or run `mdview notes.md`. Multiple files open in tabs. The first launch without a filename shows a short guide. Press F1 to reopen it.

## Controls

| Action | Shortcut |
| --- | --- |
| Preview, Edit, Source | Ctrl+1, Ctrl+2, Ctrl+3 |
| New document, new window | Ctrl+N, Ctrl+Shift+N |
| Open, save, save as | Ctrl+O, Ctrl+S, Ctrl+Shift+S |
| Rename or move, reload | F2, F5 |
| Toggle the outline | F4 |
| Find, use selection | Ctrl+F, Ctrl+E |
| Next, previous match | F3, Shift+F3 |
| Bold, italic, inline code | Ctrl+B, Ctrl+I, Ctrl+Shift+E |
| Insert link | Ctrl+K |
| Typography | Ctrl+, |
| Increase, decrease, reset size | Ctrl++, Ctrl+−, Ctrl+0 |
| Print, page setup | Ctrl+P, Ctrl+Shift+P |
| Close tab, quit | Ctrl+W, Ctrl+Q |

Preview and Edit use the same offline ProseMirror bundle as macOS. Click links in Preview or Ctrl+click in Edit. Format commands switch from Preview to Edit. The Source view uses a native Qt text editor with KDE's Markdown highlighting. Use Typography to set fonts, sizes and line spacing separately, choose document colors, and save named styles. System colors track the desktop palette.

The app uses Qt Widgets, Qt WebEngine and KDE Frameworks. On Plasma, keep the KDE platform integration and Breeze icons installed for desktop file dialogs, colors and icons. The app launcher advertises Markdown support without changing the default application.

## Building on Debian 13

Run these commands from the repository root. The shared JavaScript bundle and KDE icon artwork are included. Qt renders the launcher icons during the build, using a simplified drawing at 32 pixels and below.

```sh
sudo apt install build-essential file cmake ninja-build qt6-base-dev qt6-webengine-dev qt6-webchannel-dev qt6-svg-plugins libkf6syntaxhighlighting-dev
cmake -S linux -B .build/kde -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build .build/kde
ctest --test-dir .build/kde --output-on-failure
.build/kde/mdview
```

Tests use a real Qt WebEngine process. For a headless session, set `QT_QPA_PLATFORM=offscreen` and `QT_QUICK_BACKEND=software` and run as a regular user with Chromium sandbox support.

### Installation

For a per-user Plasma installation, run `./linux/install-user.sh .build/kde`. This installs the executable in `~/.local/bin`, the launcher, scalable and fixed-size icons, and license notices. It refreshes Plasma's menu and Dolphin's Open With list. The launcher works immediately, including in sessions that started before the bin directory existed. Right-click the launcher and select **New Document** to start with a blank page.

For a Debian package, run `(cd .build/kde && cpack -G DEB)`. CPack uses dpkg-shlibdeps from dpkg-dev and the file utility to determine the required libraries. Install the generated package with Discover or `sudo apt install ./.build/kde/mdview_*.deb`.

## Files and privacy

- Saving uses atomic replacement. A manual save checks for changes on disk and offers to save a copy. Under Settings, **Automatically Save Named Documents** writes changes every five seconds and pauses on conflicts. This option starts off. Unsaved changes trigger a prompt on close. The Linux build does not implement macOS document version history.
- An unedited document keeps its original bytes. After editing, mdview retains UTF-8 or BOM-marked UTF-16 and the file's line-ending convention. Visual edits can normalize the spelling of a changed block. Use Source for precise control of Markdown, front matter or raw HTML.
- The editor loads from compiled resources. Each tab has a private web profile. Document HTML is inert. Local images must resolve inside the document folder, including after following symlinks, and be at most 30 MB. Remote images may contact their hosts. External links open through the desktop.
- Typography, recent paths and window preferences are stored in the user's Qt settings. File → Open Recent → Clear List removes recent paths.

mdview is licensed under AGPL-3.0-or-later. See [LICENSE](../LICENSE) and the [bundled notices](../mdview/Editor/THIRD-PARTY-NOTICES.txt).
