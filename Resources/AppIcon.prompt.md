# Paste Pro 图标设计

用户要求重新设计图标，参考所附访达 Dock 截图的清爽、立体、友好的比例与风格，并结合现代 macOS/iOS 视觉语言。图标是原创蓝色圆角底板、白色剪贴板与浅橙色折角；透明外圈用于缩小 Dock 中的视觉占比。没有复用或复制访达图形。

生成方式：内置 imagegen，`logo-brand` 用例。源文件 `AppIcon.png` 为 1254 × 1254 RGBA PNG，透明度大于 10% 的主体约为 931 × 917 像素，水平居中，四周留白约 13%。旧版用户图标的本地备份位于忽略的 `build/.previous-icon.*` 中。

最终提示词：Create one original production macOS Dock icon for Paste Pro. Use the supplied Finder screenshot only as a reference for clean friendly proportions, rounded-square geometry, subtle depth, and crisp silhouette; do not copy Finder artwork. A centered clipboard and second sheet on a cyan-to-sky-blue rounded squircle, warm white paper and small coral folded-corner accent, translucent highlights, transparent margin around the tile, no lettering or watermark.

`scripts/build-icon.sh` 仅把源 PNG 缩放并封装为 macOS 多尺寸 ICNS，保留透明通道。用途：应用程序、Finder、Dock、关于窗口及菜单栏。菜单栏使用该图标的 18 点版本。
