#if os(tvOS)
import SwiftUI

/// 底部迷你播放条（对照原版 Coda 的胶囊播放条 AdaptiveCapsulePlayerBar）：
/// 毛玻璃胶囊 + 封面/标题/歌手（点按进入正在播放）+ 随机/上一首/播放暂停/下一首/循环 + 底部极细进度条。
struct TVMiniPlayerBar: View {
    @ObservedObject var player: PlayerService
    /// 进度来自独立的 PlaybackClock 高频发布，单独观察才能让底部进度条随时间推进
    @ObservedObject private var clock: PlaybackClock
    let onOpenPlayer: () -> Void

    @State private var resolvedCover: String?

    init(player: PlayerService, onOpenPlayer: @escaping () -> Void) {
        self._player = ObservedObject(wrappedValue: player)
        self._clock = ObservedObject(wrappedValue: player.clock)
        self.onOpenPlayer = onOpenPlayer
    }

    private var track: Track? { player.currentTrack }

    private var displayCover: String? {
        resolvedCover ?? track?.album.picUrl
    }

    private var fraction: Double {
        guard player.duration > 1 else { return 0 }
        return min(1, max(0, clock.progress / player.duration))
    }

    /// 与原版一致：歌手 — 专辑（缺失时退化为单一字段）
    private var subtitle: String {
        guard let track else { return "Coda TV" }
        let artist = track.artistNames.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = track.album.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty, !album.isEmpty { return "\(artist) — \(album)" }
        if !artist.isEmpty { return artist }
        return album.isEmpty ? "Coda TV" : album
    }

    var body: some View {
        HStack(spacing: 10) {
            // 左侧：封面 + 曲目信息，点按打开正在播放页
            Button {
                onOpenPlayer()
            } label: {
                HStack(spacing: 14) {
                    TVArtwork(urlString: displayCover, cornerRadius: 12, symbolSize: 22)
                        .frame(width: 54, height: 54)
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.28), radius: 6, y: 3)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track?.name ?? "未在播放")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.60))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 24)
                }
                .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            }
            .buttonStyle(TVMiniInfoButtonStyle())
            .tvCustomFocus()

            // 右侧：与正在播放页一致的五键控制（纯图标，启用/聚焦时白底黑图标）
            HStack(spacing: 2) {
                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                }
                .buttonStyle(TVMiniTransportButtonStyle(size: 19, width: 52, height: 52, active: player.shuffleEnabled))
                .tvCustomFocus()

                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                }
                .buttonStyle(TVMiniTransportButtonStyle(size: 23, width: 54, height: 54))
                .tvCustomFocus()

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .offset(x: player.isPlaying ? 0 : 2)
                }
                .buttonStyle(TVMiniTransportButtonStyle(size: 27, width: 62, height: 58))
                .tvCustomFocus()

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .buttonStyle(TVMiniTransportButtonStyle(size: 23, width: 54, height: 54))
                .tvCustomFocus()

                Button {
                    player.cycleRepeatMode()
                } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                }
                .buttonStyle(TVMiniTransportButtonStyle(size: 19, width: 52, height: 52, active: player.repeatMode != .off))
                .tvCustomFocus()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 16)
        .frame(height: 86)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Capsule(style: .continuous).fill(Color.black.opacity(0.30)))
                .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.38), radius: 26, y: 12)
        }
        .overlay(alignment: .bottom) { scrubber }
        .clipShape(Capsule(style: .continuous))
        .task(id: track?.id) { await resolveCover() }
    }

    /// 封面解析与正在播放页一致：网盘缩略图优先，其次多源封面 API
    private func resolveCover() async {
        guard let track else {
            resolvedCover = nil
            return
        }
        if let song = BaiduDriveStore.shared.song(forTrackID: track.id) {
            let url = await TVArtworkResolver.shared.resolvedURL(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL)
            resolvedCover = url?.absoluteString
        } else {
            resolvedCover = track.album.picUrl
        }
    }

    /// 贴在胶囊底部的极细进度条（原版 AppleMusicCapsuleScrubber 样式）
    private var scrubber: some View {
        GeometryReader { geo in
            let inset: CGFloat = 30
            let width = max(0, geo.size.width - inset * 2)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: width * fraction)
            }
            .frame(width: width, height: 3)
            .position(x: geo.size.width / 2, y: geo.size.height - 6)
        }
        .allowsHitTesting(false)
    }
}

/// 迷你条左侧信息区：聚焦时显示柔和的白色底块并轻微放大
struct TVMiniInfoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(Color.white.opacity(isFocused ? 0.15 : 0))
                )
                .scaleEffect(isFocused ? 1.015 : (configuration.isPressed ? 0.985 : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

/// 迷你条播放控制键：纯白图标；启用态（随机/循环）半透明白底；聚焦时白底黑图标
struct TVMiniTransportButtonStyle: ButtonStyle {
    var size: CGFloat = 22
    var width: CGFloat = 54
    var height: CGFloat = 54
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
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(isFocused ? Color.white : (active ? Color.white.opacity(0.16) : Color.clear))
                )
                .scaleEffect(isFocused ? 1.06 : (configuration.isPressed ? 0.94 : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}
#endif
