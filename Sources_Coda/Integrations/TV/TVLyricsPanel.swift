#if os(tvOS)
import SwiftUI
import Combine
import MelismaKit
import MelismaModel

// MARK: - 歌词面板（MelismaKit 原生 Metal 渲染）
//
// 由内置的 MelismaKit 负责全部歌词视觉：
// - Core Text 排版 + 单条 Metal 管线绘制，渲染跟随显示刷新率；
// - 逐字扫亮（软边渐变）/ 离散高亮、长音节上浮缩放与辉光、伴唱行独立展开、间奏三点呼吸；
// - 对唱左右分列、译文副行、日文 Ruby 注音、罗马/音译副行；
// - 非焦点行景深模糊、焦点行弹簧滚动、尾奏自动上移淡出。
//
// 播放同步：`LyricsController` 不参与 SwiftUI 状态，20Hz 把引擎的帧级播放位置
// `player.livePlaybackTime` 喂给控制器；渲染帧由 MelismaKit 自己的 `CADisplayLink` 按刷新率推进并插值，
// 因此逐字扫亮不再依赖 0.45s 才发布一次的 `PlaybackClock`，也不会引起整页重绘。

@MainActor
private final class TVLyricsControllerBox: ObservableObject {
    let controller = LyricsController()
    /// 上一次同步的播放位置，用于识别大幅跳转并触发 `.cascade` 级联滚动
    var lastTime: Double?
}

@MainActor
struct TVLyricsPanel: View {
    @ObservedObject var player: PlayerService
    let track: Track?
    let store: BaiduDriveStore
    let seekPreview: TimeInterval?

    @StateObject private var lyrics = TVLyricsModel()
    @StateObject private var box = TVLyricsControllerBox()
    @State private var ticker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    init(player: PlayerService, track: Track?, store: BaiduDriveStore, seekPreview: TimeInterval?) {
        self._player = ObservedObject(wrappedValue: player)
        self.track = track
        self.store = store
        self.seekPreview = seekPreview
    }

    /// 当前用于歌词同步的播放位置：拖动进度条时用预览位置，其余直接读引擎帧级播放位置。
    private var playbackTime: Double {
        Double(seekPreview ?? player.livePlaybackTime)
    }

    private var mediaDuration: Double? {
        player.duration > 1 ? Double(player.duration) : nil
    }

    var body: some View {
        Group {
            switch lyrics.state {
            case .loaded:
                lyricsSurface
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
        .overlay(alignment: .topTrailing) {
            if !lyrics.badge.isEmpty, lyrics.state == .loaded {
                HStack(spacing: 6) {
                    Image(systemName: lyrics.isWordSynced ? "waveform.badge.mic" : "text.alignleft")
                        .font(.system(size: 13, weight: .semibold))
                    Text(lyrics.badge)
                        .font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(Color.white.opacity(0.66))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.10)))
                .padding(.top, 8)
                .padding(.trailing, 6)
            }
        }
        .task(id: track?.id) {
            box.lastTime = nil
            box.controller.clear(time: playbackTime, playing: player.isPlaying)
            await lyrics.load(for: track, store: store)
            // 同一首歌重新进入页面时 load 会直接返回已加载的文档，这里统一重新安装一次
            installDocument(lyrics.document)
        }
        .onChange(of: seekPreview) { preview in
            guard preview != nil else { return }
            pushTime(seek: true)
        }
        .onReceive(ticker) { _ in
            pushTime(seek: false)
        }
    }

    // MARK: MelismaKit 歌词画布

    private var lyricsSurface: some View {
        LyricsPlayer(controller: box.controller, configuration: Self.tvConfiguration)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }

    private func installDocument(_ document: LyricsDocument?) {
        guard let document else {
            box.controller.clear(time: playbackTime, playing: player.isPlaying)
            box.lastTime = nil
            return
        }
        box.controller.install(document: document,
                               mediaDuration: mediaDuration,
                               time: playbackTime,
                               playing: player.isPlaying)
        box.lastTime = playbackTime
    }

    /// 把引擎的帧级播放位置同步给 MelismaKit：旋律线时钟会在两次样本之间自行按显示刷新率插值。
    private func pushTime(seek: Bool) {
        guard lyrics.state == .loaded, lyrics.document != nil else { return }
        let time = playbackTime
        var isSeek = seek
        if let last = box.lastTime, abs(time - last) > 1.2 { isSeek = true }
        box.lastTime = time
        box.controller.synchronize(time: time,
                                   playing: player.isPlaying,
                                   rate: 1,
                                   seek: isSeek,
                                   motion: isSeek ? .cascade : .immediate)
    }

    // MARK: tvOS 歌词配置

    /// 参照 Apple Music / 原版 Coda 的观感：大字号粗体主歌词、较小的译文副行，
    /// 未唱部分半透明、当前行逐字扫亮并带长音强调，非焦点行模糊压暗。
    private static let tvConfiguration: LyricsConfiguration = {
        var config = LyricsConfiguration()
        config.typography.fontSize = 56
        config.typography.fontWeight = .bold
        config.typography.secondaryFontSize = 30
        config.typography.secondaryFontWeight = .semibold
        config.typography.backgroundFontSize = 38

        config.layout.focusPosition = 0.36
        config.layout.focusAnchor = .top
        config.layout.focusOffset = 30
        config.layout.horizontalPadding = 8
        config.layout.horizontalAlignment = .left
        config.layout.lineWrapping = .balanced

        // 在 MelismaKit 默认暗色色板上略提亮未唱行与译文，并收敛景深模糊，保证 10 英尺观看距离的可读性
        var palette = LyricsPalette.dark
        palette.mainInactive = LyricsColor(1, 1, 1, alpha: 0.44)
        palette.secondary = LyricsColor(1, 1, 1, alpha: 0.55)
        palette.lineTimingInactive = LyricsColor(1, 1, 1, alpha: 0.44)
        palette.lineTimingSecondary = LyricsColor(1, 1, 1, alpha: 0.55)
        config.appearance.palette = palette
        config.appearance.contentOpacity = 1.0
        config.appearance.inactiveRowOpacity = 0.90
        config.appearance.compositing.surfaceBlendMode = .normal

        config.effects.isBlurEnabled = true
        config.effects.blurRadius = 1.0
        config.effects.blurRowStep = 0.9
        config.effects.maxBlurRadius = 2.8
        config.effects.wordFadeWidth = 1.0
        config.effects.isInactiveRowScaleEnabled = true
        config.effects.isEmphasisEnabled = true
        config.effects.isGlowEnabled = true

        config.content.showsTranslation = true
        config.content.showsRomanization = true
        config.content.showsRuby = true

        config.behavior.outro.autoHide = false
        config.performance.fpsCap = 60
        config.performance.lowPowerMode = .disabled
        return config
    }()
}
#endif
