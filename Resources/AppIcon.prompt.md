# 应用图标生成说明

工具：内置 image_gen；全新生成，无第三方图标素材或用户剪贴板截图作为输入。

用途：龙虾剪贴板应用程序图标，包含 Dock、Finder 与关于窗口。源文件 `AppIcon.png`；`scripts/build-icon.sh` 只进行标准尺寸缩放与 ICNS 封装，保留透明通道。

## 最终提示词

```text
Use case: logo-brand.
Asset type: production macOS application icon for the user's own clipboard manager named 龙虾剪贴板 (Lobster Clipboard).
Primary request: a single original, beautiful, very readable app icon combining a stylized lobster and a clipboard. A confident simple lobster silhouette with two recognizable claws, integrated with a clean clipboard/paper shape, forming one cohesive emblem. Strong silhouette, balanced negative space, polished friendly native-Mac feel; subtle dimensional material highlights, not a mascot scene. Let the natural lobster appearance inform the color treatment.
Composition: square 1024 x 1024 canvas. Center one rounded-square app tile occupying about 88% of the canvas, consistent inset all sides, softly rounded corners. The emblem fills the tile comfortably and remains legible at small Dock size. Genuine transparent alpha OUTSIDE the rounded square tile; no white canvas, no checkerboard pattern baked in.
Constraints: exactly one finished icon, no contact sheet, no wordmark, no letters, no text, no watermark, no screenshot, no device mockup, no surrounding objects. Original identity; do not reproduce Paste's P logo or any existing brand.
```
