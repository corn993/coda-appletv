import Foundation
import UIKit

/// 百度网盘开放平台官方 OAuth 设备码授权（TV 等弱输入设备标准流程）。
/// 不经过 OpenList、不依赖网页 Cookie、不需要回调服务器。
enum BaiduOpenPlatform {
    static let appKey = "41JPJMGBs3IWRff7pUhzlUGh9vyejq32"
    static let secretKey = "ye22x6zyu5BuaZTbu1bYvjOqtBoOyxc7"

    private static let scope = "basic,netdisk"
    private static let ua = "CodaTV/1.0 (tvOS)"
    static let downloadUA = "pan.baidu.com"

    struct DeviceCode: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationURL: String
        let qrcodeURL: String?
        let expiresIn: Int
        let interval: Int

        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case userCode = "user_code"
            case verificationURL = "verification_url"
            case qrcodeURL = "qrcode_url"
            case expiresIn = "expires_in"
            case interval
        }
    }

    struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Int

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
        }
    }

    /// 第 1 步：申请设备码 + 用户码 + 官方二维码
    static func requestDeviceCode() async throws -> DeviceCode {
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/device/code")!
        comps.queryItems = [
            URLQueryItem(name: "response_type", value: "device_code"),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "scope", value: scope)
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BaiduDriveError.badResponse("百度开放平台设备码接口 HTTP \(status)")
        }
        if let error = obj["error"] as? String {
            throw BaiduDriveError.badResponse("百度设备码失败：\(error) \(obj["error_description"] ?? "")")
        }
        guard let device = try? JSONDecoder().decode(DeviceCode.self, from: data) else {
            throw BaiduDriveError.badResponse("百度设备码响应异常")
        }
        return device
    }

    /// 下载官方二维码；失败时用 CoreImage 本地编码授权链接作为兜底
    static func fetchQRImage(device: DeviceCode) async -> UIImage? {
        if let urlString = device.qrcodeURL, !urlString.isEmpty {
            for text in [urlString, urlString.replacingOccurrences(of: "http://", with: "https://")] {
                guard let url = URL(string: text) else { continue }
                var req = URLRequest(url: url)
                req.timeoutInterval = 15
                req.setValue(ua, forHTTPHeaderField: "User-Agent")
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   let image = UIImage(data: data) {
                    return image
                }
            }
        }
        let verify = device.verificationURL.isEmpty ? "https://openapi.baidu.com/device" : device.verificationURL
        let link = verify + (verify.contains("?") ? "&" : "?") + "code=\(device.userCode)"
        return qrImage(from: link)
    }

    static func qrImage(from text: String) -> UIImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext(options: nil)
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 第 2 步：轮询设备码换取令牌；nil 表示用户尚未确认
    static func pollToken(deviceCode: String) async throws -> TokenResponse? {
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        comps.queryItems = [
            URLQueryItem(name: "grant_type", value: "device_token"),
            URLQueryItem(name: "code", value: deviceCode),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "client_secret", value: secretKey)
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BaiduDriveError.badResponse("百度换取令牌响应异常")
        }
        if let error = obj["error"] as? String {
            switch error {
            case "authorization_pending": return nil
            case "slow_down":
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return nil
            case "expired_token":
                throw BaiduDriveError.badResponse("百度授权码已过期，请重新生成二维码")
            case "authorization_declined", "access_denied":
                throw BaiduDriveError.badResponse("已在手机上拒绝百度授权")
            default:
                throw BaiduDriveError.badResponse("百度换取令牌失败：\(error) \(obj["error_description"] ?? "")")
            }
        }
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !token.accessToken.isEmpty else {
            throw BaiduDriveError.badResponse("百度开放平台未返回 access_token")
        }
        return token
    }

    /// 刷新 access_token
    static func refreshToken(_ refresh: String) async throws -> TokenResponse {
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        comps.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refresh),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "client_secret", value: secretKey)
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BaiduDriveError.badResponse("百度刷新令牌响应异常")
        }
        if let error = obj["error"] as? String {
            throw BaiduDriveError.badResponse("百度刷新令牌失败：\(error) \(obj["error_description"] ?? "")")
        }
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !token.accessToken.isEmpty else {
            throw BaiduDriveError.badResponse("百度刷新令牌未返回 access_token")
        }
        return token
    }
}
