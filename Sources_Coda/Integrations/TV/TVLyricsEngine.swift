#if os(tvOS)
import SwiftUI
import Foundation

/// 逐字歌词中的一个音节/字词。
struct TVLyricWord: Hashable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

/// 统一歌词行：支持逐行与逐字（音节）时间轴、翻译。
struct TVLyricLine: Identifiable, Equatable {
    let id: Int
    let time: TimeInterval
    let endTime: TimeInterval?
    let text: String
    let words: [TVLyricWord]
    let translation: String?
}

/// 歌词加载与解析：
/// 1. 网盘同目录同名 `.lrc`；
/// 2. 智能匹配：网易云/QQ 歌曲 ID → AMLL TTML（AMLL TTML DB，逐字同步，含翻译/罗马音）；
/// 3. 多源回退：网易云 / QQ 音乐 / LrcCx / 自定义模板（逐行同步）。
/// 解析统一走 Coda 原版的时间轴解析器（`TTMLLyricParser` / `TimedLyricParser`），
/// 并在逐行歌词上用 `LyricsParser.removingCredits` 过滤作词、作曲、编曲、版权声明等非演唱行。
@MainActor
final class TVLyricsModel: ObservableObject {
    enum State: Equatable { case idle, loading, loaded, empty }

    @Published private(set) var lines: [TVLyricLine] = []
    @Published private(set) var state: State = .idle
    /// 歌词来源与同步方式，例如「AMLL TTML · 逐字同步」
    @Published private(set) var badge: String = ""

    private var loadedTrackID: Int?
    private var loadToken = UUID()

    var isWordSynced: Bool { lines.contains { !$0.words.isEmpty } }

    func load(for track: Track?, store: BaiduDriveStore) async {
        guard let track else {
            lines = []; state = .empty; loadedTrackID = nil; badge = ""
            return
        }
        if loadedTrackID == track.id, state == .loaded || state == .empty { return }
        loadedTrackID = track.id
        let token = UUID()
        loadToken = token
        lines = []; badge = ""; state = .loading

        // 1) 网盘同目录同名 .lrc（用户自己的歌词优先）
        if let song = store.song(forTrackID: track.id), let raw = await store.lrcText(for: song) {
            let parsed = Self.parse(text: raw)
            let kept = Self.removingTitleHeaders(parsed.lines, track: track)
            if !kept.isEmpty, loadToken == token {
                lines = kept
                state = .loaded
                badge = "网盘歌词 · \(parsed.wordSynced ? "逐字同步" : "逐行同步")"
                return
            }
        }

        // 2) 智能匹配：AMLL TTML 逐字歌词（按网易云 / QQ 歌曲 ID）
        if let ttml = await TVMediaService.amllTTML(title: track.name, artist: track.artistNames),
           loadToken == token {
            let parsed = Self.parse(text: ttml)
            let kept = Self.removingTitleHeaders(parsed.lines, track: track)
            if !kept.isEmpty {
                lines = kept
                state = .loaded
                badge = "AMLL TTML · \(parsed.wordSynced ? "逐字同步" : "逐行同步")"
                return
            }
        }

        // 3) 多源回退：LRC 逐行
        let hit = await TVMediaService.lyrics(title: track.name, artist: track.artistNames)
        guard loadToken == token else { return }
        if let hit {
            let parsed = Self.parse(text: hit.value)
            let kept = Self.removingTitleHeaders(parsed.lines, track: track)
            if !kept.isEmpty {
                lines = kept
                state = .loaded
                badge = "\(hit.provider) · \(parsed.wordSynced ? "逐字同步" : "逐行同步")"
                return
            }
        }
        lines = []
        state = .empty
        badge = ""
    }

    func currentIndex(at time: TimeInterval) -> Int? {
        guard let first = lines.first else { return nil }
        // 前奏阶段（还没到第一句歌词）不选中任何行
        guard time + 0.15 >= first.time else { return nil }
        var result = 0
        for (index, line) in lines.enumerated() {
            if line.time <= time + 0.15 { result = index } else { break }
        }
        return result
    }

    /// 当前行的显示进度 0...1：逐字歌词按音节时间累加，逐行歌词按行时间区间估算。
    func revealFraction(for line: TVLyricLine, at time: TimeInterval, nextTime: TimeInterval?) -> Double {
        if !line.words.isEmpty {
            let total = line.words.reduce(0.0) { $0 + Double(max(1, $1.text.count)) }
            guard total > 0 else { return 0 }
            var done = 0.0
            for word in line.words {
                if time >= word.end {
                    done += Double(max(1, word.text.count))
                    continue
                }
                if time > word.start, word.end > word.start {
                    done += Double(max(1, word.text.count)) * min(1, max(0, (time - word.start) / (word.end - word.start)))
                }
                break
            }
            return min(1, max(0, done / total))
        }
        let start = line.time
        let end: TimeInterval = {
            if let nextTime { return max(nextTime, start + 0.4) }
            if let endTime = line.endTime { return max(endTime, start + 0.4) }
            return start + 8
        }()
        guard end > start else { return time >= start ? 1 : 0 }
        return min(1, max(0, (time - start) / (end - start)))
    }

    // MARK: 解析

    /// 自动识别 TTML / LRC / YRC 并转成统一模型；逐行歌词会过滤作词、作曲、版权声明等非演唱行。
    static func parse(text raw: String) -> (lines: [TVLyricLine], wordSynced: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], false) }

        // AMLL TTML（逐字同步，含翻译/罗马音/对唱标注）
        if trimmed.contains("<tt") || trimmed.contains("<tt:tt") {
            let timed = TTMLLyricParser.parse(trimmed)
            let converted = convert(timed)
            if !converted.isEmpty { return (converted, converted.contains { !$0.words.isEmpty }) }
        }

        // YRC 逐字（LRC 时间轴 + 逐字括号）
        if trimmed.range(of: #"\[\d+,\d+\]\("#, options: .regularExpression) != nil {
            let timed = TimedLyricParser.parseYRC(trimmed)
            let converted = convert(timed)
            if !converted.isEmpty { return (converted, converted.contains { !$0.words.isEmpty }) }
        }

        // 标准 LRC：先剔除作词/作曲/编曲/制作人/版权声明等冗余行
        let cleaned = LyricsParser.removingCredits(fromLRC: trimmed)
        let timed = TimedLyricParser.parseLRC(cleaned)
        let converted = convert(timed)
        if !converted.isEmpty { return (converted, converted.contains { !$0.words.isEmpty }) }

        // 编辑过的 LRC 若被误删光了，退回不过滤的版本
        let fallback = convert(TimedLyricParser.parseLRC(trimmed))
        return (fallback, fallback.contains { !$0.words.isEmpty })
    }

    /// 去掉 QQ / 酷狗歌词开头的「歌名 - 歌手」标题行（不是演唱内容）
    private static func removingTitleHeaders(_ lines: [TVLyricLine], track: Track) -> [TVLyricLine] {
        let kept = lines.filter { !LyricsParser.isTitleHeader($0.text, track: track) }
        guard kept.count != lines.count else { return lines }
        return kept.enumerated().map { index, line in
            TVLyricLine(id: index, time: line.time, endTime: line.endTime,
                        text: line.text, words: line.words, translation: line.translation)
        }
    }

    private static func convert(_ timed: [TimedLyricLine]) -> [TVLyricLine] {
        var result: [TVLyricLine] = []
        for line in timed {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let words: [TVLyricWord] = line.syllables.map { syllable in
                TVLyricWord(text: syllable.text, start: syllable.startTime, end: syllable.endTime)
            }
            let translation = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(TVLyricLine(
                id: result.count,
                time: line.time,
                endTime: line.duration.map { line.time + $0 },
                text: text,
                words: words,
                translation: (translation?.isEmpty ?? true) ? nil : translation
            ))
        }
        return result
    }
}
#endif
