#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Lava Goat Software
set -euo pipefail
PROJECT_ROOT="${0:A:h:h}"
BUILD_OUTPUT_ROOT="${MDVIEW_DERIVED_DATA:-$PROJECT_ROOT/.build/DerivedData}"
BUILD_OUTPUT_ROOT="${BUILD_OUTPUT_ROOT:A}"
APP_SOURCE="${1:-$BUILD_OUTPUT_ROOT/Build/Products/Release/mdview.app}"
if [[ ! -d "$APP_SOURCE" ]]; then
  echo 'Build mdview first with Scripts/build.sh, or pass the path to a built mdview.app.' >&2
  exit 1
fi
codesign --verify --deep --strict "$APP_SOURCE"
if pgrep -x mdview >/dev/null; then
  echo 'Quit mdview before installing the new version.' >&2
  exit 1
fi
ditto "$APP_SOURCE" /Applications/mdview.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/mdview.app
swift "$PROJECT_ROOT/Scripts/SetDefault.swift"
open -a /Applications/mdview.app
