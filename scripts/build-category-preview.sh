#!/bin/zsh
set -euo pipefail
base_dir="$(cd "$(dirname "$0")/.." && pwd)"
preview_app="$base_dir/build/CategoryPreview.app"
mkdir -p "$preview_app/Contents/MacOS"
xcrun swiftc -parse-as-library -target arm64-apple-macos14.0 \
  "$base_dir/Sources/ClipboardStore.swift" "$base_dir/Sources/ClipboardActions.swift" \
  "$base_dir/Sources/StripAppearance.swift" "$base_dir/Sources/LibraryView.swift" \
  "$base_dir/Tests/CategoryPreview.swift" -framework AppKit -framework SwiftUI \
  -o "$preview_app/Contents/MacOS/CategoryPreview"
plutil -create xml1 "$preview_app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string cn.zxm.lobsterclipboard.category-preview "$preview_app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string CategoryPreview "$preview_app/Contents/Info.plist"
plutil -insert CFBundleName -string 龙虾分类验证 "$preview_app/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$preview_app/Contents/Info.plist"
codesign --force --sign - "$preview_app"
echo "$preview_app"
