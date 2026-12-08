# Paste Pro

<img src="Resources/AppIcon.png" width="128" alt="Paste Pro 应用图标">

当前版本：**0.3.15**（构建 21）。个人使用的原生 macOS 剪贴板管理工具，支持 Apple 芯片、macOS 14 或更新系统。名称为 `Paste Pro`，使用重新设计的蓝色剪贴板图标；运行时不占用 Dock，卡片的来源应用图标四周留白。

本地 macOS 剪贴板历史工具，使用屏幕底部横向卡片面板。面板覆盖 Dock、铺满屏幕宽度；总高 332 点，卡片 240 × 240 点，卡片间距 24 点。默认 ⇧⌘V 显示/隐藏，点击面板外、切换应用或按 Esc 收起。右侧更多菜单打开关于、设置和退出。

## 下载与安装

在 Apple 芯片 Mac（macOS 14 或更新版本）的终端粘贴这条命令：

```zsh
curl -fsSL https://raw.githubusercontent.com/hbiszxm/Paste-Pro/main/install.sh | zsh
```

脚本会拉取源码，在本机打包、安装到 `/Applications/Paste Pro.app` 并打开。安装时可能需要输入管理员密码。首次使用如提示安装 Apple 命令行工具，等安装完成后再运行同一条命令。

[Releases 上的旧版 0.3.15 安装包](https://github.com/hbiszxm/Paste-Pro/releases/tag/v0.3.15) 使用的签名证书已被吊销，macOS 可能在安装后阻止启动。请使用上面的一键安装命令。

更名保留原 Bundle ID `cn.zxm.lobsterclipboard`、UserDefaults 键和历史目录，因此历史、收藏、分类或快捷键设置继续沿用。安装包不会自动删除旧名称的 `/Applications/龙虾剪贴板.app`；升级时应先退出旧版，确认新版运行正常后再将旧应用移至废纸篓，避免同时运行两个副本。不要删除历史目录。

## 构建与启动

需要 macOS 和 Xcode Command Line Tools；无需第三方包管理器或依赖。

```zsh
./scripts/build.sh
```

构建不自动启动；加 `--open` 可构建后打开。产物为 `build/Paste Pro.app` 和 `build/Paste Pro-0.3.15-Apple芯片.pkg`。应用名、可执行文件名和版本从 `Resources/Info.plist` 读取，包含空格的路径会正确引用。构建脚本会从 `Resources/AppIcon.png` 生成多尺寸 `.icns` 图标并放入应用包，不会删除旧名称的构建产物；同名产物会先保留到 `build/.previous.*`。

卡片显示真实剪贴板内容和来源应用图标。文本、图片或文件内容相同时只保留一张卡片；再次复制会把原记录刷新到第 1 位，并合并保留收藏、分类和自定义名称。每次唤出面板都回到“剪贴板”最左侧，选中最新的可粘贴内容，不保留上次浏览的滚动位置。双击旧卡片完成粘贴后，该记录会刷新为“现在”并移到第 1 位，不会生成重复记录。来源图标以 36 × 36 点等比居中显示在 56 × 52 点区域，四周保留空隙；不改变卡片尺寸或图片预览。图片底部显示实际像素尺寸；单击选择，双击会复制内容、收起面板，并直接粘贴到唤出 Paste Pro 前的当前应用。右键“复制”仍只复制到系统剪贴板，右键还提供重命名、固定、收藏和删除。

鼠标位于卡片区域时，普通鼠标的纵向滚轮会转换为横向浏览记录；触控板原有的左右滑动保持不变。顶部工具栏和分类标签不受此转换影响。

## 分类与固定

- 顶部“剪贴板”显示全部历史，包括已固定的项目；分类以带颜色圆点的标签并排显示，点击标签只看该分类。点击 `＋` 创建分类，空白或同名名称会提示错误。
- 右键点击分类标签可重命名、删除，或选用红、橙、黄、绿、蓝、紫、粉、灰八种颜色。名称和颜色修改会保存，重启后保留。
- 右键点击卡片 → “固定” → 选择分类。同一项目可以固定到多个分类；再次选择已勾选分类可解除该分类中的固定，不影响其他分类或原内容。“创建粘贴板…”会同时创建分类并固定当前项目。
- 删除分类只解除该分类中的固定，不删除剪贴板内容。卡片的“删除”才会删除该项目；“重命名”仅修改显示名称，不改变复制的正文。
- 收藏及已固定项目不会被“清除未收藏”或 300 条普通历史的保留上限清除。搜索会在当前分类中同时匹配正文和项目名称。

“清除未收藏”需要确认；有待清理内容时，会先在历史文件旁创建唯一命名的 `clips.json.pre-clear-UUID.backup` 本地备份，再执行清理。备份失败会取消清理并提示错误；没有待清理内容时不会创建备份。

旧版分类和已有归类会自动迁移为稳定 ID，“未分类”不会生成标签。首次迁移前会在原历史文件旁保存字节一致的 `clips.json.pre-categories-v2.backup`；已有同名备份时另建带唯一标识的备份。分类、颜色、名称和固定关系均保存到本机历史文件，采用原子写入；读取失败时停止保存以保护原文件，写入失败时显示错误，不会显示尚未保存的修改。

## 唤出快捷键

设置采用 560 × 400 点的紧凑窗口，顶部切换“通用 / 键盘快捷键”。正文 13 点、说明 12 点，移除宽侧栏及帮助中心，不改变已有偏好值。

设置 → 通用 → “显示在菜单栏上”会立即显示或隐藏顶部图标，重启后保留选择。隐藏菜单栏图标不会停用全局快捷键，也可从应用程序文件夹重新打开面板，再通过右侧更多进入设置。

设置 → 键盘快捷键 → 点击快捷键框 → 按包含 ⌘、⌥ 或 ⌃ 的组合键。按 Esc、关闭设置窗口或切换应用可结束录制并恢复原快捷键。

全局唤出改为系统热键注册，不依赖辅助功能或输入监控权限。保存新键前检查系统注册结果；若被 Paste 等软件占用，会显示冲突提示且不会覆盖原设置。底部面板不会拦截外部鼠标点击。

双击直接粘贴需要 macOS 辅助功能权限。首次使用时 Paste Pro 只请求一次，不会在每次操作时重复叠加系统弹窗和应用提示。0.3.15 是从旧临时签名切换到固定 Apple 签名的过渡版本，安装后需要最后授权一次并重新打开 Paste Pro；此后使用同一签名身份的更新会继承该授权。

## 验证与当前边界

```zsh
./scripts/test-shortcuts.sh
zsh ./scripts/test-store.sh
zsh ./scripts/test-menu-bar.sh
zsh ./scripts/test-horizontal-wheel.sh
zsh ./scripts/test-card-interactions.sh
```

测试覆盖系统热键注册、冲突、失败保留旧键、录制暂停恢复、长按去重及进程内事件分发，不会读取用户剪贴板或更改生产快捷键。

分类数据层测试覆盖旧数据迁移及备份、重名校验、多分类固定、改名和颜色重启保留、删除分类不删内容、收藏/固定保护、普通历史上限、按 ID 更新，以及损坏文件保护和原子创建失败回滚。测试使用独立临时文件，不访问实际剪贴板或个人历史。

已检查外部点击收起、菜单复制并收起以及其他应用手动粘贴。真实键盘跨应用唤出仍需在目标机器确认。设置页中的开机启动、自动回填、音效等历史选项尚未作为完整可用功能验收。

## iCloud 收藏与设置

Paste Pro 使用 iCloud Documents 文件同步，不使用 CloudKit 数据库。普通剪贴板历史仍只保存在本机；收藏、固定项目和分类保存到 `Documents/PastePro/favorites.json`，设置保存到 `Documents/PastePro/settings.json`。iCloud 未登录、网络不可用或应用缺少权限时，软件继续使用本机数据，不会删除本机历史。

开发者后台需要为 `cn.zxm.lobsterclipboard` 启用 **iCloud Documents**，并关联容器 `iCloud.cn.zxm.lobsterclipboard`。使用包含该权限的 macOS 描述文件构建：

```zsh
PASTE_PRO_PROVISIONING_PROFILE="/path/PastePro.provisionprofile" \
PASTE_PRO_SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" \
./scripts/build.sh
```

向 GitHub 公开分发的正式安装包仍应改用 `Developer ID Application` 签名、公证，并可以另外设置 `PASTE_PRO_INSTALLER_IDENTITY="Developer ID Installer: ..."`。构建脚本会优先选择 Developer ID，否则使用本机固定的 Apple Development 身份；找不到稳定身份时会停止构建，只有明确设置 `PASTE_PRO_ALLOW_ADHOC=1` 才允许生成会导致授权失效的临时签名包。提供 iCloud 描述文件时，脚本会提取实际 entitlements，校验 Bundle ID、`CloudDocuments` 和 iCloud 容器，并将描述文件嵌入应用；未提供描述文件时 iCloud 不会启用。

```zsh
zsh ./scripts/test-icloud-documents.sh
```

## 隐私

历史文本、图片和文件路径保存在本机 `~/Library/Application Support/LobsterClipboard/clips.json`；未收藏、未固定的普通历史不进入 iCloud。启用 iCloud 后，只同步收藏、固定项目、分类与设置。请留意复制密码等敏感内容会进入本机历史，收藏后则会进入个人 iCloud。

仓库不包含个人剪贴板历史、桌面截图、本地 QA 材料、日志或旧安装包备份。

## 图标

图标为重新设计的蓝色剪贴板，源文件为 `Resources/AppIcon.png`。圆角图标主体位于画布中央，外围有透明留白；打包时转换为 macOS 所需的多尺寸 `.icns`，用于应用程序、Dock 和关于窗口；菜单栏也使用同一图标的 18 点版本。
