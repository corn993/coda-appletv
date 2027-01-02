#if os(tvOS)
import Foundation
import SwiftUI
import MelismaKit
import MelismaFormats

/// 歌词加载与解析（MelismaKit 版）：
/// 1. 网盘同目录同名 `.lrc`；
/// 2. 智能匹配：网易云/QQ 歌曲 ID → AMLL TTML（AMLL TTML DB，逐字同步，含翻译/罗马音/对唱）；
/// 3. 多源回退：网易云 / QQ 音乐 / LrcCx / 自定义模板（逐行同步，可带独立译文轨）。
/// 所有文本统一交给 MelismaFormats 的 `LyricsPipeline(.playback)` 识别格式（TTML / LRC / YRC / QRC / LYS / LYL / LQE / KRC / SRT / WebVTT…），
/// 并完成时间修复、作词作曲/版权声明清洗、同时间戳双语折叠、译文轨合并、间奏截断，输出 `LyricsDocument`
/// 供 MelismaKit 的 Metal 歌词视图渲染（逐字扫亮、长音强调、对唱分列、Ruby、间奏三点、非焦点行景深模糊等）。
@MainActor
final class TVLyricsModel: ObservableObject {
    enum State: Equatable { case idle, loading, loaded, empty }

    @Published private(set) var document: LyricsDocument?
    @Published private(set) var state: State = .idle
    /// 歌词来源与同步方式，例如「AMLL TTML · 逐字同步」
    @Published private(set) var badge: String = ""

    private var loadedTrackID: Int?
    private var loadToken = UUID()

    var isWordSynced: Bool { document?.isWordTimed ?? false }

    func load(for track: Track?, store: BaiduDriveStore) async {
        guard let track else {
            document = nil; state = .empty; loadedTrackID = nil; badge = ""
            return
        }
        if loadedTrackID == track.id, state == .loaded || state == .empty { return }
        loadedTrackID = track.id
        let token = UUID()
        loadToken = token
        document = nil; badge = ""; state = .loading

        // CI 截图用的双语歌词样例（CODA_TV_LYRIC_FIXTURE=1 时生效，不影响正常使用）
        if ProcessInfo.processInfo.environment["CODA_TV_LYRIC_FIXTURE"] == "1" {
            let doc = Self.buildDocument(text: Self.bilingualFixture, title: track.name, artist: track.artistNames)
            guard loadToken == token else { return }
            document = doc
            state = doc == nil ? .empty : .loaded
            badge = "示例 · \(doc?.isWordTimed == true ? "逐字同步" : "逐行同步")"
            return
        }

        // 1) 网盘同目录同名 .lrc（用户自己的歌词优先）
        if let song = store.song(forTrackID: track.id), let raw = await store.lrcText(for: song) {
            if let doc = Self.buildDocument(text: raw, title: track.name, artist: track.artistNames),
               !doc.isEmpty, loadToken == token {
                document = doc
                state = .loaded
                badge = "网盘歌词 · \(doc.isWordTimed ? "逐字同步" : "逐行同步")"
                return
            }
        }

        // 2) 智能匹配：AMLL TTML 逐字歌词（按网易云 / QQ 歌曲 ID）
        if let ttml = await TVMediaService.amllTTML(title: track.name, artist: track.artistNames),
           loadToken == token {
            if let doc = Self.buildDocument(text: ttml, title: track.name, artist: track.artistNames),
               !doc.isEmpty {
                document = doc
                state = .loaded
                badge = "AMLL TTML · \(doc.isWordTimed ? "逐字同步" : "逐行同步")"
                return
            }
        }

        // 3) 多源回退：LRC 逐行（同时带回 tlyric / trans 译文）
        if let result = await TVMediaService.lyricsWithTranslation(title: track.name, artist: track.artistNames) {
            guard loadToken == token else { return }
            if let doc = Self.buildDocument(text: result.hit.value,
                                            translation: result.translation ?? "",
                                            title: track.name,
                                            artist: track.artistNames),
               !doc.isEmpty {
                document = doc
                state = .loaded
                badge = "\(result.hit.provider) · \(doc.isWordTimed ? "逐字同步" : "逐行同步")"
                return
            }
        }
        document = nil
        state = .empty
        badge = ""
    }

    // MARK: 构建 LyricsDocument

    /// 原始歌词文本 → `LyricsDocument`。`translation` 为独立的译文歌词（tlyric / trans）。
    /// 同句混排的双语行（例如 "I promise 我保证 你并不孤单"）会先拆成原文 + 译文两路再交给管线合并。
    static func buildDocument(text raw: String,
                              translation: String = "",
                              title: String? = nil,
                              artist: String? = nil) -> LyricsDocument? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var mainText = trimmed
        var sideText = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        let xmlOrWordTimed = trimmed.contains("<tt")
            || trimmed.range(of: #"\[\d+,\d+\]\("#, options: .regularExpression) != nil
        if sideText.isEmpty, !xmlOrWordTimed {
            let split = splitInlineBilingualLRC(trimmed)
            mainText = split.main
            sideText = split.translation
        }

        var clean = LyricsCleanOptions.playback
        clean.trackTitleHint = title
        clean.trackArtistHint = artist
        let configuration = LyricsPipelineConfiguration(parse: LyricsParseOptions(), repair: .standard, clean: clean)

        var sideTracks: [LyricsSideTrackInput] = []
        if !sideText.isEmpty {
            sideTracks.append(
                LyricsSideTrackInput(source: .text(sideText),
                                     mergeOptions: LyricsTrackMergeOptions(role: .translation))
            )
        }

        do {
            let result = try LyricsPipeline(configuration).process(mainText, sideTracks: sideTracks)
            if case .lyrics(let document) = result.content { return document }
            return nil
        } catch {
            return nil
        }
    }

    /// 把 LRC 中「原文 + 译文」写在同一行的歌词拆成主轨与译文轨（都保留原时间标签）。
    /// 无法拆分或没有可拆分的行时原样返回主轨。
    static func splitInlineBilingualLRC(_ lrc: String) -> (main: String, translation: String) {
        guard let regex = try? NSRegularExpression(pattern: #"^(?:\[[0-9]{1,3}:[0-9]{1,2}(?:[.:][0-9]{1,3})?\])+"#) else {
            return (lrc, "")
        }
        var mainLines: [String] = []
        var translationLines: [String] = []
        var didSplit = false
        for line in lrc.components(separatedBy: .newlines) {
            let ns = line as NSString
            guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
                mainLines.append(line)
                continue
            }
            let tags = ns.substring(with: match.range)
            let content = ns.substring(from: match.range.length).trimmingCharacters(in: .whitespaces)
            if let parts = splitInlineBilingual(content) {
                mainLines.append("\(tags)\(parts.main)")
                translationLines.append("\(tags)\(parts.translation)")
                didSplit = true
            } else {
                mainLines.append(line)
            }
        }
        guard didSplit else { return (lrc, "") }
        return (mainLines.joined(separator: "\n"), translationLines.joined(separator: "\n"))
    }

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
}
#endif
