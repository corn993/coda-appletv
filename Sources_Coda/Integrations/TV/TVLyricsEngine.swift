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

        // CI 截图用的双语歌词样例（CODA_TV_LYRIC_FIXTURE=1 时生效，不影响正常使用）
        if ProcessInfo.processInfo.environment["CODA_TV_LYRIC_FIXTURE"] == "1" {
            let fixture = Self.parse(text: Self.bilingualFixture)
            lines = fixture.lines
            state = .loaded
            badge = "示例 · \(fixture.wordSynced ? "逐字同步" : "逐行同步")"
            return
        }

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

        // 3) 多源回退：LRC 逐行（同时带回 tlyric / trans 译文）
        if let result = await TVMediaService.lyricsWithTranslation(title: track.name, artist: track.artistNames) {
            guard loadToken == token else { return }
            let parsed = Self.parse(text: result.hit.value, translationLRC: result.translation ?? "")
            let kept = Self.removingTitleHeaders(parsed.lines, track: track)
            if !kept.isEmpty {
                lines = kept
                state = .loaded
                badge = "\(result.hit.provider) · \(parsed.wordSynced ? "逐字同步" : "逐行同步")"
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
    /// `translationLRC` 为独立的译文歌词（tlyric / trans），按时间戳挂到对应原文行；
    /// 若没有独立译文但原文行里同时混有原文与译文（双语歌词写在同一行），则拆成原文行 + 译文行。
    static func parse(text raw: String, translationLRC: String = "") -> (lines: [TVLyricLine], wordSynced: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], false) }

        // AMLL TTML（逐字同步，含翻译/罗马音/对唱标注）
        if trimmed.contains("<tt") || trimmed.contains("<tt:tt") {
            let timed = TTMLLyricParser.parse(trimmed)
            let converted = convert(timed)
            if !converted.isEmpty { return finalize(converted, translationLRC: translationLRC) }
        }

        // YRC 逐字（LRC 时间轴 + 逐字括号）
        if trimmed.range(of: #"\[\d+,\d+\]\("#, options: .regularExpression) != nil {
            let timed = TimedLyricParser.parseYRC(trimmed)
            let converted = convert(timed)
            if !converted.isEmpty { return finalize(converted, translationLRC: translationLRC) }
        }

        // 标准 LRC：先剔除作词/作曲/编曲/制作人/版权声明等冗余行
        let cleaned = LyricsParser.removingCredits(fromLRC: trimmed)
        let timed = TimedLyricParser.parseLRC(cleaned)
        let converted = convert(timed)
        if !converted.isEmpty { return finalize(converted, translationLRC: translationLRC) }

        // 编辑过的 LRC 若被误删光了，退回不过滤的版本
        let fallback = convert(TimedLyricParser.parseLRC(trimmed))
        return finalize(fallback, translationLRC: translationLRC)
    }

    // MARK: 译文处理

    /// 挂译文 + 拆分同一行里的双语原文
    private static func finalize(_ lines: [TVLyricLine], translationLRC: String) -> (lines: [TVLyricLine], wordSynced: Bool) {
        let attached = attachTranslations(to: lines, lrc: translationLRC)
        let split = attached.map { line -> TVLyricLine in
            guard line.translation == nil, line.words.isEmpty,
                  let parts = splitInlineBilingual(line.text) else { return line }
            return TVLyricLine(id: line.id, time: line.time, endTime: line.endTime,
                               text: parts.main, words: line.words, translation: parts.translation)
        }
        return (split, split.contains { !$0.words.isEmpty })
    }

    /// 独立译文歌词（[mm:ss.xx]译文）按时间就近（±0.35s）挂到原文行上
    private static func attachTranslations(to lines: [TVLyricLine], lrc: String) -> [TVLyricLine] {
        let raw = lrc.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return lines }
        let pairs = LyricsParser.parseLRC(raw)
        guard !pairs.isEmpty else { return lines }
        return lines.map { line in
            guard line.translation == nil else { return line }
            var best: (text: String, gap: TimeInterval)?
            for pair in pairs {
                let gap = abs(pair.time - line.time)
                if gap <= 0.35, best == nil || gap < best!.gap { best = (pair.text, gap) }
            }
            guard let match = best?.text.trimmingCharacters(in: .whitespacesAndNewlines),
                  !match.isEmpty, match != line.text else { return line }
            return TVLyricLine(id: line.id, time: line.time, endTime: line.endTime,
                               text: line.text, words: line.words, translation: match)
        }
    }

    /// CI 预览：带冗余署名行、英文原文 + 中文译文同行的双语 LRC，用来验证译文另起一行与作词作曲过滤
    static let bilingualFixture = """
    [00:00.00]作词 : Sia
    [00:00.20]作曲 : Sia
    [00:00.40]制作人 : Greg Kurstin
    [00:29.00]Have I the courage to change today? 我今天能否鼓起勇气 选择改变
    [00:33.00]You're not alone in all this 这一切你不必独自承担
    [00:37.00]I promise 我保证 你并不孤单
    [00:41.00]Standing together we can do anything 站在一起 我们便无所不能
    [00:45.00]You're not alone in all this 这一切你不必独自承担
    """

    /// 双语歌词写在同一行时（例如 "Have I the courage to change today? 我今天能否鼓起勇气 选择改变"），
    /// 按空白切分并在语种切换处拆成 原文 + 译文 两段。
    static func splitInlineBilingual(_ text: String) -> (main: String, translation: String)? {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 2 else { return nil }
        func hasCJK(_ token: String) -> Bool {
            token.unicodeScalars.contains { scalar in
                (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
                    || (0x3040...0x30FF).contains(scalar.value) || (0xAC00...0xD7AF).contains(scalar.value)
            }
        }
        func hasLatin(_ token: String) -> Bool {
            token.unicodeScalars.contains { (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value) }
        }
        for index in 1..<tokens.count {
            let head = Array(tokens[..<index])
            let tail = Array(tokens[index...])
            // 拉丁原文在前、东亚文字译文在后（英文歌最常见）
            let headLatin = head.contains(where: hasLatin) && !head.contains(where: hasCJK)
            let tailCJK = tail.allSatisfy(hasCJK)
            if headLatin, tailCJK {
                let main = head.joined(separator: " ")
                let translation = tail.joined(separator: " ")
                if main.count >= 2, translation.count >= 2 { return (main, translation) }
            }
            // 中文原文在前、英文译文在后（要求译文至少两个单词，避免把句尾的 "Baby" 之类误拆）
            let headCJK = head.allSatisfy(hasCJK)
            let tailLatin = tail.contains(where: hasLatin) && !tail.contains(where: hasCJK)
            if headCJK, tailLatin, tail.count >= 2 {
                let main = head.joined(separator: " ")
                let translation = tail.joined(separator: " ")
                if main.count >= 2, translation.count >= 2 { return (main, translation) }
            }
        }
        return nil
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
