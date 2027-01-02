import Foundation
import Security

/// Keychain 持久化（仅存百度开放平台 token，不写入 UserDefaults）
private enum BaiduKeychain {
    static let service = "com.cloudmusictv.baidu.drive"
    static let account = "open-platform-token"

    static func load() -> BaiduToken? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(BaiduToken.self, from: data)
    }

    static func save(_ token: BaiduToken) {
        guard let data = try? JSONEncoder().encode(token) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// 百度网盘曲库状态：账号、音乐目录、扫描出的歌曲与播放直链缓存
@MainActor
final class BaiduDriveStore: ObservableObject {
    static let shared = BaiduDriveStore()

    @Published private(set) var token: BaiduToken?
    @Published private(set) var folders: [BaiduMusicFolder] = []
    @Published private(set) var songs: [BaiduSong] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastScannedAt: Date?

    private let foldersKey = "com.cloudmusictv.baidu.folders"
    private let songsCacheURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("CodaTV", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("baidu_songs.json")
    }()
    private var streamCache: [Int: (url: URL, expires: Date)] = [:]
    private var lrcCache: [String: String] = [:]
    private var scanTask: Task<Void, Never>?

    private init() {
        token = BaiduKeychain.load()
        if let data = UserDefaults.standard.data(forKey: foldersKey),
           let saved = try? JSONDecoder().decode([BaiduMusicFolder].self, from: data) {
            folders = saved
        }
        if let data = try? Data(contentsOf: songsCacheURL),
           let cached = try? JSONDecoder().decode([BaiduSong].self, from: data) {
            songs = cached
        }
        #if os(tvOS)
        if songs.isEmpty, ProcessInfo.processInfo.environment["CODA_TV_DEMO"] == "1" {
            songs = TVDemo.songs
        }
        if ProcessInfo.processInfo.environment["CODA_TV_BAIDU_PREVIEW"] == "1" {
            // 仅用于模拟器截图 / CI：伪造已授权 + 已绑定目录状态，不写 Keychain、不发起网络扫描
            token = BaiduToken(accessToken: "preview", refreshToken: "preview",
                               expiresAt: Date().addingTimeInterval(3600))
            folders = [
                BaiduMusicFolder(id: "preview-folder-1", path: "/音乐/华语流行", name: "华语流行"),
                BaiduMusicFolder(id: "preview-folder-2", path: "/音乐/无损收藏", name: "无损收藏")
            ]
        }
        #endif
        if token != nil && !folders.isEmpty,
           ProcessInfo.processInfo.environment["CODA_TV_BAIDU_PREVIEW"] != "1" {
            Task { await rescan() }
        }
    }

    var isSignedIn: Bool { token != nil && !(token?.accessToken.isEmpty ?? true) }

    /// 全部歌曲映射成 Coda 原生 Track（供播放队列与界面使用）
    var tracks: [Track] { songs.map { $0.makeTrack() } }

    func song(forTrackID id: Int) -> BaiduSong? {
        songs.first { $0.trackID == id }
    }

    func applyToken(_ response: BaiduOpenPlatform.TokenResponse) {
        let token = BaiduToken(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(max(60, response.expiresIn - 60)))
        )
        self.token = token
        BaiduKeychain.save(token)
        lastError = nil
    }

    func signOut() {
        token = nil
        songs = []
        streamCache.removeAll()
        lrcCache.removeAll()
        scanTask?.cancel()
        isScanning = false
        BaiduKeychain.clear()
        try? FileManager.default.removeItem(at: songsCacheURL)
    }

    private func saveFolders() {
        if let data = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(data, forKey: foldersKey)
        }
    }

    private func saveSongsCache() {
        if let data = try? JSONEncoder().encode(songs) {
            try? data.write(to: songsCacheURL, options: .atomic)
        }
    }

    func addFolder(_ item: BaiduCloudItem) {
        guard !folders.contains(where: { $0.path == item.path }) else { return }
        folders.append(BaiduMusicFolder(id: item.id, path: item.path, name: item.name))
        saveFolders()
        Task { await rescan() }
    }

    func removeFolder(_ folder: BaiduMusicFolder) {
        folders.removeAll { $0.path == folder.path }
        saveFolders()
        Task { await rescan() }
    }

    /// 确保 access_token 有效（过期前自动刷新）
    func validAccessToken() async throws -> String {
        guard var current = token else { throw BaiduDriveError.notLoggedIn }
        if current.refreshToken.contains("BDUSS=") {
            signOut()
            throw BaiduDriveError.badResponse("旧的网页登录凭据已失效，请重新扫码授权")
        }
        if !current.isExpiredSoon { return current.accessToken }
        do {
            let refreshed = try await BaiduOpenPlatform.refreshToken(current.refreshToken)
            current = BaiduToken(
                accessToken: refreshed.accessToken,
                refreshToken: refreshed.refreshToken.isEmpty ? current.refreshToken : refreshed.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(max(60, refreshed.expiresIn - 60)))
            )
            token = current
            BaiduKeychain.save(current)
            streamCache.removeAll()
            return current.accessToken
        } catch {
            // 刷新失败时先沿用已有 token，让后续接口给出真实错误
            return current.accessToken
        }
    }

    /// 列出指定目录（供设置页的目录选择器使用）
    func list(path: String) async throws -> [BaiduCloudItem] {
        let access = try await validAccessToken()
        return try await BaiduDriveAPI.list(path: path, accessToken: access)
    }

    /// 只扫描用户添加的音乐目录，绝不扫全盘
    func rescan() async {
        scanTask?.cancel()
        guard token != nil, !folders.isEmpty else {
            songs = []
            isScanning = false
            saveSongsCache()
            return
        }
        isScanning = true
        lastError = nil
        let task = Task { [weak self] in
            guard let self else { return }
            var found: [BaiduSong] = []
            var lrcFiles: [String: String] = [:]
            var seen = Set<String>()
            do {
                let access = try await self.validAccessToken()
                for folder in self.folders {
                    try Task.checkCancellation()
                    try await self.walk(path: folder.path, album: folder.name,
                                        accessToken: access, depth: 0,
                                        found: &found, seen: &seen, lrcFiles: &lrcFiles)
                }
                guard !Task.isCancelled else { return }
                for index in found.indices {
                    let base = ((found[index].path as NSString).lastPathComponent as NSString)
                        .deletingPathExtension
                        .lowercased()
                    if let lrcID = lrcFiles[base] {
                        found[index].lrcFsID = lrcID
                    }
                }
                found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                self.songs = found
                self.lastScannedAt = Date()
                self.saveSongsCache()
                self.lastError = found.isEmpty ? "已绑定目录中未找到音频文件（支持 mp3 / m4a / flac / wav 等）" : nil
            } catch {
                if !Task.isCancelled { self.lastError = error.localizedDescription }
            }
            self.isScanning = false
        }
        scanTask = task
        await task.value
    }

    private func walk(path: String, album: String, accessToken: String, depth: Int,
                      found: inout [BaiduSong], seen: inout Set<String>,
                      lrcFiles: inout [String: String]) async throws {
        guard depth < 8, found.count < 5000 else { return }
        let items = try await BaiduDriveAPI.list(path: path, accessToken: accessToken)
        for item in items {
            try Task.checkCancellation()
            if item.isDir {
                try await walk(path: item.path, album: item.name, accessToken: accessToken,
                               depth: depth + 1, found: &found, seen: &seen, lrcFiles: &lrcFiles)
            } else if (item.name as NSString).pathExtension.lowercased() == "lrc" {
                let base = ((item.name as NSString).deletingPathExtension).lowercased()
                lrcFiles[base] = item.id
            } else if BaiduAudioFormat.isAudio(item.name), !seen.contains(item.id) {
                seen.insert(item.id)
                let parsed = BaiduSong.parse(fileName: item.name, album: album, thumbnail: item.thumbnail)
                let song = BaiduSong(fsID: item.id, path: item.path, name: parsed.name,
                                     artist: parsed.artist, album: parsed.album,
                                     durationMS: 0, thumbnailURL: parsed.thumbnailURL,
                                     lrcFsID: nil)
                found.append(song)
            }
        }
    }

    /// 播放时解析 dlink：带缓存、过期自动重取，绕过 Coda 的在线音源匹配
    func streamURL(for track: Track) async -> URL? {
        guard isSignedIn, let song = songs.first(where: { $0.trackID == track.id }) else { return nil }
        if let cached = streamCache[track.id], cached.expires.timeIntervalSinceNow > 60 {
            return cached.url
        }
        do {
            let access = try await validAccessToken()
            let url = try await BaiduDriveAPI.streamURL(fsID: song.fsID, accessToken: access)
            streamCache[track.id] = (url, Date().addingTimeInterval(6 * 3600))
            return url
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// 读取网盘内同名 .lrc 歌词文本（带内存缓存）
    func lrcText(for song: BaiduSong) async -> String? {
        guard let fsID = song.lrcFsID, !fsID.isEmpty else { return nil }
        if let cached = lrcCache[fsID] { return cached }
        do {
            let access = try await validAccessToken()
            let url = try await BaiduDriveAPI.streamURL(fsID: fsID, accessToken: access)
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue(BaiduOpenPlatform.downloadUA, forHTTPHeaderField: "User-Agent")
            request.setValue("https://pan.baidu.com/", forHTTPHeaderField: "Referer")
            let (data, _) = try await URLSession.shared.data(for: request)
            let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030) else { return nil }
            lrcCache[fsID] = text
            return text
        } catch {
            return nil
        }
    }
}
