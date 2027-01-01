#if os(tvOS)
import SwiftUI

/// 首页顶部的「听歌模式」卡片排，对照原版 Coda 的 ListeningModeCard：
/// 方形连续圆角色块 + 居中大图标 + 左下角名称，底部带暗色渐变保证文字可读；
/// 遥控器聚焦时放大并加白色描边（复用 TVCardButtonStyle）。
struct TVHomeModeCard: View {
    let title: String
    let caption: String
    let systemImage: String
    let colors: [Color]
    let action: () -> Void

    static let side: CGFloat = 218
    static let corner: CGFloat = 24

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)

                // 底部暗边：原版卡片下缘的柔和阴影，保证左下角白色标题可读
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.36)],
                    startPoint: .center, endPoint: .bottom
                )

                Image(systemName: systemImage)
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(caption)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                .padding(.leading, 22)
                .padding(.bottom, 18)
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
        }
        .buttonStyle(TVCardButtonStyle(cornerRadius: Self.corner))
        .tvCustomFocus()
    }
}

/// 音频文件后缀判断（与正在播放页的音质徽章保持一致）。
enum TVAudioQuality {
    static let losslessExtensions: Set<String> = [
        "flac", "wav", "ape", "alac", "aiff", "aif", "dsf", "dff"
    ]

    static func isLossless(path: String) -> Bool {
        losslessExtensions.contains((path as NSString).pathExtension.lowercased())
    }
}
#endif
