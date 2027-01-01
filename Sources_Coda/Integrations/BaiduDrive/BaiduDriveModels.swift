import Foundation

/// 百度网盘开放平台接入的通用错误
enum BaiduDriveError: LocalizedError {
    case badResponse(String)
    case notLoggedIn

    var errorDescription: String? {
        switch self {
        case .badResponse(let text): return text
        case .notLoggedIn: return "请先在设置中完成百度网盘扫码授权"
        }
    }
}

/// 百度开放平台 OAuth 令牌（仅保存在本机 Keychain）
struct BaiduToken: Codable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date

    var isExpiredSoon: Bool { expiresAt.timeIntervalSinceNow < 300 }
}

/// xpan 列目录返回的条目
struct BaiduCloudItem: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let isDir: Bool
    let size: Int64
    let thumbnail: String?

    var displaySize: String {
        if isDir { return "文件夹" }
        if size < 1024 { return "\(size) B" }
        if size < 1024 * 1024 { return String(format: "%.1f KB", Double(size) / 1024) }
        return String(format: "%.1f MB", Double(size) / (1024 * 1024))
    }
}

/// 用户选定的音乐目录
struct BaiduMusicFolder: Codable, Identifiable, Hashable {
    let id: String
    let path: String
    let name: String
}

/// 扫描出的音频文件
struct BaiduSong: Codable, Identifiable, Hashable {
    let fsID: String
    let path: String
    let name: String
    let artist: String
    let album: String
    let durationMS: Int
    let thumbnailURL: String?
    /// 同目录下同名 .lrc 歌词文件的 fs_id（存在时优先本地歌词）
    var lrcFsID: String?

    var id: String { fsID }

    /// 映射到 Coda 的统一 Track 主键：高位区间，避免与在线平台歌曲 ID 冲突
    var trackID: Int {
        let hash = fnv1a64(fsID)
        return Int(bitPattern: UInt(hash & 0x0FFF_FFFF_FFFF_FFFF) | (1 << 60))
    }

    private func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// 封面地址：优先网盘缩略图，其次公开封面接口（直接返回图片）
    var coverURLString: String? {
        if let thumbnailURL, !thumbnailURL.isEmpty { return thumbnailURL }
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var comps = URLComponents(string: "https://api.lrc.cx/cover")
        var items: [URLQueryItem] = [URLQueryItem(name: "title", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist", value: artist)) }
        comps?.queryItems = items
        return comps?.url?.absoluteString
    }

    /// 转为 Coda 原生 Track，直接复用播放队列、歌词、封面与 now playing 链路
    func makeTrack() -> Track {
        Track(baiduSong: self)
    }

    /// 从网盘文件名解析「歌手 - 歌名」，失败则整段作为歌名
    static func parse(fileName: String, album: String, thumbnail: String?) -> BaiduSong {
        let base = (fileName as NSString).deletingPathExtension
        var artist = ""
        var title = base
        let separators = [" - ", "—", " – ", "_"]
        for sep in separators {
            if let range = base.range(of: sep), range.lowerBound > base.startIndex {
                let left = String(base[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(base[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty && !right.isEmpty {
                    artist = left
                    title = right
                    break
                }
            }
        }
        // 去掉常见的音质/序号前缀
        if title.hasPrefix(".") { title.removeFirst() }
        return BaiduSong(
            fsID: "",
            path: "",
            name: title.isEmpty ? base : title,
            artist: artist,
            album: album,
            durationMS: 0,
            thumbnailURL: thumbnail,
            lrcFsID: nil
        )
    }
}

extension Track {
    init(baiduSong: BaiduSong) {
        id = baiduSong.trackID
        name = baiduSong.name
        platformSong = nil
        artists = baiduSong.artist.isEmpty ? [] : [ArtistRef(id: 0, name: baiduSong.artist)]
        album = AlbumRef(id: 0, name: baiduSong.album, picUrl: baiduSong.coverURLString)
        durationMS = baiduSong.durationMS
        alias = []
        transNames = []
        fee = 0
        mvID = 0
        trackNo = 0
        disc = nil
        noCopyright = false
        isCloud = false
        embeddedPrivilege = nil
    }
}

/// 百度网盘流式播放支持的音频格式
enum BaiduAudioFormat {
    static let extensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "alac", "ogg", "opus", "aiff", "aif", "mp2", "m4b", "ape", "wma"
    ]

    static func isAudio(_ fileName: String) -> Bool {
        extensions.contains((fileName as NSString).pathExtension.lowercased())
    }
}
