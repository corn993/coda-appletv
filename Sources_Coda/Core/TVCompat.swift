#if os(tvOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - UIKit 颜色与控件兼容

extension UIColor {
    static let systemBackground = UIColor(red: 0.045, green: 0.045, blue: 0.055, alpha: 1)
    static let secondarySystemBackground = UIColor(red: 0.110, green: 0.110, blue: 0.120, alpha: 1)
    static let systemUltraThinMaterialDark = UIColor(red: 0.080, green: 0.080, blue: 0.090, alpha: 0.70)
    static let systemUltraThinMaterialLight = UIColor(red: 0.950, green: 0.950, blue: 0.970, alpha: 0.25)
}

extension UIBlurEffect.Style {
    static let systemUltraThinMaterialDark: UIBlurEffect.Style = .dark
    static let systemUltraThinMaterialLight: UIBlurEffect.Style = .regular
}

extension UISearchBar {
    /// tvOS 的 UISearchBar 不暴露 searchTextField，递归取出内部输入框
    var searchTextField: UITextField {
        func dig(_ view: UIView) -> UITextField? {
            if let tf = view as? UITextField { return tf }
            for sub in view.subviews { if let tf = dig(sub) { return tf } }
            return nil
        }
        if let found = dig(self) { return found }
        let fallback = UITextField(frame: .zero)
        fallback.isHidden = true
        addSubview(fallback)
        return fallback
    }
}

/// tvOS 无触感引擎，提供无操作占位
enum TVFeedbackStyle {
    case light, medium, heavy, rigid, soft, success, warning, error
}
final class UIImpactFeedbackGenerator {
    init(style: TVFeedbackStyle = .light) {}
    func prepare() {}
    func impactOccurred() {}
    func impactOccurred(intensity: CGFloat) {}
}

final class UISelectionFeedbackGenerator {
    init() {}
    func prepare() {}
    func selectionChanged() {}
}

// MARK: - SwiftUI 在 tvOS 上缺失的类型与修饰符

enum TVNavTitleDisplayMode { case automatic, inline, large }
struct TVTextSelection { static let enabled = TVTextSelection() }
enum TVBatteryState { case unknown, unplugged, charging, full }

extension Set where Element == Edge {
    static let all: Set<Edge> = [.top, .leading, .bottom, .trailing]
}

enum TVPopoverAttachment {
    case rect(Anchor<CGRect>.Source)
    case point(Anchor<CGPoint>.Source)
    static let bounds: TVPopoverAttachment = .rect(.bounds)
}

struct ContextMenu<Content: View>: View {
    init(@ViewBuilder content: () -> Content) {}
    var body: some View { EmptyView() }
}

/// 递归 Body 满足 Gesture 协议，作为 tvOS 触摸手势的空实现基础
struct TVNoopGesture: Gesture {
    typealias Value = CGPoint
    typealias Body = TVNoopGesture
    var body: TVNoopGesture { self }
}

struct TVNoopGestureOf<T>: Gesture {
    typealias Value = T
    typealias Body = TVNoopGestureOf<T>
    var body: TVNoopGestureOf<T> { self }
}

extension View {
    func navigationBarTitleDisplayMode(_ mode: TVNavTitleDisplayMode) -> some View { self }
    func textSelection(_ selection: TVTextSelection) -> some View { self }
    func listRowSeparator<S: ShapeStyle>(_ visibility: Visibility, edges: Set<Edge> = .all) -> some View { self }
    func onHover(perform action: @escaping (Bool) -> Void) -> some View { self }
    func scrollContentBackground(_ visibility: Visibility) -> some View { self }
    func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { self }
    func statusBarHidden(_ hidden: Bool) -> some View { self }
    func statusBarHidden() -> some View { self }
    func contextMenu<Menu: View>(_ menu: ContextMenu<Menu>?) -> some View { self }
    func popover<Content: View>(isPresented: Binding<Bool>,
                                attachmentAnchor: TVPopoverAttachment = .bounds,
                                arrowEdge: Edge? = nil,
                                @ViewBuilder content: @escaping () -> Content) -> some View { self }
    func tabViewBottomAccessory<Content: View>(isEnabled: Bool = true,
                                               @ViewBuilder content: () -> Content) -> some View { self }
}

/// tvOS 没有触摸拖拽/点按手势，提供等价签名以保证布局与 gesture 链编译
struct DragGesture: Gesture {
    struct Value: Equatable {
        var location: CGPoint = .zero
        var startLocation: CGPoint = .zero
        var translation: CGSize = .zero
        var predictedEndTranslation: CGSize = .zero
        var velocity: CGSize = .zero
    }
    typealias Body = TVNoopGestureOf<Value>
    var body: TVNoopGestureOf<Value> { TVNoopGestureOf() }
    init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {}
}

struct SpatialTapGesture: Gesture {
    struct Value: Equatable { var location: CGPoint = .zero }
    typealias Body = TVNoopGestureOf<Value>
    var body: TVNoopGestureOf<Value> { TVNoopGestureOf() }
    init(count: Int = 1, coordinateSpace: CoordinateSpace = .local) {}
}

/// tvOS 用遥控器方向键驱动的 Slider 替代（Slider 在 tvOS 不受支持）
struct Slider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var onEditingChanged: (Bool) -> Void
    @Environment(\.isFocused) private var focused

    init(value: Binding<Double>, in range: ClosedRange<Double> = 0...1,
         step: Double? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self._value = value
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    private var fraction: Double {
        guard range.upperBound > range.lowerBound else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: focused ? 10 : 7)
                Capsule().fill(Theme.accent)
                    .frame(width: max(7, geo.size.width * fraction), height: focused ? 10 : 7)
                Circle().fill(Color.white)
                    .frame(width: focused ? 20 : 11, height: focused ? 20 : 11)
                    .offset(x: max(0, geo.size.width * fraction - (focused ? 10 : 5)))
            }
            .frame(height: 36, alignment: .center)
        }
        .frame(height: 36)
        .focusable()
        .onMoveCommand { dir in
            guard dir == .left || dir == .right else { return }
            let delta = step ?? (range.upperBound - range.lowerBound) / 100
            value = min(range.upperBound, max(range.lowerBound, value + (dir == .right ? delta : -delta)))
            onEditingChanged(true)
            onEditingChanged(false)
        }
    }
}

// MARK: - 分享 / 导出（tvOS 无 UIActivityViewController / ShareLink / FileDocument）

struct SharePreview: View {
    init(_ title: String, image: SwiftUI.Image? = nil) {}
    var body: some View { EmptyView() }
}

struct ShareLink<Label: View>: View {
    private let label: Label
    init<Item>(item: Item, subject: Text? = nil, message: Text? = nil,
               preview: SharePreview? = nil, @ViewBuilder label: () -> Label) {
        self.label = label()
    }
    init<Item>(item: Item, @ViewBuilder label: () -> Label) {
        self.label = label()
    }
    var body: some View { label }
}

protocol FileDocument {
    associatedtype ReadConfiguration
    associatedtype WriteConfiguration
    static var readableContentTypes: [UTType] { get }
    static var writableContentTypes: [UTType] { get }
    init(configuration: ReadConfiguration) throws
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper
}

extension FileDocument {
    static var writableContentTypes: [UTType] { readableContentTypes }
}

struct ReadConfiguration { let file: FileWrapper }
struct WriteConfiguration { let contentType: UTType }

extension View {
    func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?,
                                       contentType: UTType, defaultFilename: String? = nil,
                                       onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
        self
    }
}

// MARK: - 插件 / CarPlay 占位（tvOS 不提供 WebKit / CarPlay）

struct PluginsSettingsLink: View { var body: some View { EmptyView() } }

struct PluginInterfaceHost: ViewModifier {
    func body(content: Content) -> some View { content }
}

typealias CarPlayRadarPlaylist = RadarPlaylist

/// tvOS 无键盘通知，提供等价占位
extension UIResponder {
    static let keyboardWillChangeFrameNotification = Notification.Name("UIKeyboardWillChangeFrameNotification")
    static let keyboardWillHideNotification = Notification.Name("UIKeyboardWillHideNotification")
    static let keyboardFrameEndUserInfoKey = "UIKeyboardFrameEndUserInfoKey"
    static let keyboardAnimationDurationUserInfoKey = "UIKeyboardAnimationDurationUserInfoKey"
}

extension UIDevice {
    var isBatteryMonitoringEnabled: Bool { get { false } set {} }
    var batteryLevel: Float { -1 }
    var batteryState: TVBatteryState { .unknown }
}

let AVAudioSessionInterruptionReasonKey = "AVAudioSessionInterruptionReasonKey"

/// tvOS 无 WebKit，插件网页不可用时用安全空实现替代 fatalError
final class TVNoopPluginPage: PluginPage, @unchecked Sendable {
    func load() async throws {}
    func evaluate(_ script: String, arguments: [String: JSONValue]) async throws -> JSONValue { .null }
    func runPackageScript(_ source: String) async throws {}
    func cookies() async -> [[String: String]] { [] }
    func show(title: String?) throws {}
    func hide() {}
    func close() {}
}

@MainActor
final class PluginInterface: ObservableObject, PluginInterfaceServices {
    static let shared = PluginInterface()
    func install() { PluginServices.interface = self }
    func openWebSession(_ request: PluginWebSessionRequest, plugin: PluginManifest) async throws -> PluginWebSessionResult {
        throw NSError(domain: "CodaTV", code: -1, userInfo: [NSLocalizedDescriptionKey: "插件网页登录在 tvOS 上不可用"])
    }
    func openPage(_ request: PluginPageRequest, plugin: PluginManifest) -> any PluginPage {
        TVNoopPluginPage()
    }
    func openExternal(_ url: URL) {}
    func toast(_ text: String, plugin: PluginManifest) {}
    func pickFile(types: [String], plugin: PluginManifest) async throws -> URL? { nil }
}
#endif
