import SwiftUI
import CodaCore

/// tvOS 原生入口：使用 Coda 核心（播放队列、音频引擎、百度网盘直链、歌词与封面匹配），
/// 界面为适配 Apple TV 遥控器的 Coda 原生 tvOS 主题（音乐库 → 正在播放 → 设置/百度网盘）。
@main
struct CodaTVNativeApp: App {
    init() {
        // 原版 Coda 的首启引导针对 iOS 插件体系；tvOS 版跳过，避免残留引导状态。
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "onboarding.completed")
        defaults.set(5, forKey: "disclaimer.acceptedVersion")
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
        }
    }
}
