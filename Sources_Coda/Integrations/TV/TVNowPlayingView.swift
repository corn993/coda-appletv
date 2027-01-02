#if os(tvOS)
import SwiftUI
import Combine

// MARK: - 正在播放页（对照原版 Coda 播放界面：大封面 + 标题/歌手 + 细进度条 + 纯图标控制键 + 卡拉OK歌词）

struct TVNowPlayingView: View {
    @ObservedObject var player: PlayerService
    @ObservedObject var store: BaiduDriveStore
    let onClose: () -> Void

    init(player: PlayerService, store: BaiduDriveStore, onClose: @escaping () -> Void) {
        self._player = ObservedObject(wrappedValue: player)
        self._store = ObservedObject(wrappedValue: store)
        self.onClose = onClose
    }

    @State private var seekPreview: TimeInterval?
    @State private var coverURL: String?
    @FocusState private var initialFocus: PlayFocus?

    private enum PlayFocus: Hashable { case play }

    private var track: Track? { player.currentTrack }
    private var totalDuration: TimeInterval {
        if player.duration > 1 { return player.duration }
        return track?.duration ?? 0
    }

    var body: some View {
        ZStack(alignment: .top) {
            TVFluidBackdrop(artworkURL: coverURL ?? track?.album.picUrl)
            VStack(spacing: 0) {
                grabber
                HStack(alignment: .center, spacing: 66) {
                    leftColumn
                        .frame(width: 560)
                    lyricsColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 64)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .defaultFocus($initialFocus, .play)
        .onExitCommand {
            if TVBackGuard.allow() { onClose() }
        }
        .task(id: track?.id) {
            seekPreview = nil
        }
        .task(id: track?.id) {
            await refreshCover()
        }
        // 只在后台监听引擎进度用于收起拖动预览，不再让整页随进度高频重绘。
        .onReceive(player.clock.$progress) { value in
            if let preview = seekPreview, abs(preview - value) < 1.2 {
                seekPreview = nil
            }
        }
    }

    /// 解析当前曲目封面：网盘缩略图优先，否则走多源封面 API
    private func refreshCover() async {
        guard let track else {
            coverURL = nil
            return
        }
        if let song = store.song(forTrackID: track.id) {
            let url = await TVArtworkResolver.shared.resolvedURL(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL)
            coverURL = url?.absoluteString
        } else {
            coverURL = track.album.picUrl
        }
    }

    /// 原版顶部的小拖动条
    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(0.32))
            .frame(width: 56, height: 6)
            .padding(.top, 20)
            .padding(.bottom, 6)
    }

    // MARK: 左栏：封面 + 标题/歌手 + 进度 + 控制键

    private var leftColumn: some View {
        VStack(spacing: 0) {
            TVArtwork(urlString: coverURL ?? track?.album.picUrl, cornerRadius: 24, symbolSize: 76)
                .frame(width: 466, height: 466)
                .shadow(color: .black.opacity(0.55), radius: 40, y: 24)
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                }

            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(track?.name ?? "未在播放")
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                    Text((track?.artistNames.isEmpty ?? true) ? "Coda TV" : (track?.artistNames ?? ""))
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: player.isPlaying ? "waveform" : "pause")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(height: 44)
            }
            .padding(.top, 28)
            .frame(maxWidth: .infinity)

            TVSeekBar(player: player,
                      seekPreview: seekPreview,
                      duration: max(totalDuration, 0),
                      badge: qualityBadge,
                      onSeek: { target in
                          seekPreview = target
                          player.seek(to: target)
                      })
                .padding(.top, 18)

            controls
                .padding(.top, 24)
        }
    }

    /// 进度条中间的音质徽章（对照原版「高品质 / 高解析度无损」胶囊）
    private var qualityBadge: String {
        guard let track, let song = store.song(forTrackID: track.id) else { return "在线播放" }
        let ext = (song.path as NSString).pathExtension.lowercased()
        switch ext {
        case "flac", "wav", "ape", "alac", "aiff", "aif", "dsf", "dff": return "无损音源"
        case "mp3", "m4a", "aac", "ogg", "opus", "wma", "m4b", "mp2": return "高品质"
        default: return "在线播放"
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
            }
            .buttonStyle(TVTransportButtonStyle(size: 27, width: 74, height: 70, active: player.shuffleEnabled))
            .tvCustomFocus()

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
            }
            .buttonStyle(TVTransportButtonStyle(size: 38, width: 96, height: 84))
            .tvCustomFocus()

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .offset(x: player.isPlaying ? 0 : 3)
            }
            .buttonStyle(TVTransportButtonStyle(size: 54, width: 116, height: 92))
            .tvCustomFocus()
            .focused($initialFocus, equals: .play)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
            }
            .buttonStyle(TVTransportButtonStyle(size: 38, width: 96, height: 84))
            .tvCustomFocus()

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
            .buttonStyle(TVTransportButtonStyle(size: 27, width: 74, height: 70, active: player.repeatMode != .off))
            .tvCustomFocus()
        }
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    // MARK: 右栏：歌词（独立面板，逐字动画与逐行滚动都不再拖着整页 30fps 重绘）

    private var lyricsColumn: some View {
        TVLyricsPanel(player: player, track: track, store: store, seekPreview: seekPreview)
    }
}

// MARK: - 进度条（原版样式：细胶囊轨道 + 左侧已播 / 中间音质徽章 / 右侧剩余时间；聚焦后可左右键 ±10 秒）

struct TVSeekBar: View {
    let player: PlayerService
    let seekPreview: TimeInterval?
    let duration: TimeInterval
    var badge: String? = nil
    let onSeek: (TimeInterval) -> Void

    @FocusState private var focused: Bool

    /// 当前用于快进/快退与显示的位置：拖动预览优先，其余直接读引擎帧级播放位置。
    private var liveProgress: TimeInterval {
        seekPreview ?? player.livePlaybackTime
    }

    private func fraction(_ progress: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, progress / duration))
    }

    var body: some View {
        let isFocused = focused
        // 进度条/时间跟随引擎真实播放位置逐帧刷新（播放时约 30fps，暂停时静止）。
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying && seekPreview == nil)) { _ in
            content(progress: liveProgress, focused: isFocused)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused)
        .onMoveCommand { direction in
            guard duration > 0 else { return }
            // 直接读引擎位置（进行中的 seek 会返回目标位置），连续按快进/快退可正确累加。
            let progress = player.livePlaybackTime
            switch direction {
            case .left:
                onSeek(max(0, progress - 10))
            case .right:
                onSeek(min(max(0, duration - 1), progress + 10))
            default:
                break
            }
        }
    }

    @ViewBuilder
    private func content(progress: TimeInterval, focused: Bool) -> some View {
        let fraction = self.fraction(progress)
        VStack(spacing: 12) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(focused ? 0.36 : 0.26))
                        .frame(height: focused ? 10 : 6)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(focused ? 10 : 6, geo.size.width * fraction), height: focused ? 10 : 6)
                    if focused {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 24, height: 24)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                            .offset(x: max(0, min(geo.size.width - 24, geo.size.width * fraction - 12)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 28)

            HStack(alignment: .center) {
                Text(Self.format(progress))
                    .font(.system(size: 19, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.72))
                Spacer()
                if focused {
                    Text("◀ ▶ 快退 / 快进 10 秒")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                } else if let badge {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                        Text(badge)
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.80))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                Spacer()
                Text("-" + Self.format(max(0, duration - progress)))
                    .font(.system(size: 19, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let value = Int(seconds.rounded(.down))
        if value >= 3600 {
            return String(format: "%d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
#endif
