import SwiftUI
import CodaCore

/// tvOS 原生壳：直接启动 Coda 原版主界面（IOSMainWindow），不重做 UI
@main
struct CodaTVNativeApp: App {
    var body: some Scene {
        WindowGroup {
            IOSMainWindow()
        }
    }
}
