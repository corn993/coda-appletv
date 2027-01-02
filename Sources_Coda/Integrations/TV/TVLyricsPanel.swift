#if os(tvOS)
import SwiftUI
import Combine

// MARK: - 歌词面板（Apple Music 风格）
//
// 逐字流畅度关键点：
// 1. 歌词面板不再观察 0.45s 才发布一次的 `PlaybackClock`，只有切行时才更新一次状态；
// 2. 正在唱的那一行由 `TimelineView(.animation)` 按帧驱动，每一帧直接读取引擎的帧级播放位置
//    `player.livePlaybackTime`（音频渲染帧计数），不再做「从旧进度外推再截断」的插值，避免冻结—跳变；
// 3. 已唱 / 未唱之间用渐变软边遮罩从左向右扫过（而不是硬切矩形），未唱部分像被一层阴影压暗。

struct TVLyricsPanel: View {
    @ObservedObject var player: PlayerService
    let track: Track?
    let store: BaiduDriveStore
    let seekPreview: TimeInterval?

    @StateObject private var lyrics = TVLyricsModel()
    @State private var currentIndex: Int?
    @State private var ticker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    init(player: PlayerService, track: Track?, store: BaiduDriveStore, seekPreview: TimeInterval?) {
        self._player = ObservedObject(wrappedValue: player)
        self.track = track
        self.store = store
        self.seekPreview = seekPreview
    }

    /// 当前显示用的播放位置：拖动进度条时用预览位置，其余直接读引擎帧级播放位置。
    private var playbackTime: TimeInterval {
        seekPreview ?? player.livePlaybackTime
    }

    var body: some View {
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
            currentIndex = nil
            await lyrics.load(for: track, store: store)
            syncCurrent(animated: false)
        }
        .onChange(of: lyrics.lines) { _ in
            currentIndex = nil
            syncCurrent(animated: false)
        }
        .onChange(of: seekPreview) { _ in
            syncCurrent(animated: false)
        }
        .onReceive(ticker) { _ in
            syncCurrent(animated: true)
        }
    }

    /// 只在「当前行」发生变化时写一次 @State（切行才重绘整列歌词，逐字填充不经过这里）。
    private func syncCurrent(animated: Bool) {
        guard lyrics.state == .loaded else {
            if currentIndex != nil { currentIndex = nil }
            return
        }
        let index = lyrics.currentIndex(at: playbackTime)
        guard index != currentIndex else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.30)) { currentIndex = index }
        } else {
            currentIndex = index
        }
    }

    private var lyricsScroll: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 38) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        lyricLine(index: index, line: line)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 330)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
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
                if let target = currentIndex ?? lyrics.lines.first?.id {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .onChange(of: currentIndex) { index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.55)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    // MARK: 行样式

    /// 非当前行：像 Apple Music 一样压在柔和阴影里——未播放的行（当前行之后）越远越暗，已唱过的行略亮；
    /// 前奏阶段还没到第一句时全部按未播放处理。译文仍按原字号另起一行。
    @ViewBuilder
    private func lyricLine(index: Int, line: TVLyricLine) -> some View {
        if let currentIndex, line.id == currentIndex {
            karaokeLine(index: index, line: line)
        } else {
            let alpha = shadeAlpha(id: line.id, current: currentIndex)
            VStack(alignment: .leading, spacing: 8) {
                Text(line.text)
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(alpha))
                    .lineSpacing(8)
                    .fixedSize(horizontal: false, vertical: true)
                if let translation = line.translation, !translation.isEmpty, translation != line.text {
                    Text(translation)
                        .font(.system(size: 27, weight: .medium))
                        .foregroundStyle(Color.white.opacity(alpha * 0.80))
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .compositingGroup()
            .shadow(color: .black.opacity(0.42), radius: 8, x: 0, y: 3)
        }
    }

    private func shadeAlpha(id: Int, current: Int?) -> Double {
        guard let current else { return 0.34 }
        if id < current { return 0.46 }
        switch id - current {
        case 1: return 0.40
        case 2: return 0.32
        default: return 0.26
        }
    }

    /// 当前行：已唱部分纯白，未唱部分是被阴影遮罩压暗的底色（白 30%），
    /// 两者之间用一道带软边的渐变遮罩从左向右扫过（Apple Music 逐字填充效果）。
    /// 逐字歌词按音节时间累加进度；逐行歌词按行时间区间推进；有翻译时译文另起一行、字号不变。
    private func karaokeLine(index: Int, line: TVLyricLine) -> some View {
        let nextTime: TimeInterval? = index + 1 < lyrics.lines.count ? lyrics.lines[index + 1].time : nil
        // 软边宽度约占整行的 1.3 个字宽，长句自动收窄，保证扫过时是一道光晕而不是硬边。
        let softness = max(0.035, min(0.14, 1.3 / Double(max(line.text.count, 1))))
        return VStack(alignment: .leading, spacing: 10) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !player.isPlaying)) { _ in
                let fraction = lyrics.revealFraction(for: line, at: playbackTime, nextTime: nextTime)
                ZStack(alignment: .leading) {
                    // 未唱部分：被阴影遮罩压暗的底色
                    Text(line.text)
                        .foregroundStyle(Color.white.opacity(0.30))
                    // 已唱部分：亮白，按渐变软边遮罩从左向右露出
                    Text(line.text)
                        .foregroundStyle(Color.white)
                        .mask {
                            LinearGradient(stops: Self.sweepStops(fraction: fraction, softness: softness),
                                           startPoint: .leading,
                                           endPoint: .trailing)
                        }
                }
            }
            .font(.system(size: 60, weight: .bold))
            .lineSpacing(10)
            .fixedSize(horizontal: false, vertical: true)
            .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 5)

            if let translation = line.translation, !translation.isEmpty, translation != line.text {
                Text(translation)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.80))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.40), radius: 10, x: 0, y: 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 逐字遮罩：左端不透明（显示亮白），到 `fraction` 附近渐隐为透明（露出阴影底色）。
    private static func sweepStops(fraction: Double, softness: Double) -> [Gradient.Stop] {
        let f = min(1, max(0, fraction))
        if f <= 0.001 {
            return [.init(color: .clear, location: 0), .init(color: .clear, location: 1)]
        }
        if f >= 0.999 {
            return [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        }
        let lead = max(0, f - softness)
        return [
            .init(color: .black, location: 0),
            .init(color: .black, location: lead),
            .init(color: .clear, location: f),
            .init(color: .clear, location: 1)
        ]
    }
}
#endif
