#!/bin/zsh
set -euo pipefail

base_dir="$(cd "$(dirname "$0")/.." && pwd)"
source_icon="$base_dir/Resources/AppIcon.png"
output_icon="${1:-$base_dir/Resources/AppIcon.icns}"

if [[ ! -f "$source_icon" ]]; then
  echo "缺少图标源文件：$source_icon" >&2
  exit 1
fi

icon_work_dir="$(mktemp -d "${TMPDIR:-/tmp}/lobster-icon.XXXXXX")"
cleanup_icon() {
  if [[ -n "$icon_work_dir" && -d "$icon_work_dir" && "$icon_work_dir" == */lobster-icon.* ]]; then
    /bin/rm -rf -- "$icon_work_dir"
  fi
}
trap cleanup_icon EXIT
iconset_dir="$icon_work_dir/AppIcon.iconset"
mkdir -p "$iconset_dir" "$(dirname "$output_icon")"

# Preserve alpha while creating every standard macOS icon representation.
for icon_size in 16 32 128 256 512; do
  sips -z "$icon_size" "$icon_size" "$source_icon" --out "$iconset_dir/icon_${icon_size}x${icon_size}.png" >/dev/null
  retina_size=$((icon_size * 2))
  sips -z "$retina_size" "$retina_size" "$source_icon" --out "$iconset_dir/icon_${icon_size}x${icon_size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset_dir" -o "$output_icon"
echo "已生成应用图标：$output_icon"
