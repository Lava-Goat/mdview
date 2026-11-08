#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Lava Goat Software
set -euo pipefail
PROJECT_ROOT="${0:A:h:h}"
BUILD_OUTPUT_ROOT="${MDVIEW_DERIVED_DATA:-$PROJECT_ROOT/.build/DerivedData}"
BUILD_OUTPUT_ROOT="${BUILD_OUTPUT_ROOT:A}"
cd "$PROJECT_ROOT"
(cd WebEditor && npm ci && npm run build)
mkdir -p mdview/Editor
rsync -a --delete WebEditor/dist/ mdview/Editor/
xcodegen generate
xcodebuild -project mdview.xcodeproj -scheme mdview -configuration Release -derivedDataPath "$BUILD_OUTPUT_ROOT" -destination 'generic/platform=macOS' ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
echo "Built: $BUILD_OUTPUT_ROOT/Build/Products/Release/mdview.app"
