#if os(tvOS)
import SwiftUI
import UIKit

/// tvOS 端统一的视觉常量：沿用原版 Coda 的深色底 + 强调红，配合 tvOS 的玻璃/焦点高亮。
enum TVStyle {
    static let accent = Theme.accent
    static let background = Color(red: 0.043, green: 0.043, blue: 0.055)
    static let card = Color.white.opacity(0.07)
    static let cardStrong = Color.white.opacity(0.12)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.42)
    static let pagePadding: CGFloat = 72
}

// MARK: - 背景与封面

/// 正在播放 / 设置页的整屏背景：深色底 + 当前封面的大半径模糊取色。
struct TVAmbientBackdrop: View {
    let artworkURL: String?
    var intensity: Double = 0.62

    var body: some View {
        // 封面模糊层用 overlay 叠加并裁剪：只绘制、不参与尺寸计算，避免图片撑大宿主布局。
        TVStyle.background
            .overlay {
                if let artworkURL, let url = URL(string: artworkURL) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .blur(radius: 90)
                                .scaleEffect(1.45)
                                .opacity(intensity)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .overlay {
                LinearGradient(
                    colors: [Color.black.opacity(0.28), Color.black.opacity(0.10), Color.black.opacity(0.62)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .clipped()
            .ignoresSafeArea()
    }
}

/// 封面：加载成功显示图片，失败/加载中显示优雅的渐变占位。
struct TVArtwork: View {
    let urlString: String?
    var cornerRadius: CGFloat = 16
    var symbolSize: CGFloat = 40

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.22, green: 0.22, blue: 0.27), Color(red: 0.11, green: 0.11, blue: 0.15)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        Color.clear
                    default:
                        Color.clear
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// 从封面图片提取主题色（主色/辅色）的加载器：内存缓存 + 并发去重，底层复用原版 `ArtworkPalette`
/// （小位图 + 饱和度加权平均取色）。
@MainActor
final class TVPaletteLoader {
    static let shared = TVPaletteLoader()
    private var cache: [String: ArtworkColors] = [:]
    private var inflight: [String: Task<ArtworkColors?, Never>] = [:]

    func colors(for urlString: String?) async -> ArtworkColors? {
        guard let urlString, !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        if let cached = cache[urlString] { return cached }
        if let running = inflight[urlString] { return await running.value }
        let task = Task<ArtworkColors?, Never> {
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let image = UIImage(data: data) else { return nil }
            let extracted = ArtworkPalette.extract(from: image, cacheKey: urlString)
            return extracted
        }
        inflight[urlString] = task
        let result = await task.value
        inflight[urlString] = nil
        if let result { cache[urlString] = result }
        return result
    }
}

/// 正在播放页的全屏沉浸式背景（对照原版 Coda NowPlayingFluidBackground）：
/// 从封面提取主题色（`ArtworkPalette`），用多团随时间缓慢漂移的径向色斑生成流动背景，
/// 再叠一层封面模糊与暗角，保证白字可读。
struct TVFluidBackdrop: View {
    let artworkURL: String?

    @State private var colors: ArtworkColors = .fallback
    @State private var hasColors = false

    var body: some View {
        TVStyle.background
            .overlay {
                if let artworkURL, let url = URL(string: artworkURL) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .blur(radius: 72)
                                .saturation(1.4)
                                .brightness(-0.10)
                                .scaleEffect(1.6)
                                .opacity(0.50)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .overlay {
                if hasColors {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            let h = max(geo.size.height, 1)
                            ZStack {
                                blob(colors.primary.opacity(0.80), radius: w * 0.58,
                                     x: w * (0.30 + 0.14 * sin(t * 0.23)), y: h * (0.34 + 0.12 * cos(t * 0.19)))
                                blob(colors.secondary.opacity(0.85), radius: w * 0.66,
                                     x: w * (0.72 + 0.12 * cos(t * 0.17)), y: h * (0.68 + 0.14 * sin(t * 0.21)))
                                blob(colors.primary.opacity(0.50), radius: w * 0.44,
                                     x: w * (0.55 + 0.20 * sin(t * 0.13 + 1.3)), y: h * (0.46 + 0.18 * cos(t * 0.27 + 0.6)))
                            }
                            .blur(radius: 80)
                        }
                    }
                    .opacity(0.90)
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.36), location: 0.0),
                        .init(color: Color.black.opacity(0.16), location: 0.40),
                        .init(color: Color.black.opacity(0.44), location: 0.78),
                        .init(color: Color.black.opacity(0.72), location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .clipped()
            .ignoresSafeArea()
            .task(id: artworkURL) {
                let loaded = await TVPaletteLoader.shared.colors(for: artworkURL)
                if let loaded {
                    colors = loaded
                    hasColors = true
                } else {
                    hasColors = false
                }
            }
    }

    private func blob(_ color: Color, radius: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
            .frame(width: radius * 2, height: radius * 2)
            .position(x: x, y: y)
    }
}

/// 封面：网盘缩略图优先，没有缩略图时通过 TVArtworkResolver 走多源封面 API 解析，失败显示渐变占位。
struct TVCoverView: View {
    let title: String
    let artist: String
    var thumbnail: String? = nil
    var cornerRadius: CGFloat = 16
    var symbolSize: CGFloat = 40

    @State private var resolved: String?

    private var direct: String? {
        if let thumbnail, !thumbnail.isEmpty { return thumbnail }
        return nil
    }

    var body: some View {
        TVArtwork(urlString: direct ?? resolved, cornerRadius: cornerRadius, symbolSize: symbolSize)
            .task(id: "\(title)|\(artist)|\(thumbnail ?? "")") {
                if direct != nil { resolved = nil; return }
                if let cached = TVArtworkResolver.shared.cachedURL(title: title, artist: artist) {
                    resolved = cached.absoluteString
                    return
                }
                let url = await TVArtworkResolver.shared.resolvedURL(title: title, artist: artist, thumbnail: nil)
                resolved = url?.absoluteString
            }
    }
}

// MARK: - 焦点按钮样式

/// 卡片：封面卡片 / 大图块。聚焦时放大并加白色描边。
struct TVCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 20
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, cornerRadius: cornerRadius)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .scaleEffect(isFocused ? 1.08 : (configuration.isPressed ? 0.97 : 1.0))
                .shadow(color: .black.opacity(isFocused ? 0.55 : 0.0), radius: 30, y: 14)
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius + 4, style: .continuous)
                        .strokeBorder(Color.white.opacity(isFocused ? 0.95 : 0), lineWidth: 4)
                        .padding(-6)
                }
                .animation(.easeOut(duration: 0.16), value: isFocused)
        }
    }
}

/// 列表行：聚焦时浅色高亮并略微放大。
struct TVRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(isFocused ? 0.18 : 0.045))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(isFocused ? 0.55 : 0), lineWidth: 2)
                }
                .scaleEffect(isFocused ? 1.015 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

/// 胶囊按钮：聚焦时白底黑字。
struct TVPillButtonStyle: ButtonStyle {
    var prominent: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, prominent: prominent)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .font(.system(size: 24, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 26)
                .padding(.vertical, 13)
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background(
                    Capsule(style: .continuous)
                        .fill(isFocused ? Color.white : (prominent ? TVStyle.accent : Color.white.opacity(0.14)))
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(isFocused ? 0 : 0.16), lineWidth: 1)
                }
                .scaleEffect(isFocused ? 1.06 : (configuration.isPressed ? 0.97 : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

/// 圆形图标按钮（播放控制）。聚焦时变为白底黑图标并放大。
struct TVCircleButtonStyle: ButtonStyle {
    var diameter: CGFloat = 76
    var iconSize: CGFloat = 30
    var activeTint: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, diameter: diameter, iconSize: iconSize, activeTint: activeTint)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        let diameter: CGFloat
        let iconSize: CGFloat
        let activeTint: Color?
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .font(.system(size: iconSize, weight: .semibold))
                .frame(width: diameter, height: diameter)
                .foregroundStyle(isFocused ? Color.black : (activeTint ?? Color.white))
                .background(
                    Circle().fill(isFocused ? Color.white : Color.white.opacity(activeTint == nil ? 0.12 : 0.16))
                )
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(isFocused ? 0 : 0.22), lineWidth: 1.5)
                }
                .scaleEffect(isFocused ? 1.12 : (configuration.isPressed ? 0.94 : 1.0))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 16, y: 8)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

/// 播放控制图标键（对照原版 Coda 播放页）：默认纯白图标；启用状态（随机/循环）为半透明白底；
/// 聚焦时变为白底黑图标的圆角块并放大。
struct TVTransportButtonStyle: ButtonStyle {
    var size: CGFloat = 36
    var width: CGFloat = 96
    var height: CGFloat = 88
    var active: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, size: size, width: width, height: height, active: active)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        let size: CGFloat
        let width: CGFloat
        let height: CGFloat
        let active: Bool
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .font(.system(size: size, weight: .semibold))
                .frame(width: width, height: height)
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isFocused ? Color.white : (active ? Color.white.opacity(0.16) : Color.clear))
                )
                .scaleEffect(isFocused ? 1.06 : (configuration.isPressed ? 0.94 : 1.0))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 18, y: 8)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

extension View {
    /// 关闭 tvOS 默认的聚焦抬升/发光效果，使用我们自己的焦点样式。
    func tvCustomFocus() -> some View {
        focusEffectDisabled()
    }
}
#endif
