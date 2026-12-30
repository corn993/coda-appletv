import Foundation

/// 百度网盘开放平台 xpan 官方接口直连
enum BaiduDriveAPI {
    private static let pcUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    private static let session = URLSession(configuration: .default)

    private static func intValue(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    /// 分页列出目录内容：GET /rest/2.0/xpan/file?method=list
    static func list(path: String, accessToken: String) async throws -> [BaiduCloudItem] {
        let limit = 1000
        var result: [BaiduCloudItem] = []
        var start = 0
        while true {
            var comps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")!
            comps.queryItems = [
                URLQueryItem(name: "method", value: "list"),
                URLQueryItem(name: "access_token", value: accessToken),
                URLQueryItem(name: "dir", value: path),
                URLQueryItem(name: "order", value: "name"),
                URLQueryItem(name: "desc", value: "0"),
                URLQueryItem(name: "start", value: String(start)),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "web", value: "1")
            ]
            var req = URLRequest(url: comps.url!)
            req.timeoutInterval = 25
            req.setValue(pcUA, forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let errno = intValue(obj["errno"]), errno != 0 {
                throw BaiduDriveError.badResponse("百度列目录 errno=\(errno) \(obj["errmsg"] ?? "")（HTTP \(status)），请重新扫码授权")
            }
            let list = obj["list"] as? [[String: Any]] ?? []
            for f in list {
                let name = (f["server_filename"] as? String) ?? (f["filename"] as? String) ?? ""
                let fpath = f["path"] as? String ?? ""
                let isDir = intValue(f["isdir"]) == 1
                let size = (f["size"] as? NSNumber)?.int64Value ?? 0
                let fsid = "\(f["fs_id"] ?? fpath)"
                let thumbs = f["thumbs"] as? [String: Any]
                let thumb = (thumbs?["url3"] as? String)
                    ?? (thumbs?["url2"] as? String)
                    ?? (thumbs?["url1"] as? String)
                result.append(BaiduCloudItem(
                    id: fsid, name: name, path: fpath, isDir: isDir, size: size, thumbnail: thumb
                ))
            }
            if list.count < limit { break }
            start += list.count
            if start > 10000 { break }
        }
        return result
    }

    /// 获取音频 dlink 并拼接 access_token（百度下载直链必须带 token，否则 403）
    static func streamURL(fsID: String, accessToken: String) async throws -> URL {
        var comps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia")!
        comps.queryItems = [
            URLQueryItem(name: "method", value: "filemetas"),
            URLQueryItem(name: "access_token", value: accessToken),
            URLQueryItem(name: "fsids", value: "[\(fsID)]"),
            URLQueryItem(name: "thumb", value: "0"),
            URLQueryItem(name: "dlink", value: "1"),
            URLQueryItem(name: "extra", value: "0")
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        req.setValue(BaiduOpenPlatform.downloadUA, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let errno = intValue(obj["errno"]), errno != 0 {
            throw BaiduDriveError.badResponse("百度获取直链 errno=\(errno) \(obj["errmsg"] ?? "")（HTTP \(status)）")
        }
        guard let list = obj["list"] as? [[String: Any]],
              let dlink = list.first?["dlink"] as? String, !dlink.isEmpty,
              var urlComps = URLComponents(string: dlink) else {
            throw BaiduDriveError.badResponse("百度未返回下载直链")
        }
        var items = urlComps.queryItems ?? []
        if !items.contains(where: { $0.name == "access_token" }) {
            items.append(URLQueryItem(name: "access_token", value: accessToken))
            urlComps.queryItems = items
        }
        guard let finalURL = urlComps.url else {
            throw BaiduDriveError.badResponse("下载直链构造失败")
        }
        return finalURL
    }
}
