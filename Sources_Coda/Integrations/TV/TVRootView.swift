#if os(tvOS)
import SwiftUI

enum TVScreen: Equatable {
    case home
    case nowPlaying
    case coverFlow
    case settings
    case baiduSettings
}

/// tvOS 端入口：原始 Coda 的 iPhone/iPad 界面依赖触摸与插件账号体系，
/// 在 Apple TV 上由这套遥控器可聚焦的原生界面承载同样的曲库/播放/歌词/设置能力。
public struct TVRootView: View {
    @ObservedObject private var store = BaiduDriveStore.shared
    @ObservedObject private var player = PlayerService.shared
    @State private var screen: TVScreen = .home
    @State private var settingsInitialRoute: TVSettingsRoute = .root

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottom) {
            switch screen {
            case .home:
                TVHomeView(store: store, player: player,
                           onOpenSettings: {
                               settingsInitialRoute = .root
                               screen = .settings
                           },
                           onOpenBaidu: { screen = .baiduSettings },
                           onOpenPlayer: { screen = .nowPlaying },
                           onPlay: { play($0) },
                           onPlayMode: { songs, shuffled in play(songs, shuffled: shuffled) },
                           onOpenCoverFlow: { screen = .coverFlow })
            case .nowPlaying:
                TVNowPlayingView(player: player, store: store, onClose: { screen = .home })
            case .coverFlow:
                TVCoverFlowView(store: store, player: player,
                                onClose: { screen = .home },
                                onPlayAlbum: { songs in play(songs, shuffled: false) },
                                onPlaySong: { play($0) })
            case .settings:
                TVSettingsView(store: store, initialRoute: settingsInitialRoute, onClose: { screen = .home })
            case .baiduSettings:
                TVSettingsView(store: store, initialRoute: .baidu, onClose: { screen = .home })
            }

            // 底部迷你播放条挂在根视图层（而非主页内部），避免主页 VStack 在播放开始后动态插入底部子视图时被撑高错位。
            if screen == .home, player.currentTrack != nil {
                TVMiniPlayerBar(player: player, onOpenPlayer: { screen = .nowPlaying })
                    .padding(.horizontal, TVStyle.pagePadding)
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: applyLaunchArguments)
        .onChange(of: player.currentTrack?.id) { _ in
            // 通过系统「正在播放」或播放队列切歌时，若正在播放页已打开则保持同步
        }
    }

    private func play(_ song: BaiduSong) {
        let tracks = store.tracks
        guard let track = tracks.first(where: { $0.id == song.trackID }) else { return }
        player.play(tracks: tracks, source: .cloud, startAt: track)
        screen = .nowPlaying
    }

    /// 首页听歌模式：按给定子集（保持曲库顺序）建立播放队列，随机模式同时打开播放器随机。
    private func play(_ songs: [BaiduSong], shuffled: Bool) {
        let all = store.tracks
        guard !all.isEmpty else { return }
        let wanted = Set(songs.map { $0.trackID })
        let subset = all.filter { wanted.contains($0.id) }
        var queue = subset.isEmpty ? all : subset
        if shuffled {
            queue.shuffle()
            if !player.shuffleEnabled { player.toggleShuffle() }
        }
        guard let first = queue.first else { return }
        player.play(tracks: queue, source: .cloud, startAt: first)
        screen = .nowPlaying
    }

    /// 仅用于 CI 截图/调试：CODA_TV_SCREEN=settings|baidu|nowplaying|source|lyrics|about
    private func applyLaunchArguments() {
        let env = ProcessInfo.processInfo.environment
        if let raw = env["CODA_TV_SCREEN"]?.lowercased() {
            switch raw {
            case "settings": screen = .settings
            case "source":
                settingsInitialRoute = .source
                screen = .settings
            case "lyrics":
                settingsInitialRoute = .lyrics
                screen = .settings
            case "about":
                settingsInitialRoute = .about
                screen = .settings
            case "baidu", "baidusettings": screen = .baiduSettings
            case "playback":
                settingsInitialRoute = .playback
                screen = .settings
            case "coverflow":
                screen = .coverFlow
            case "nowplaying":
                if let first = store.songs.first {
                    play(first)
                    return
                }
                if let demo = ProcessInfo.processInfo.environment["CODA_TV_DEMO"] {
                    _ = demo
                    TVDemo.launch(player: player)
                    screen = .nowPlaying
                }
            default: screen = .home
            }
        }
        // 仅用于 CI 截图：主页直接开始播放演示曲目，以便截到底部迷你播放条
        if env["CODA_TV_AUTOPLAY"] == "1", player.currentTrack == nil {
            TVDemo.launch(player: player)
        }
    }
}

/// CI 预览用的演示数据（仅当进程环境变量 CODA_TV_DEMO=1 时注入，不影响正常使用）。
enum TVDemo {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["CODA_TV_DEMO"] == "1" }

    static var songs: [BaiduSong] {
        [
            BaiduSong(fsID: "demo-1", path: "/demo/1.mp3", name: "晴天", artist: "周杰伦", album: "叶惠美",
                      durationMS: 269_000, thumbnailURL: nil, lrcFsID: nil),
            BaiduSong(fsID: "demo-2", path: "/demo/2.mp3", name: "2002年的第一场雪", artist: "刀郎", album: "2002年的第一场雪",
                      durationMS: 265_000, thumbnailURL: nil, lrcFsID: nil),
            BaiduSong(fsID: "demo-3", path: "/demo/3.mp3", name: "海阔天空", artist: "Beyond", album: "乐与怒",
                      durationMS: 326_000, thumbnailURL: nil, lrcFsID: nil)
        ]
    }

    @MainActor
    static func launch(player: PlayerService) {
        let songs = TVDemo.songs
        let tracks = songs.map { $0.makeTrack() }
        player.play(tracks: tracks, source: .cloud, startAt: tracks.first)
    }

    /// 演示曲目没有真实音源：生成一段静音 WAV，让正在播放页的进度条、歌词与时长正常推进。
    @MainActor
    static func audioURL(for track: Track) -> URL? {
        guard isEnabled, let song = BaiduDriveStore.shared.song(forTrackID: track.id),
              song.fsID.hasPrefix("demo-") else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("coda_tv_demo_\(song.fsID).wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let sampleRate: UInt32 = 8000
        let seconds: UInt32 = 120
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bits) / 8
        let dataSize = byteRate * seconds

        var data = Data()
        func le<T: FixedWidthInteger>(_ value: T) -> Data {
            var v = value.littleEndian
            return withUnsafeBytes(of: &v) { Data($0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(le(UInt32(36 + dataSize)))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        data.append(le(UInt32(16)))
        data.append(le(UInt16(1)))
        data.append(le(channels))
        data.append(le(sampleRate))
        data.append(le(byteRate))
        data.append(le(channels * bits / 8))
        data.append(le(bits))
        data.append(contentsOf: Array("data".utf8))
        data.append(le(dataSize))
        data.append(Data(count: Int(dataSize)))
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - 音乐库主页

struct TVHomeView: View {
    @ObservedObject var store: BaiduDriveStore
    @ObservedObject var player: PlayerService
    let onOpenSettings: () -> Void
    let onOpenBaidu: () -> Void
    let onOpenPlayer: () -> Void
    let onPlay: (BaiduSong) -> Void
    let onPlayMode: (_ songs: [BaiduSong], _ shuffled: Bool) -> Void
    let onOpenCoverFlow: () -> Void

    @FocusState private var focusedSongID: Int?
    @State private var currentCoverURL: String?

    private var songs: [BaiduSong] { store.songs }

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: currentCoverURL, intensity: 0.30)
            VStack(spacing: 0) {
                topBar
                if songs.isEmpty {
                    emptyState
                } else {
                    libraryContent
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .task(id: player.currentTrack?.id) { await refreshCurrentCover() }
        .onAppear { restoreFocusOnAppear() }
    }

    /// 从正在播放 / 封面流 / 设置返回主页时，把焦点落回当前播放行（否则焦点会悬空在顶栏，
    /// 表现为遥控器只能在顶部菜单里上下移动，进不了左侧歌曲列表）。
    private func restoreFocusOnAppear() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !songs.isEmpty else { return }
            if let currentID = player.currentTrack?.id,
               songs.contains(where: { $0.trackID == currentID }) {
                focusedSongID = currentID
            } else if focusedSongID == nil {
                focusedSongID = songs.first?.trackID
            }
        }
    }

    /// 背景氛围光跟随当前曲目的封面（网盘缩略图或在线解析结果）
    private func refreshCurrentCover() async {
        guard let track = player.currentTrack else {
            currentCoverURL = nil
            return
        }
        if let song = store.song(forTrackID: track.id) {
            let url = await TVArtworkResolver.shared.resolvedURL(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL)
            currentCoverURL = url?.absoluteString
        } else {
            currentCoverURL = track.album.picUrl
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Theme.accentGradient)
                Image(systemName: "music.note")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 2) {
                Text("音乐库")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                Text(statusLine)
                    .font(.system(size: 19))
                    .foregroundStyle(TVStyle.secondaryText)
            }

            Spacer()

            Button {
                onOpenCoverFlow()
            } label: {
                Label("封面流", systemImage: "square.stack.3d.up.fill")
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()

            Button {
                onOpenBaidu()
            } label: {
                Label("百度网盘", systemImage: "cloud.fill")
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()

            Button {
                onOpenSettings()
            } label: {
                Label("设置", systemImage: "gearshape.fill")
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()
        }
        .padding(.horizontal, TVStyle.pagePadding)
        .padding(.top, 42)
        .padding(.bottom, 18)
        .focusSection()
    }

    private var statusLine: String {
        if store.isScanning { return "正在扫描网盘目录…" }
        if songs.isEmpty {
            return store.isSignedIn ? "已授权百度网盘 · 尚未绑定音乐目录" : "未连接百度网盘"
        }
        return "\(songs.count) 首歌曲 · 来自百度网盘\(store.folders.isEmpty ? "" : " · \(store.folders.count) 个目录")"
    }

    // MARK: 空状态

    private var emptyState: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.06))
                    .frame(width: 168, height: 168)
                Image(systemName: store.isSignedIn ? "folder.badge.plus" : "cloud.fill")
                    .font(.system(size: 68, weight: .semibold))
                    .foregroundStyle(TVStyle.accent)
            }
            Text(store.isSignedIn ? "还没有绑定音乐目录" : "连接百度网盘，播放你的音乐")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.white)
            Text(store.isSignedIn
                 ? "在「设置 → 百度网盘」中选择并绑定存放音乐的目录，目录下的歌曲会自动出现在这里。"
                 : "在「设置 → 百度网盘」中扫码授权，绑定存放音乐的目录，即可直接读取目录下的歌曲并播放。")
                .font(.system(size: 24))
                .foregroundStyle(TVStyle.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 900)
            Button {
                onOpenBaidu()
            } label: {
                Label(store.isSignedIn ? "选择音乐目录" : "扫码授权百度网盘", systemImage: store.isSignedIn ? "folder.fill" : "qrcode")
            }
            .buttonStyle(TVPillButtonStyle(prominent: true))
            .tvCustomFocus()
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, TVStyle.pagePadding)
    }

    // MARK: 曲库

    private var libraryContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 40) {
                modeSection
                shelfSection
                allSongsSection
            }
            .padding(.horizontal, TVStyle.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, player.currentTrack != nil ? 210 : 28)
        }
    }

    // MARK: 听歌模式（对照原版 Coda 首页的方形色块卡片排）

    private var losslessSongs: [BaiduSong] {
        songs.filter { TVAudioQuality.isLossless(path: $0.path) }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("听歌模式")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 26) {
                    TVHomeModeCard(
                        title: "全部播放",
                        caption: "\(songs.count) 首 · 按顺序",
                        systemImage: "play.fill",
                        colors: [Color(red: 0.973, green: 0.357, blue: 0.357), Theme.accentDeep],
                        action: { onPlayMode(songs, false) }
                    )
                    TVHomeModeCard(
                        title: "随机漫游",
                        caption: "打乱顺序随机听",
                        systemImage: "shuffle",
                        colors: [Color(red: 0.42, green: 0.36, blue: 0.95), Color(red: 0.25, green: 0.20, blue: 0.62)],
                        action: { onPlayMode(songs, true) }
                    )
                    TVHomeModeCard(
                        title: "无损音源",
                        caption: losslessSongs.isEmpty ? "暂无无损 · 播放全部" : "\(losslessSongs.count) 首无损",
                        systemImage: "waveform",
                        colors: [Color(red: 0.10, green: 0.66, blue: 0.60), Color(red: 0.04, green: 0.38, blue: 0.42)],
                        action: { onPlayMode(losslessSongs.isEmpty ? songs : losslessSongs, false) }
                    )
                    TVHomeModeCard(
                        title: "最近添加",
                        caption: "最新入库的 \(min(songs.count, 14)) 首",
                        systemImage: "clock.arrow.circlepath",
                        colors: [Color(red: 0.30, green: 0.52, blue: 0.96), Color(red: 0.14, green: 0.26, blue: 0.62)],
                        action: { onPlayMode(Array(songs.prefix(14)), false) }
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 16)
            }
            .padding(.horizontal, -10)
            .focusSection()
        }
    }

    private var shelfSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近添加")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 34) {
                    ForEach(Array(songs.prefix(14))) { song in
                        Button {
                            onPlay(song)
                        } label: {
                            shelfCard(song)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 20))
                        .tvCustomFocus()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 18)
            }
            .padding(.horizontal, -10)
            .focusSection()
        }
    }

    private func shelfCard(_ song: BaiduSong) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TVCoverView(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL, cornerRadius: 20)
                .frame(width: 206, height: 206)
            VStack(alignment: .leading, spacing: 4) {
                Text(song.name)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(song.artist.isEmpty ? song.album : song.artist)
                    .font(.system(size: 17))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(1)
            }
            .frame(width: 206, alignment: .leading)
        }
    }

    private var allSongsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                Text("全部歌曲")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(songs.count) 首")
                    .font(.system(size: 20))
                    .foregroundStyle(TVStyle.secondaryText)
                Spacer()
                Button {
                    playAll(shuffled: false)
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                }
                .buttonStyle(TVPillButtonStyle(prominent: true))
                .tvCustomFocus()

                Button {
                    playAll(shuffled: true)
                } label: {
                    Label("随机播放", systemImage: "shuffle")
                }
                .buttonStyle(TVPillButtonStyle())
                .tvCustomFocus()
            }

            LazyVStack(spacing: 8) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    Button {
                        onPlay(song)
                    } label: {
                        songRow(song, index: index + 1)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()
                    .focused($focusedSongID, equals: song.trackID)
                }
            }
        }
        // 整个「全部歌曲」区（操作按钮 + 歌曲行）作为一个焦点分区：
        // 上下跨区移动时焦点引擎按分区跳转，不会卡在顶部按钮行上。
        .focusSection()
    }

    private func songRow(_ song: BaiduSong, index: Int) -> some View {
        let isCurrent = player.currentTrack?.id == song.trackID
        return HStack(spacing: 18) {
            Text("\(index)")
                .font(.system(size: 18, weight: .medium).monospacedDigit())
                .foregroundStyle(TVStyle.tertiaryText)
                .frame(width: 40, alignment: .trailing)
            TVCoverView(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL, cornerRadius: 10, symbolSize: 20)
                .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isCurrent ? TVStyle.accent : .white)
                    .lineLimit(1)
                Text(song.artist.isEmpty ? song.album : "\(song.artist) · \(song.album)")
                    .font(.system(size: 17))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            if isCurrent {
                Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(TVStyle.accent)
            }
            Text(durationText(song.durationMS))
                .font(.system(size: 18).monospacedDigit())
                .foregroundStyle(TVStyle.tertiaryText)
        }
    }

    private func durationText(_ ms: Int) -> String {
        guard ms > 0 else { return "--:--" }
        let total = ms / 1000
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func playAll(shuffled: Bool) {
        guard let first = songs.first else { return }
        if shuffled != player.shuffleEnabled { player.toggleShuffle() }
        if shuffled {
            // 随机播放：从随机一首开始
            onPlay(songs.randomElement() ?? first)
        } else {
            onPlay(first)
        }
    }
}
#endif
