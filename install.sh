#!/bin/zsh
set -euo pipefail

install_paste_pro() {
  if [[ "$(uname -s)" != Darwin ]] || [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ]]; then
    echo "此安装脚本适用于 Apple 芯片的 Mac。" >&2
    return 1
  fi

  local macos_version
  macos_version="$(sw_vers -productVersion)"
  if (( ${macos_version%%.*} < 14 )); then
    echo "Paste Pro 需要 macOS 14 或更新版本。" >&2
    return 1
  fi

  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install
    echo "Apple 命令行工具安装完成后，请重新运行这条安装命令。" >&2
    return 1
  fi

  paste_pro_work_dir="$(mktemp -d "${TMPDIR:-/tmp}/paste-pro-install.XXXXXX")"
  trap 'if [[ -d "$paste_pro_work_dir" && "$paste_pro_work_dir" == */paste-pro-install.* ]]; then /bin/rm -rf -- "$paste_pro_work_dir"; fi' EXIT

  local version=0.3.15
  echo "正在从 GitHub 下载 Paste Pro $version 源码…"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$version" \
    https://github.com/hbiszxm/Paste-Pro.git "$paste_pro_work_dir"
  echo "正在为这台 Mac 构建安装包…"
  PASTE_PRO_SIGN_IDENTITY=- PASTE_PRO_ALLOW_ADHOC=1 zsh "$paste_pro_work_dir/scripts/build.sh"

  echo "正在安装 Paste Pro。系统可能会要求输入管理员密码。"
  sudo /usr/sbin/installer -pkg "$paste_pro_work_dir/build/Paste Pro-$version-Apple芯片.pkg" -target /
  open "/Applications/Paste Pro.app"
}

install_paste_pro
