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
provisioning_profile="${PASTE_PRO_PROVISIONING_PROFILE:-}"
sign_identity="${PASTE_PRO_SIGN_IDENTITY:-}"
installer_identity="${PASTE_PRO_INSTALLER_IDENTITY:-}"
allow_adhoc="${PASTE_PRO_ALLOW_ADHOC:-0}"

# Privacy permissions on macOS are tied to the app's designated code
# requirement. An ad-hoc signature includes the changing code hash, which made
# Accessibility permission expire after every Paste Pro update. Prefer a
# Developer ID identity, then the stable Apple Development identity available
# on the owner's Mac. Ad-hoc signing now requires an explicit opt-in.
if [[ -z "$sign_identity" ]]; then
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  identity_line="$(printf '%s\n' "$identities" | grep -E '"Developer ID Application: .+ \(329WS45Z2R\)"' | head -n 1 || true)"
  if [[ -z "$identity_line" ]]; then
    identity_line="$(printf '%s\n' "$identities" | grep -F '"Apple Development: 晓明 邹 (5FC6PGFZGX)"' | tail -n 1 || true)"
  fi
  if [[ -n "$identity_line" ]]; then
    sign_identity="$(printf '%s\n' "$identity_line" | awk '{print $2}')"
  elif [[ "$allow_adhoc" == "1" ]]; then
    sign_identity="-"
  else
    echo "找不到 Paste Pro 的稳定 Apple 签名身份。为避免更新后辅助功能授权失效，已停止构建。" >&2
    echo "请安装 Apple Development/Developer ID Application 证书，或仅在明确接受权限失效时设置 PASTE_PRO_ALLOW_ADHOC=1。" >&2
    exit 1
  fi
fi

if [[ -n "$provisioning_profile" ]]; then
  if [[ ! -f "$provisioning_profile" ]]; then
    echo "找不到描述文件：$provisioning_profile" >&2
    exit 1
  fi
  if [[ "$sign_identity" == "-" ]]; then
    echo "iCloud 描述文件不能与临时签名一起使用。" >&2
    exit 1
  fi
fi
if [[ -n "$installer_identity" && "$sign_identity" == "-" ]]; then
  echo "安装包签名不能搭配临时应用签名。" >&2
  exit 1
fi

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
if [[ -n "$provisioning_profile" ]]; then
  profile_plist="$staging_dir/profile.plist"
  entitlements_plist="$staging_dir/entitlements.plist"
  security cms -D -i "$provisioning_profile" > "$profile_plist"
  profile_app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$profile_plist" 2>/dev/null || true)"
  if [[ "$profile_app_id" != *".$app_identifier" ]]; then
    echo "描述文件不属于 $app_identifier：${profile_app_id:-未找到 App ID}" >&2
    exit 1
  fi
  profile_services="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.icloud-services' "$profile_plist" 2>/dev/null || true)"
  profile_containers="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.ubiquity-container-identifiers' "$profile_plist" 2>/dev/null || true)"
  if [[ "$profile_services" != *"CloudDocuments"* || "$profile_containers" != *"iCloud.cn.zxm.lobsterclipboard"* ]]; then
    echo "描述文件缺少 Paste Pro 的 iCloud Documents 权限，请在开发者后台重新生成。" >&2
    exit 1
  fi
  plutil -extract Entitlements xml1 -o "$entitlements_plist" "$profile_plist"
  cp "$provisioning_profile" "$staged_app/Contents/embedded.provisionprofile"
  codesign --force --deep --options runtime --timestamp --entitlements "$entitlements_plist" --sign "$sign_identity" "$staged_app"
elif [[ "$sign_identity" != "-" ]]; then
  echo "使用固定 Apple 签名身份构建，后续更新将保持相同的隐私授权身份。"
  codesign --force --deep --options runtime --timestamp --sign "$sign_identity" "$staged_app"
else
  echo "警告：已明确允许本机临时签名；更新后辅助功能授权会失效，iCloud 同步不会启用。"
  codesign --force --deep --sign - "$staged_app"
fi
codesign --verify --deep --strict "$staged_app"
if [[ "$sign_identity" != "-" ]]; then
  signature_details="$(codesign -dvv "$staged_app" 2>&1)"
  designated_requirement="$(codesign -d -r- "$staged_app" 2>&1)"
  if [[ "$signature_details" == *"Signature=adhoc"* || "$signature_details" == *"TeamIdentifier=not set"* || "$designated_requirement" == *"cdhash"* ]]; then
    echo "签名身份不稳定：拒绝生成会在更新后丢失辅助功能授权的安装包。" >&2
    exit 1
  fi
fi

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
if [[ -n "$installer_identity" ]]; then
  productsign --sign "$installer_identity" "$staging_dir/application.pkg" "$staging_dir/application-signed.pkg"
  mv "$staging_dir/application-signed.pkg" "$staging_dir/application.pkg"
fi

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
