#!/bin/zsh
set -euo pipefail

base_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp/}paste-pro-interaction-tests.XXXXXX")"
cleanup() {
  if [[ -n "$test_dir" && "$test_dir" == */paste-pro-interaction-tests.* && -d "$test_dir" ]]; then
    /bin/rm -rf -- "$test_dir"
  fi
}
trap cleanup EXIT

xcrun swiftc -parse-as-library \
  "$base_dir/Sources/ClipInteractionPolicy.swift" \
  "$base_dir/Tests/ClipInteractionPolicyTests.swift" \
  -o "$test_dir/ClipInteractionPolicyTests"
"$test_dir/ClipInteractionPolicyTests"
