# MelismaKit（CodaTVNative 内置版）

- 上游仓库：https://github.com/kmgcc/MelismaKit
- 上游许可证：GNU Affero General Public License v3.0 only（见 `LICENSE`、`NOTICE`）
- 本目录是从上游 1.x 源码裁剪并修改的副本，只保留歌词相关模块：
  `MelismaModel`、`MelismaTTML`、`MelismaFormats`、`MelismaKit`（含 `Shaders/LyricsMetal.metal`）。
  未包含 `MelismaBackground`、`MelismaControls`、`MelismaStage`、示例与测试工程。

## 相对上游的修改（tvOS 移植）

1. `Package.swift`：只保留上述 4 个 target 与 3 个 product；平台列表增加 `.tvOS(.v26)`。
2. `MelismaKit/Platform.swift`：`#elseif os(iOS)` 扩展为 `#elseif os(iOS) || os(tvOS)`，tvOS 复用 UIKit 类型。
3. `MelismaKit/Configuration/LyricsConfiguration.swift`、`MelismaKit/Layout/TextLayout.swift`：
   UIKit 分支加入 tvOS，使 tvOS 与 iOS 使用相同的字体、字重解析与默认排版参数。
4. `MelismaKit/SwiftUI/LyricsPlayer.swift`：`LyricsPlayerRepresentable` 的 `UIViewRepresentable` 分支加入 tvOS。
5. `MelismaKit/View/LyricsView.swift`：
   - tvOS 走 UIKit 生命周期（`layoutSubviews` / `didMoveToWindow` / 前后台切换 / `CADisplayLink` 唤醒），
     图层类为 `CAMetalLayer`，与 iOS 共用 Metal 渲染管线；
   - tvOS 不安装触摸手势、滚动容器、长按/右键菜单、悬停手势与触感反馈（这些 API 在 tvOS 不可用或遥控器不适用）；
     `point(inside:)` 返回 `false`，使歌词画布不参与遥控器焦点，焦点仍由宿主 SwiftUI 页面独占；
   - tvOS 不监听低电量模式（`isLowPowerModeEnabled` 在 tvOS 不可用），`systemLowPowerMode` 恒为 `false`；
   - 其余文件未改动，逐字扫亮、长音强调上浮/辉光、对唱分列、译文/音译/Ruby、间奏三点、非焦点行景深模糊等
     渲染与动画逻辑与上游完全一致。

## 说明

- 着色器优先从 `Bundle.module` 读取预编译的 `default.metallib`，找不到时回退到运行时读取
  `Shaders/LyricsMetal.metal` 源码编译（`MTLDevice.makeLibrary(source:options:)`），两种方式在 tvOS 上都可以工作。
- 若上游更新，重新同步时请保留以上 tvOS 改动。
