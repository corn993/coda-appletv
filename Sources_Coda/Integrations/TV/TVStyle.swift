#if os(tvOS)
import SwiftUI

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

/// 正在播放页的全屏流体背景（对照原版 Coda NowPlayingFluidBackground）：
/// 封面大幅模糊 + 提饱和，叠加自上而下的暗色渐变，保证白字可读。
struct TVFluidBackdrop: View {
    let artworkURL: String?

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
                                .saturation(1.55)
                                .brightness(-0.04)
                                .scaleEffect(1.6)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.36), location: 0.0),
                        .init(color: Color.black.opacity(0.18), location: 0.40),
                        .init(color: Color.black.opacity(0.46), location: 0.78),
                        .init(color: Color.black.opacity(0.74), location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .clipped()
            .ignoresSafeArea()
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
