#!/bin/zsh
set -euo pipefail

base_dir="$(cd "$(dirname "$0")/.." && pwd)"
deployment_target="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$base_dir/Resources/Info.plist")"
test_dir="$(mktemp -d /tmp/lobster-shortcut-tests.XXXXXX)"
cleanup() {
  if [[ -n "$test_dir" && "$test_dir" == /tmp/lobster-shortcut-tests.* && -d "$test_dir" ]]; then
    /bin/rm -rf -- "$test_dir"
  fi
}
trap cleanup EXIT

# Compile only the shortcut helper and regression executable. The app, user
# preferences, clipboard and production shortcut are never loaded or changed.
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos${deployment_target}" \
  "$base_dir/Sources/GlobalShortcut.swift" "$base_dir/Tests/GlobalShortcutTests.swift" \
  -framework AppKit -framework Carbon -o "$test_dir/GlobalShortcutTests"
"$test_dir/GlobalShortcutTests"
