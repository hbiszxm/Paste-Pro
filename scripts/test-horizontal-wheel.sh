#!/bin/zsh
set -euo pipefail

base_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp/}paste-pro-wheel-tests.XXXXXX")"
cleanup() {
  if [[ -n "$test_dir" && "$test_dir" == */paste-pro-wheel-tests.* && -d "$test_dir" ]]; then
    /bin/rm -rf -- "$test_dir"
  fi
}
trap cleanup EXIT

xcrun swiftc -parse-as-library -target arm64-apple-macos14.0 \
  "$base_dir/Sources/StripAppearance.swift" \
  "$base_dir/Sources/PanelPresentationState.swift" \
  "$base_dir/Sources/HorizontalWheelSupport.swift" \
  "$base_dir/Tests/HorizontalWheelSupportTests.swift" \
  -framework AppKit -framework SwiftUI -o "$test_dir/HorizontalWheelSupportTests"
"$test_dir/HorizontalWheelSupportTests"
