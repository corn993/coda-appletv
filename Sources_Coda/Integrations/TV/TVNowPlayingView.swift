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
        let remote = await Self.fetchRemoteLyrics(artist: track.artistNames, title: track.name)
        guard loadToken == token else { return }
        let parsed = Self.parse(remote ?? "")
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

    private static func fetchRemoteLyrics(artist: String, title: String) async -> String? {
        var comps = URLComponents(string: "https://api.lrc.cx/lyrics")
        var items: [URLQueryItem] = [URLQueryItem(name: "title", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist", value: artist)) }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("CodaTV/1.0 (tvOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.contains("[") ? text : nil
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

// MARK: - 正在播放页

struct TVNowPlayingView: View {
    @ObservedObject var player: PlayerService
    @ObservedObject var store: BaiduDriveStore
    let onClose: () -> Void

    @StateObject private var lyrics = TVLyricsModel()
    @State private var seekPreview: TimeInterval?

    private var track: Track? { player.currentTrack }
    private var totalDuration: TimeInterval {
        if player.duration > 1 { return player.duration }
        return track?.duration ?? 0
    }
    private var displayProgress: TimeInterval {
        seekPreview ?? player.progress
    }

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: track?.album.picUrl, intensity: 0.66)
            VStack(spacing: 0) {
                header
                HStack(alignment: .center, spacing: 56) {
                    leftColumn
                        .frame(width: 540)
                    lyricsColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 60)
                .padding(.bottom, 46)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onExitCommand { onClose() }
        .task(id: track?.id) {
            seekPreview = nil
            await lyrics.load(for: track, store: store)
        }
        .onChange(of: player.progress) { _ in
            if let preview = seekPreview, abs(preview - player.progress) < 1.2 {
                seekPreview = nil
            }
        }
    }

    private var header: some View {
        HStack {
            Text("正在播放")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
            if let track {
                Text(track.artistNames.isEmpty ? (track.album.name) : "\(track.artistNames) · \(track.album.name)")
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 68)
        .padding(.top, 34)
        .padding(.bottom, 10)
    }

    // MARK: 左栏：封面 + 信息 + 进度 + 控制

    private var leftColumn: some View {
        VStack(spacing: 22) {
            TVArtwork(urlString: track?.album.picUrl, cornerRadius: 26, symbolSize: 64)
                .frame(width: 424, height: 424)
                .shadow(color: .black.opacity(0.55), radius: 34, y: 18)
                .overlay {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1.5)
                }

            VStack(spacing: 6) {
                Text(track?.name ?? "未在播放")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text((track?.artistNames.isEmpty ?? true) ? "Coda" : (track?.artistNames ?? ""))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)

            TVSeekBar(progress: displayProgress,
                      duration: max(totalDuration, 0),
                      onSeek: { target in
                          seekPreview = target
                          player.seek(to: target)
                      })

            controls
        }
    }

    private var controls: some View {
        HStack(spacing: 26) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
            }
            .buttonStyle(TVCircleButtonStyle(diameter: 66, iconSize: 26, activeTint: player.shuffleEnabled ? TVStyle.accent : nil))
            .tvCustomFocus()

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
            }
            .buttonStyle(TVCircleButtonStyle(diameter: 80, iconSize: 32))
            .tvCustomFocus()

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .offset(x: player.isPlaying ? 0 : 3)
            }
            .buttonStyle(TVCircleButtonStyle(diameter: 104, iconSize: 42))
            .tvCustomFocus()

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
            }
            .buttonStyle(TVCircleButtonStyle(diameter: 80, iconSize: 32))
            .tvCustomFocus()

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
            .buttonStyle(TVCircleButtonStyle(diameter: 66, iconSize: 26, activeTint: player.repeatMode == .off ? nil : TVStyle.accent))
            .tvCustomFocus()
        }
        .padding(.top, 4)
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
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(lyrics.lines) { line in
                        let active = line.id == current
                        Text(line.text)
                            .font(.system(size: active ? 50 : 38, weight: active ? .bold : .semibold))
                            .foregroundStyle(active ? Color.white : Color.white.opacity(0.30))
                            .shadow(color: .black.opacity(active ? 0.35 : 0), radius: 12, y: 4)
                            .lineSpacing(6)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 380)
                .padding(.horizontal, 10)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84),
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
                withAnimation(.easeInOut(duration: 0.45)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }
}

// MARK: - 可聚焦进度条（遥控器左右键 ±10 秒）

struct TVSeekBar: View {
    let progress: TimeInterval
    let duration: TimeInterval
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
                        .fill(Color.white.opacity(focused ? 0.30 : 0.20))
                        .frame(height: focused ? 14 : 8)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(focused ? 14 : 8, geo.size.width * fraction), height: focused ? 14 : 8)
                    if focused {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 24, height: 24)
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                            .offset(x: max(0, min(geo.size.width - 24, geo.size.width * fraction - 12)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 26)

            HStack {
                Text(Self.format(progress))
                    .font(.system(size: 18, weight: .medium).monospacedDigit())
                    .foregroundStyle(focused ? .white : TVStyle.secondaryText)
                Spacer()
                if focused {
                    Text("◀ ▶ 快退 / 快进 10 秒")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TVStyle.secondaryText)
                }
                Spacer()
                Text(Self.format(duration))
                    .font(.system(size: 18, weight: .medium).monospacedDigit())
                    .foregroundStyle(focused ? .white : TVStyle.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(focused ? 0.13 : 0.0))
        }
        .scaleEffect(focused ? 1.03 : 1.0)
        .animation(.easeOut(duration: 0.16), value: focused)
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
