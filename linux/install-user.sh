#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
set -eu

prefix="$HOME/.local"
previous=""
if command -v xdg-mime >/dev/null; then
    previous=$(xdg-mime query default text/markdown 2>/dev/null || :)
fi
cmake --install "${1:-.build/kde}" --prefix "$prefix" --strip
desktop="$prefix/share/applications/com.jonerik.mdview.desktop"

# Plasma may have started before ~/.local/bin existed. Use an absolute path
# for both regular file launches and the New Document desktop action.
temp=$(mktemp "$desktop.XXXXXX")
trap 'rm -f "$temp"' EXIT
awk '
    /^Exec=mdview( |$)/ {
        path = ENVIRON["HOME"] "/.local/bin/mdview"
        gsub(/%/, "%%", path)
        printf "Exec=\"%s\"%s\n", path, substr($0, 12)
        next
    }
    { print }
' "$desktop" > "$temp"
install -m 644 "$temp" "$desktop"
touch "$prefix/share/icons/hicolor"
if command -v update-desktop-database >/dev/null; then
    update-desktop-database "$prefix/share/applications"
fi
# A newly discovered local desktop file can outrank the system fallback,
# even when its installer never explicitly sets a default.
if [ -n "$previous" ] && [ "$previous" != com.jonerik.mdview.desktop ] &&
   [ "$(xdg-mime query default text/markdown)" = com.jonerik.mdview.desktop ]; then
    mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}"
    xdg-mime default "$previous" text/markdown
fi
if command -v kbuildsycoca6 >/dev/null; then
    kbuildsycoca6
fi
