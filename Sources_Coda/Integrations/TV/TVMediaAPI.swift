#if os(tvOS)
import Foundation

// MARK: - 配置（持久化在 UserDefaults）

/// 歌词 / 封面在线 API 配置。内置源可开关，自定义源按模板拼接 URL。
struct TVMediaAPIConfig: Equatable {
    var netease: Bool = true
    var qq: Bool = true
    var lrccx: Bool = true
    var itunes: Bool = true
    /// 自定义歌词 API 模板，支持占位符 {title} {artist} {query}；为空表示不启用
    var customLyrics: String = ""
    /// 自定义封面 API 模板，支持占位符 {title} {artist} {query}；为空表示不启用
    var customCover: String = ""

    private static let kNetEase = "tv.media.lyrics.netease"
    private static let kQQ = "tv.media.lyrics.qq"
    private static let kLrcCx = "tv.media.lyrics.lrccx"
    private static let kITunes = "tv.media.cover.itunes"
    private static let kCustomLyrics = "tv.media.lyrics.custom"
    private static let kCustomCover = "tv.media.cover.custom"

    static var current: TVMediaAPIConfig {
        let d = UserDefaults.standard
        var c = TVMediaAPIConfig()
        c.netease = d.object(forKey: kNetEase) as? Bool ?? true
        c.qq = d.object(forKey: kQQ) as? Bool ?? true
        c.lrccx = d.object(forKey: kLrcCx) as? Bool ?? true
        c.itunes = d.object(forKey: kITunes) as? Bool ?? true
        c.customLyrics = d.string(forKey: kCustomLyrics) ?? ""
        c.customCover = d.string(forKey: kCustomCover) ?? ""
        return c
    }

    func save() {
        let d = UserDefaults.standard
        d.set(netease, forKey: Self.kNetEase)
        d.set(qq, forKey: Self.kQQ)
        d.set(lrccx, forKey: Self.kLrcCx)
        d.set(itunes, forKey: Self.kITunes)
        d.set(customLyrics.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.kCustomLyrics)
        d.set(customCover.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.kCustomCover)
    }

    var hasCustomLyrics: Bool { !customLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasCustomCover: Bool { !customCover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var lyricsChainDescription: String {
        var parts = ["网盘同目录 .lrc"]
        if netease { parts.append("网易云音乐") }
        if qq { parts.append("QQ 音乐") }
        if lrccx { parts.append("LrcCx") }
        if hasCustomLyrics { parts.append("自定义 API") }
        return parts.joined(separator: " → ")
    }

    var coverChainDescription: String {
        var parts = ["网盘缩略图"]
        if hasCustomCover { parts.append("自定义 API") }
        if netease { parts.append("网易云音乐") }
        if itunes { parts.append("iTunes") }
        if lrccx { parts.append("LrcCx") }
        return parts.joined(separator: " → ")
    }
}

// MARK: - 在线歌词 / 封面解析服务

enum TVMediaService {
    /// 结果附带命中的来源名称，便于设置页自检显示
    struct MediaHit<T> {
        let value: T
        let provider: String
    }

    // MARK: 歌词

    /// 按配置顺序依次尝试各歌词源，返回第一个有效的 LRC 文本
    static func lyrics(title: String, artist: String,
                       config: TVMediaAPIConfig = .current) async -> MediaHit<String>? {
        let t = clean(title)
        let a = clean(artist)
        guard !t.isEmpty else { return nil }

        if config.netease, let text = await neteaseLyrics(title: t, artist: a), looksLikeLRC(text) {
            return MediaHit(value: text, provider: "网易云音乐")
        }
        if config.qq, let text = await qqLyrics(title: t, artist: a), looksLikeLRC(text) {
            return MediaHit(value: text, provider: "QQ 音乐")
        }
        if config.lrccx, let text = await lrccxLyrics(title: t, artist: a) {
            return MediaHit(value: text, provider: "LrcCx")
        }
        if config.hasCustomLyrics, let text = await customLyrics(template: config.customLyrics, title: t, artist: a) {
            return MediaHit(value: text, provider: "自定义歌词 API")
        }
        return nil
    }

    /// 与原 `lyrics` 相同的优先级，但同时带回翻译歌词（网易云 tlyric、QQ trans）。
    /// 播放页用它把译文单独显示在原文下一行。
    static func lyricsWithTranslation(title: String, artist: String,
                                      config: TVMediaAPIConfig = .current) async -> (hit: MediaHit<String>, translation: String?)? {
        let t = clean(title)
        let a = clean(artist)
        guard !t.isEmpty else { return nil }

        if config.netease, let pair = await neteaseLyricsPair(title: t, artist: a), looksLikeLRC(pair.lyric) {
            return (MediaHit(value: pair.lyric, provider: "网易云音乐"), pair.translation)
        }
        if config.qq, let pair = await qqLyricsPair(title: t, artist: a), looksLikeLRC(pair.lyric) {
            return (MediaHit(value: pair.lyric, provider: "QQ 音乐"), pair.translation)
        }
        if config.lrccx, let text = await lrccxLyrics(title: t, artist: a) {
            return (MediaHit(value: text, provider: "LrcCx"), nil)
        }
        if config.hasCustomLyrics, let text = await customLyrics(template: config.customLyrics, title: t, artist: a) {
            return (MediaHit(value: text, provider: "自定义歌词 API"), nil)
        }
        return nil
    }

    // MARK: AMLL TTML（逐字同步歌词）

    /// 从 AMLL TTML DB（amll-ttml-db）按「歌名 + 歌手」智能匹配逐字同步歌词（TTML）。
    /// 先查本地缓存的索引（元数据 JSONL，含网易云 / QQ / Apple Music / Spotify ID），
    /// 命中后优先取平台目录下经审校的 TTML，其次取原始提交文件；索引不可用时退回按搜索到的歌曲 ID 直接取。
    static func amllTTML(title: String, artist: String,
                         config: TVMediaAPIConfig = .current) async -> String? {
        let t = clean(title)
        let a = clean(artist)
        guard !t.isEmpty else { return nil }
        let nTitle = normalize(t)
        let nArtist = normalize(a)

        if let entries = await AMLLLyricsIndex.shared.entries() {
            let candidates = entries.filter { entry in
                let nameOK = entry.musicNames.contains { name in
                    let n = normalize(name)
                    return !n.isEmpty && !nTitle.isEmpty && (n == nTitle || n.contains(nTitle) || nTitle.contains(n))
                }
                guard nameOK else { return false }
                guard !nArtist.isEmpty else { return true }
                if entry.artists.isEmpty { return true }
                return entry.artists.contains { name in
                    let n = normalize(name)
                    return !n.isEmpty && (n == nArtist || n.contains(nArtist) || nArtist.contains(n))
                }
            }
            for entry in candidates.prefix(3) {
                if let ttml = await amllFile(path: entry.path) { return ttml }
            }
            for entry in candidates.prefix(2) {
                if let ttml = await amllFile(path: "raw-lyrics/\(entry.rawLyricFile)") { return ttml }
            }
        }

        if config.netease, let song = await neteaseSearch(title: t, artist: a),
           let ttml = await amllFile(path: "ncm-lyrics/\(song.id).ttml") {
            return ttml
        }
        if config.qq, let song = await qqSearch(title: t, artist: a),
           let ttml = await amllFile(path: "qq-lyrics/\(song.id).ttml") {
            return ttml
        }
        return nil
    }

    private static func amllFile(path: String) async -> String? {
        let bases = [
            "https://amlldb.bikonoo.com/",
            "https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main/",
            "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/"
        ]
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        for base in bases {
            guard let url = URL(string: base + encoded) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            request.setValue("CodaTV/1.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8), text.contains("<tt") else { continue }
            return text
        }
        return nil
    }

    // MARK: 封面

    /// 按配置顺序依次尝试各封面源，返回第一个有效的图片地址
    static func coverURL(title: String, artist: String,
                         config: TVMediaAPIConfig = .current) async -> MediaHit<URL>? {
        let t = clean(title)
        let a = clean(artist)
        guard !t.isEmpty else { return nil }

        if config.hasCustomCover, let url = templateURL(config.customCover, title: t, artist: a),
           await verifyImage(url) {
            return MediaHit(value: url, provider: "自定义封面 API")
        }
        if config.netease, let url = await neteaseCover(title: t, artist: a), await verifyImage(url) {
            return MediaHit(value: url, provider: "网易云音乐")
        }
        if config.itunes, let url = await itunesCover(title: t, artist: a) {
            return MediaHit(value: url, provider: "iTunes")
        }
        if config.lrccx, let url = lrccxCoverURL(title: t, artist: a), await verifyImage(url) {
            return MediaHit(value: url, provider: "LrcCx")
        }
        return nil
    }

    // MARK: - 通用工具

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeURL(_ base: String, _ query: [String: String]) -> URL? {
        var comps = URLComponents(string: base)
        comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return comps?.url
    }

    private static func encodeComponent(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? text
    }

    /// 把模板中的 {title} {artist} {query} 替换为 URL 编码后的值
    static func templateURL(_ template: String, title: String, artist: String) -> URL? {
        let query = artist.isEmpty ? title : "\(title) \(artist)"
        let filled = template
            .replacingOccurrences(of: "{title}", with: encodeComponent(title))
            .replacingOccurrences(of: "{artist}", with: encodeComponent(artist))
            .replacingOccurrences(of: "{query}", with: encodeComponent(query))
        guard let url = URL(string: filled.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private static func fetch(_ url: URL, referer: String? = nil, timeout: TimeInterval = 8) async -> (Data, HTTPURLResponse)? {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        return (data, http)
    }

    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func verifyImage(_ url: URL) async -> Bool {
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 500 else { return false }
        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("image") { return true }
        let bytes = [UInt8](data.prefix(4))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8 { return true }
        if bytes.count >= 4, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return true }
        if bytes.count >= 4, bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46 { return true }
        return false
    }

    static func looksLikeLRC(_ text: String) -> Bool {
        guard text.contains("[") else { return false }
        return text.range(of: #"\[\d{1,3}:\d{1,2}"#, options: .regularExpression) != nil
    }

    // MARK: - 匹配打分

    private struct Candidate {
        let id: String
        let name: String
        let artists: [String]
    }

    /// 归一化：小写、去掉括号内容、只保留字母数字与汉字
    static func normalize(_ text: String) -> String {
        var t = text.lowercased()
        for pair in [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】"), ("《", "》"), ("<", ">")] {
            var guardCount = 0
            while guardCount < 6, let open = t.range(of: pair.0), let close = t.range(of: pair.1, range: open.upperBound..<t.endIndex) {
                t.removeSubrange(open.lowerBound..<close.upperBound)
                guardCount += 1
            }
        }
        var out = ""
        for scalar in t.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    private static func score(name: String, artists: [String], title: String, artist: String) -> Int {
        let nTitle = normalize(title)
        let nName = normalize(name)
        let nArtist = normalize(artist)
        var score = 0
        if !nTitle.isEmpty, !nName.isEmpty {
            if nName == nTitle { score += 3 }
            else if nName.contains(nTitle) || nTitle.contains(nName) { score += 2 }
        }
        if !nArtist.isEmpty {
            let cand = artists.map(normalize).filter { !$0.isEmpty }
            if cand.contains(where: { $0 == nArtist || $0.contains(nArtist) || (nArtist.contains($0) && $0.count >= 2) }) { score += 3 }
        }
        return score
    }

    private static func pick(_ candidates: [Candidate], title: String, artist: String) -> Candidate? {
        var best: (Candidate, Int)?
        for c in candidates {
            let s = score(name: c.name, artists: c.artists, title: title, artist: artist)
            if best == nil || s > best!.1 { best = (c, s) }
        }
        guard let best else { return nil }
        // 至少要命中歌名或歌手之一，避免拿到完全无关的歌曲
        if best.1 >= 2 { return best.0 }
        return candidates.count == 1 ? best.0 : nil
    }

    private static func stringList(_ any: Any?) -> [String] {
        if let list = any as? [String] { return list }
        if let list = any as? [[String: Any]] { return list.compactMap { $0["name"] as? String } }
        if let text = any as? String { return text.components(separatedBy: CharacterSet(charactersIn: "/、,&")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return []
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let v = any as? Int { return v }
        if let v = any as? NSNumber { return v.intValue }
        if let v = any as? String { return Int(v) }
        return nil
    }

    // MARK: - 网易云音乐

    private static func neteaseSearch(title: String, artist: String) async -> Candidate? {
        let q = artist.isEmpty ? title : "\(title) \(artist)"
        guard let url = makeURL("https://music.163.com/api/search/get/web",
                                ["s": q, "type": "1", "offset": "0", "limit": "10"]),
              let (data, _) = await fetch(url, referer: "https://music.163.com/"),
              let obj = json(data), let result = obj["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else { return nil }
        let candidates: [Candidate] = songs.compactMap { s in
            guard let id = intValue(s["id"]), let name = s["name"] as? String else { return nil }
            let artists = stringList(s["artists"])
            return Candidate(id: String(id), name: name, artists: artists)
        }
        return pick(candidates, title: title, artist: artist)
    }

    private static func neteaseLyrics(title: String, artist: String) async -> String? {
        await neteaseLyricsPair(title: title, artist: artist)?.lyric
    }

    /// 网易云歌词原文 + tlyric 译文（接口已带 tv=-1，译文在 tlyric.lyric）
    private static func neteaseLyricsPair(title: String, artist: String) async -> (lyric: String, translation: String?)? {
        guard let song = await neteaseSearch(title: title, artist: artist),
              let url = makeURL("https://music.163.com/api/song/lyric",
                                ["id": song.id, "lv": "1", "kv": "1", "tv": "-1"]),
              let (data, _) = await fetch(url, referer: "https://music.163.com/"),
              let obj = json(data) else { return nil }
        if (obj["nolyric"] as? Bool) == true || (obj["uncollected"] as? Bool) == true { return nil }
        guard let lrc = obj["lrc"] as? [String: Any], let lyric = lrc["lyric"] as? String, !lyric.isEmpty else { return nil }
        var translation: String?
        if let tl = obj["tlyric"] as? [String: Any], let text = tl["lyric"] as? String, looksLikeLRC(text) {
            translation = text
        }
        return (lyric, translation)
    }

    private static func neteaseCover(title: String, artist: String) async -> URL? {
        guard let song = await neteaseSearch(title: title, artist: artist),
              let url = makeURL("https://music.163.com/api/song/detail", ["id": song.id, "ids": "[\(song.id)]"]),
              let (data, _) = await fetch(url, referer: "https://music.163.com/"),
              let obj = json(data), let songs = obj["songs"] as? [[String: Any]],
              let album = songs.first?["album"] as? [String: Any],
              var pic = album["picUrl"] as? String, !pic.isEmpty else { return nil }
        if pic.hasPrefix("http://") { pic = "https://" + String(pic.dropFirst("http://".count)) }
        return URL(string: pic)
    }

    // MARK: - QQ 音乐（smartbox 找 songmid + lyric 接口取词）

    private static func qqSearch(title: String, artist: String) async -> Candidate? {
        let q = artist.isEmpty ? title : "\(title) \(artist)"
        guard let url = makeURL("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg", ["key": q, "format": "json"]),
              let (data, _) = await fetch(url, referer: "https://y.qq.com/"),
              let obj = json(data), let dataObj = obj["data"] as? [String: Any],
              let songObj = dataObj["song"] as? [String: Any],
              let items = songObj["itemlist"] as? [[String: Any]] else { return nil }
        let candidates: [Candidate] = items.compactMap { item in
            guard let mid = item["mid"] as? String, let name = item["name"] as? String else { return nil }
            return Candidate(id: mid, name: name, artists: stringList(item["singer"]))
        }
        return pick(candidates, title: title, artist: artist)
    }

    private static func qqLyrics(title: String, artist: String) async -> String? {
        await qqLyricsPair(title: title, artist: artist)?.lyric
    }

    /// QQ 音乐歌词原文 + trans 译文（nobase64=1 时两者均为明文 LRC）
    private static func qqLyricsPair(title: String, artist: String) async -> (lyric: String, translation: String?)? {
        guard let song = await qqSearch(title: title, artist: artist),
              let url = makeURL("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
                                ["songmid": song.id, "format": "json", "nobase64": "1", "g_tk": "5381"]),
              let (data, _) = await fetch(url, referer: "https://y.qq.com/portal/player.html"),
              let obj = json(data) else { return nil }
        if let code = intValue(obj["retcode"]), code != 0 { return nil }
        guard var lyric = obj["lyric"] as? String, !lyric.isEmpty else { return nil }
        lyric = decodeHTMLEntities(lyric)
        var translation: String?
        if let trans = obj["trans"] as? String, !trans.isEmpty {
            let decoded = decodeHTMLEntities(trans)
            if looksLikeLRC(decoded) { translation = decoded }
        }
        return (lyric, translation)
    }

    static func decodeHTMLEntities(_ text: String) -> String {
        var t = text
        for (k, v) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        guard t.contains("&#"), let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]{1,6});") else { return t }
        let ns = t as NSString
        let matches = regex.matches(in: t, range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            let radixFlag = ns.substring(with: m.range(at: 1)).lowercased()
            let digits = ns.substring(with: m.range(at: 2))
            let value = UInt32(digits, radix: radixFlag == "x" ? 16 : 10)
            if let value, let scalar = Unicode.Scalar(value) {
                t = (t as NSString).replacingCharacters(in: m.range, with: String(Character(scalar)))
            }
        }
        return t
    }

    // MARK: - LrcCx

    private static func lrccxLyrics(title: String, artist: String) async -> String? {
        guard let url = makeURL("https://api.lrc.cx/lyrics", ["title": title, "artist": artist]),
              let (data, _) = await fetch(url, timeout: 7) else { return nil }
        let text = String(data: data, encoding: .utf8) ?? ""
        return looksLikeLRC(text) ? text : nil
    }

    private static func lrccxCoverURL(title: String, artist: String) -> URL? {
        makeURL("https://api.lrc.cx/cover", ["title": title, "artist": artist])
    }

    // MARK: - 自定义 API

    private static func customLyrics(template: String, title: String, artist: String) async -> String? {
        guard let url = templateURL(template, title: title, artist: artist),
              let (data, _) = await fetch(url, timeout: 8) else { return nil }
        let text = String(data: data, encoding: .utf8) ?? ""
        return looksLikeLRC(text) ? text : nil
    }

    // MARK: - iTunes（海外曲库封面）

    private static func itunesCover(title: String, artist: String) async -> URL? {
        let q = artist.isEmpty ? title : "\(title) \(artist)"
        guard let url = makeURL("https://itunes.apple.com/search",
                                ["term": q, "media": "music", "entity": "song", "limit": "5"]),
              let (data, _) = await fetch(url, timeout: 8),
              let obj = json(data), let results = obj["results"] as? [[String: Any]], !results.isEmpty else { return nil }

        // 按歌名/歌手挑选最接近的一条
        var best: (String, Int)?
        for item in results {
            guard let art = item["artworkUrl100"] as? String else { continue }
            let s = score(name: item["trackName"] as? String ?? "",
                          artists: stringList(item["artistName"]),
                          title: title, artist: artist)
            if best == nil || s > best!.1 { best = (art, s) }
        }
        guard let art = best?.0 else { return nil }
        let large = art.replacingOccurrences(of: "100x100", with: "600x600")
        return URL(string: large)
    }
}

// MARK: - 封面前端解析缓存

/// 统一解析歌曲封面：网盘缩略图优先，其次按配置调用在线封面 API；结果做内存缓存与并发去重。
@MainActor
final class TVArtworkResolver {
    static let shared = TVArtworkResolver()

    private var resolved: [String: URL] = [:]
    private var failed: Set<String> = []
    private var inflight: [String: Task<URL?, Never>] = [:]

    private func key(_ title: String, _ artist: String) -> String {
        "\(title.lowercased())|\(artist.lowercased())"
    }

    func cachedURL(title: String, artist: String) -> URL? {
        resolved[key(title, artist)]
    }

    func resolvedURL(title: String, artist: String, thumbnail: String? = nil) async -> URL? {
        if let thumbnail, !thumbnail.isEmpty, let url = URL(string: thumbnail) { return url }
        let k = key(title, artist)
        if let url = resolved[k] { return url }
        if failed.contains(k) { return nil }
        if let existing = inflight[k] { return await existing.value }

        let task = Task<URL?, Never> {
            await TVMediaService.coverURL(title: title, artist: artist)?.value
        }
        inflight[k] = task
        let url = await task.value
        inflight[k] = nil
        if let url { resolved[k] = url } else { failed.insert(k) }
        return url
    }

    /// 设置变更（API 开关/自定义模板）后清空失败与成功缓存，让封面按新配置重新解析
    func invalidate() {
        resolved.removeAll()
        failed.removeAll()
    }
}

// MARK: - 返回键单次触发保护

/// tvOS 上在同一次 Menu 按压里切换页面时，新出现的视图可能再次收到该按压并触发它的 onExitCommand，
/// 造成「按一次返回退两级」（例如从设置子页直接退回桌面）。用时间窗保证一次按压只处理一次。
@MainActor
enum TVBackGuard {
    private static var lastHandled = Date.distantPast

    static func allow(interval: TimeInterval = 0.45) -> Bool {
        let now = Date()
        guard now.timeIntervalSince(lastHandled) > interval else { return false }
        lastHandled = now
        return true
    }
}
#endif
