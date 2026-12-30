import SwiftUI
import CodaCore

/// tvOS 崩溃日志捕获：把 NSException /  fatal signal 写到缓存，
/// 下次启动时直接显示在屏幕上，方便定位真机覆盖安装后的闪退根因。
private let kTVCrashPathURL: URL = {
    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    return dir.appendingPathComponent("codatv_last_crash.txt")
}()
private let kTVCrashPath: String = kTVCrashPathURL.path

/// C 函数指针回调不能捕获上下文，因此用全局函数写崩溃日志
private func tvHandleUncaughtException(_ exception: NSException) {
    let text = """
    NSException: \(exception.name.rawValue)
    Reason: \(exception.reason ?? "(none)")
    Stack:
    \(exception.callStackSymbols.joined(separator: "\n"))
    """
    try? text.write(toFile: kTVCrashPath, atomically: true, encoding: .utf8)
}

private enum TVCrashReport {
    static let path: URL = kTVCrashPathURL

    static func install() {
        NSSetUncaughtExceptionHandler(tvHandleUncaughtException)
        for sig in [SIGABRT, SIGSEGV, SIGILL, SIGBUS, SIGTRAP] {
            signal(sig, { s in
                let fd = open(kTVCrashPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
                if fd >= 0 {
                    let header = "Signal: \(s)\nBacktrace:\n"
                    _ = header.withCString { Darwin.write(fd, $0, strlen($0)) }
                    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 48)
                    let count = backtrace(&frames, 48)
                    backtrace_symbols_fd(&frames, Int32(count), fd)
                    close(fd)
                }
                signal(s, SIG_DFL)
                raise(s)
            })
        }
    }

    private static func write(_ text: String) {
        try? text.write(to: path, atomically: true, encoding: .utf8)
    }

    static func consume() -> String? {
        guard let text = try? String(contentsOf: path, encoding: .utf8), !text.isEmpty else { return nil }
        try? FileManager.default.removeItem(at: path)
        return text
    }
}

/// tvOS 原生壳：直接启动 Coda 原版主界面（IOSMainWindow），不重做 UI
@main
struct CodaTVNativeApp: App {
    @State private var crashText: String?

    init() {
        // 首启标志在 App 启动最早期强制写入，避免旧版本残留状态触发 iOS 插件引导弹窗
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "onboarding.completed")
        defaults.set(5, forKey: "disclaimer.acceptedVersion")
        TVCrashReport.install()
        crashText = TVCrashReport.consume()
    }

    var body: some Scene {
        WindowGroup {
            if let crashText {
                TVCrashReportView(text: crashText, onDismiss: { self.crashText = nil })
            } else {
                IOSMainWindow()
            }
        }
    }
}

private struct TVCrashReportView: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("上次启动异常信息").font(.title2.weight(.bold))
            Text("请把以下内容截图发给开发者，便于定位闪退原因：")
                .font(.footnote).foregroundStyle(.secondary)
            ScrollView {
                Text(text)
                    .font(.system(size: 15, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("继续进入应用", action: onDismiss)
                .buttonStyle(.plain)
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(Color.white, in: Capsule())
                .foregroundStyle(.black)
        }
        .padding(40)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
    }
}
