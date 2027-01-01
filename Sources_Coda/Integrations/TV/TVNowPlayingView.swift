#if os(tvOS)
import SwiftUI

struct TVLyricLine: Identifiable, Equatable {
    let id: Int
    let time: TimeInterval
    let text: String
}

/// 歌词加载：优先网盘同目录的同名 .lrc，其次公开歌词接口，按 [mm:ss.xx] 解析。
@MainActor
final class TVLyricsModel: ObservableObject {
    enum State: Equatable { case idle, loading, loaded, empty }
    @Published private(set) var lines: [TVLyricLine] = []
    @Published private(set) var state: State = .idle
    private var loadedTrackID: Int?
    private var loadToken = UUID()

    func load(for track: Track?, store: BaiduDriveStore) async {
        guard let track else {
            lines = []
            state = .empty
            loadedTrackID = nil
            return
        }
        if loadedTrackID == track.id, state == .loaded || state == .empty { return }
        loadedTrackID = track.id
        let token = UUID()
        loadToken = token
        lines = []
        state = .loading

        var text: String?
        if let song = store.song(forTrackID: track.id) {
            text = await store.lrcText(for: song)
        }
        if let local = text, !Self.parse(local).isEmpty {
            guard loadToken == token else { return }
            let parsed = Self.parse(local)
            lines = parsed
            state = parsed.isEmpty ? .empty : .loaded
            return
        }
        let hit = await TVMediaService.lyrics(title: track.name, artist: track.artistNames)
        guard loadToken == token else { return }
        let parsed = Self.parse(hit?.value ?? "")
        lines = parsed
        state = parsed.isEmpty ? .empty : .loaded
    }

    func currentIndex(at time: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var result = 0
        for (index, line) in lines.enumerated() {
            if line.time <= time + 0.15 { result = index } else { break }
        }
        return result
    }

    /// 解析 LRC，兼容一行多个时间标签与 1~3 位小数秒
    static func parse(_ text: String) -> [TVLyricLine] {
        var result: [TVLyricLine] = []
        let pattern = #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let content = ns.substring(from: matches[matches.count - 1].range.upperBound)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                var fraction = 0.0
                if match.range(at: 3).location != NSNotFound {
                    let raw = ns.substring(with: match.range(at: 3))
                    let value = Double(raw) ?? 0
                    switch raw.count {
                    case 1: fraction = value / 10
                    case 2: fraction = value / 100
                    default: fraction = value / 1000
                    }
                }
                let time = minutes * 60 + seconds + fraction
                result.append(TVLyricLine(id: result.count, time: time, text: content))
            }
        }
        result.sort { $0.time < $1.time }
        return result.enumerated().map { TVLyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) }
    }
}

// MARK: - 正在播放页（对照原版 Coda 播放界面：大封面 + 标题/歌手 + 细进度条 + 纯图标控制键 + 卡拉OK歌词）

struct TVNowPlayingView: View {
    @ObservedObject var player: PlayerService
    @ObservedObject var store: BaiduDriveStore
    /// 播放位置/进度由独立的 PlaybackClock 高频发布（PlayerService 本身不会因每帧进度变化而刷新），
    /// 必须单独观察它，进度条、时间与歌词才会随时间走。
    @ObservedObject private var clock: PlaybackClock
    let onClose: () -> Void

    init(player: PlayerService, store: BaiduDriveStore, onClose: @escaping () -> Void) {
        self._player = ObservedObject(wrappedValue: player)
        self._store = ObservedObject(wrappedValue: store)
        self._clock = ObservedObject(wrappedValue: player.clock)
        self.onClose = onClose
    }

    @StateObject private var lyrics = TVLyricsModel()
    @State private var seekPreview: TimeInterval?
    @State private var coverURL: String?
    @FocusState private var initialFocus: PlayFocus?

    private enum PlayFocus: Hashable { case play }

    private var track: Track? { player.currentTrack }
    private var totalDuration: TimeInterval {
        if player.duration > 1 { return player.duration }
        return track?.duration ?? 0
    }
    private var displayProgress: TimeInterval {
        seekPreview ?? clock.progress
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
            await lyrics.load(for: track, store: store)
        }
        .task(id: track?.id) {
            await refreshCover()
        }
        .onChange(of: clock.progress) { _ in
            if let preview = seekPreview, abs(preview - clock.progress) < 1.2 {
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

            TVSeekBar(progress: displayProgress,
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

    // MARK: 右栏：歌词

    private var lyricsColumn: some View {
        Group {
            switch lyrics.state {
            case .loaded:
                lyricsScroll
            case .empty:
                VStack(spacing: 16) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.28))
                    Text("暂无歌词")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                ProgressView()
                    .scaleEffect(1.6)
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var lyricsScroll: some View {
        let current = lyrics.currentIndex(at: displayProgress)
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 34) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        lyricLine(index: index, line: line, current: current)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 360)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.15),
                        .init(color: .black, location: 0.85),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
            .onChange(of: current) { index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.5)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    /// 非当前行：按距当前行的远近逐渐变淡（原版歌词样式）
    @ViewBuilder
    private func lyricLine(index: Int, line: TVLyricLine, current: Int?) -> some View {
        if let current, line.id == current {
            karaokeLine(index: index, line: line)
        } else {
            let distance = current.map { abs(line.id - $0) } ?? 0
            Text(line.text)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color.white.opacity(distance == 1 ? 0.40 : (distance == 2 ? 0.30 : 0.22)))
                .lineSpacing(8)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 当前行：已唱部分纯白、未唱部分半透明（卡拉 OK 逐字填充）
    private func karaokeLine(index: Int, line: TVLyricLine) -> some View {
        let start = line.time
        let end: TimeInterval = {
            if index + 1 < lyrics.lines.count { return max(lyrics.lines[index + 1].time, start + 0.4) }
            return start + 8
        }()
        let fraction = min(1, max(0, (displayProgress - start) / (end - start)))
        return ZStack(alignment: .leading) {
            Text(line.text)
                .foregroundStyle(Color.white.opacity(0.42))
            Text(line.text)
                .foregroundStyle(Color.white)
                .mask(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: geo.size.width * fraction, height: geo.size.height)
                    }
                }
        }
        .font(.system(size: 52, weight: .bold))
        .lineSpacing(8)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
        .animation(.linear(duration: 0.25), value: fraction)
    }
}

// MARK: - 进度条（原版样式：细胶囊轨道 + 左侧已播 / 中间音质徽章 / 右侧剩余时间；聚焦后可左右键 ±10 秒）

struct TVSeekBar: View {
    let progress: TimeInterval
    let duration: TimeInterval
    var badge: String? = nil
    let onSeek: (TimeInterval) -> Void

    @FocusState private var focused: Bool

    private var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, progress / duration))
    }

    var body: some View {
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
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused)
        .onMoveCommand { direction in
            guard duration > 0 else { return }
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
