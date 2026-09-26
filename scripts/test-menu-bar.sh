#!/bin/zsh
set -euo pipefail
base_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d /tmp/lobster-menu-bar-tests.XXXXXX)"
cleanup() {
  if [[ -n "$test_dir" && "$test_dir" == /tmp/lobster-menu-bar-tests.* && -d "$test_dir" ]]; then
    /bin/rm -rf -- "$test_dir"
  fi
}
trap cleanup EXIT
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$base_dir/Sources/MenuBarVisibility.swift" "$base_dir/Tests/MenuBarVisibilityTests.swift" \
  -framework AppKit -framework Combine -o "$test_dir/MenuBarVisibilityTests"
"$test_dir/MenuBarVisibilityTests"
