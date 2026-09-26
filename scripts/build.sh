#!/bin/zsh
set -euo pipefail

open_after_build=false
if [[ $# -gt 0 ]]; then
  if [[ $# -ne 1 || "$1" != "--open" ]]; then
    echo "用法：$0 [--open]" >&2
    exit 2
  fi
  open_after_build=true
fi

base_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$base_dir/build"
plist_path="$base_dir/Resources/Info.plist"
app_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$plist_path")"
app_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist_path")"
app_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist_path")"
app_identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist_path")"
deployment_target="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist_path")"

# Bundle metadata supplies names, but must not introduce a different directory.
for path_component in "$app_name" "$app_executable" "$app_version"; do
  if [[ -z "$path_component" || "$path_component" == */* || "$path_component" == . || "$path_component" == .. ]]; then
    echo "Info.plist 包含无效的名称或版本：$path_component" >&2
    exit 1
  fi
done
app_bundle_name="${app_name}.app"
app_dir="$build_dir/$app_bundle_name"
pkg_path="$build_dir/${app_name}-${app_version}-Apple芯片.pkg"

mkdir -p "$build_dir"
staging_dir="$(mktemp -d "$build_dir/.package.XXXXXX")"
cleanup() {
  # Only remove this invocation's private, validated staging directory.
  if [[ -n "$staging_dir" && "$staging_dir" == "$build_dir"/.package.* && -d "$staging_dir" ]]; then
    /bin/rm -rf -- "$staging_dir"
  fi
}
trap cleanup EXIT

payload_dir="$staging_dir/payload"
staged_app="$payload_dir/Applications/$app_bundle_name"
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
zsh "$base_dir/scripts/build-icon.sh" "$staged_app/Contents/Resources/AppIcon.icns"
xcrun swiftc -parse-as-library -O -target "arm64-apple-macos${deployment_target}" \
  -o "$staged_app/Contents/MacOS/$app_executable" "$base_dir"/Sources/*.swift \
  -framework AppKit -framework SwiftUI -framework UniformTypeIdentifiers -framework Carbon
cp "$plist_path" "$staged_app/Contents/Info.plist"
codesign --force --deep --sign - "$staged_app"
codesign --verify --deep --strict "$staged_app"

# Package only the prepared Applications payload, never the source workspace.
pkgbuild --analyze --root "$payload_dir" "$staging_dir/components.plist"
component_path="$(/usr/libexec/PlistBuddy -c 'Print :0:RootRelativeBundlePath' "$staging_dir/components.plist")"
if [[ "$component_path" != "Applications/$app_bundle_name" ]]; then
  echo "安装包组件路径不正确：$component_path" >&2
  exit 1
fi
# Newer pkgbuild versions may omit BundleIsRelocatable from their analysis.
if ! /usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$staging_dir/components.plist" 2>/dev/null; then
  /usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' "$staging_dir/components.plist"
fi
pkgbuild --root "$payload_dir" --identifier "$app_identifier" \
  --component-plist "$staging_dir/components.plist" --version "$app_version" \
  --ownership preserve --install-location / "$staging_dir/application.pkg"

# Keep the old bundle intact even if it is still running. Deployment/relaunch is
# a separate step; a build must not terminate an app or erase its executable.
if [[ -e "$app_dir" || -e "$pkg_path" ]]; then
  previous_dir="$(mktemp -d "$build_dir/.previous.XXXXXX")"
  if [[ -e "$app_dir" ]]; then
    mv "$app_dir" "$previous_dir/$app_bundle_name"
  fi
  if [[ -e "$pkg_path" ]]; then
    mv "$pkg_path" "$previous_dir/$(basename "$pkg_path")"
  fi
  echo "上一版保留在：$previous_dir"
fi
mv "$staged_app" "$app_dir"
mv "$staging_dir/application.pkg" "$pkg_path"
echo "已生成：$app_dir"
echo "安装包：$pkg_path"
if [[ "$open_after_build" == true ]]; then
  open "$app_dir"
fi
