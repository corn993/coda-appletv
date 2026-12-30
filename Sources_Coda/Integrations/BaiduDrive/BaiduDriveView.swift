import SwiftUI
import UIKit

/// Coda 设置页中的「百度网盘」入口：官方设备码授权、音乐目录选择、曲库扫描与播放。
/// 播放直接调用 Coda 原生 PlayerService，复用原版播放页、歌词、封面与遥控器控制。
struct BaiduDriveView: View {
    @ObservedObject private var store = BaiduDriveStore.shared
    @State private var deviceCode: BaiduOpenPlatform.DeviceCode?
    @State private var qrImage: UIImage?
    @State private var checkCount = 0
    @State private var status = ""
    @State private var showFolderPicker = false
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if store.isSignedIn {
                    signedInContent
                } else {
                    signInContent
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 20)
        }
        .navigationTitle("百度网盘")
        .sheet(isPresented: $showFolderPicker) {
            BaiduFolderPicker()
        }
        .onDisappear { pollTask?.cancel() }
    }

    // MARK: - 未登录：设备码扫码授权

    private var signInContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("使用百度网盘开放平台授权，只读取你添加的目录内的音频文件。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let deviceCode {
                HStack(spacing: 28) {
                    if let qrImage {
                        Image(uiImage: qrImage)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: 240, height: 240)
                            .background(Color.white)
                            .cornerRadius(16)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("用手机百度 App 扫码授权")
                            .font(.title3.weight(.semibold))
                        Text("或打开 \(deviceCode.verificationURL)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("授权码：\(deviceCode.userCode)")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Theme.accent)
                        Text(status.isEmpty ? "等待授权中 · 已检查 \(checkCount) 次" : status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("重新生成二维码") { startAuthorization() }
                            .baiduButton()
                    }
                }
            } else {
                Button("百度网盘扫码授权") { startAuthorization() }
                    .baiduButton(primary: true)
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 已登录：目录与曲库

    private var signedInContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label("已通过百度开放平台授权", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button("退出登录") {
                    store.signOut()
                    ToastCenter.shared.show("已退出百度网盘登录")
                }
                .baiduButton()
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("音乐目录（仅扫描以下目录）")
                    .font(.headline)
                HStack(spacing: 12) {
                    Button("添加音乐目录") { showFolderPicker = true }
                        .baiduButton(primary: true)
                    Button("重新扫描曲库") { Task { await store.rescan() } }
                        .baiduButton()
                    if store.isScanning {
                        ProgressView().padding(.leading, 8)
                    }
                }
                if store.folders.isEmpty {
                    Text("尚未添加目录，添加后才会扫描并显示歌曲")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(store.folders) { folder in
                        HStack {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading) {
                                Text(folder.name)
                                Text(folder.path).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除") { store.removeFolder(folder) }
                                .baiduButton()
                        }
                        .padding(12)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }

            if let error = store.lastError {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }

            if !store.songs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("已扫描 \(store.songs.count) 首歌曲")
                            .font(.headline)
                        Spacer()
                        Button("播放全部") { play(from: nil) }
                            .baiduButton(primary: true)
                    }
                    ForEach(store.songs) { song in
                        Button {
                            play(from: song)
                        } label: {
                            HStack {
                                Image(systemName: "music.note").frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text(song.name).lineLimit(1)
                                    Text(song.artist.isEmpty ? song.album : "\(song.artist) · \(song.album)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.circle")
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func play(from song: BaiduSong?) {
        let tracks = store.songs.map { $0.makeTrack() }
        guard !tracks.isEmpty else { return }
        let target = song.flatMap { s in tracks.first { $0.id == s.trackID } }
        PlayerService.shared.play(tracks: tracks, source: .cloud, startAt: target)
    }

    // MARK: - 设备码授权轮询

    private func startAuthorization() {
        pollTask?.cancel()
        status = "正在获取百度授权码…"
        checkCount = 0
        deviceCode = nil
        qrImage = nil
        Task {
            do {
                let code = try await BaiduOpenPlatform.requestDeviceCode()
                let image = await BaiduOpenPlatform.fetchQRImage(device: code)
                await MainActor.run {
                    deviceCode = code
                    qrImage = image
                    status = ""
                }
                let interval = UInt64(max(3, code.interval)) * 1_000_000_000
                let deadline = Date().addingTimeInterval(TimeInterval(max(120, code.expiresIn)))
                while Date() < deadline, !Task.isCancelled {
                    try await Task.sleep(nanoseconds: interval)
                    guard let response = try await BaiduOpenPlatform.pollToken(deviceCode: code.deviceCode) else {
                        await MainActor.run { checkCount += 1 }
                        continue
                    }
                    await MainActor.run {
                        store.applyToken(response)
                        deviceCode = nil
                        qrImage = nil
                        status = ""
                        ToastCenter.shared.show("百度网盘授权成功，请添加音乐目录")
                    }
                    return
                }
                await MainActor.run { status = "授权超时，请重新生成二维码" }
            } catch {
                await MainActor.run { status = error.localizedDescription }
            }
        }
    }
}

// MARK: - 目录选择器

private struct BaiduFolderPicker: View {
    @ObservedObject private var store = BaiduDriveStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var path = "/"
    @State private var items: [BaiduCloudItem] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("选择百度网盘音乐目录").font(.title2.weight(.semibold))
                Spacer()
                Button("关闭") { dismiss() }.baiduButton()
            }
            Text("当前路径：\(path)")
                .font(.footnote).foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("返回上级") {
                    let parent = (path as NSString).deletingLastPathComponent
                    path = parent.isEmpty ? "/" : parent
                }
                .baiduButton()
                .disabled(path == "/")
                Button("添加此目录") {
                    store.addFolder(BaiduCloudItem(
                        id: path, name: (path as NSString).lastPathComponent.isEmpty ? "根目录" : (path as NSString).lastPathComponent,
                        path: path, isDir: true, size: 0, thumbnail: nil
                    ))
                    ToastCenter.shared.show("已添加目录，正在扫描音频")
                    dismiss()
                }
                .baiduButton(primary: true)
                if loading { ProgressView() }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items.filter(\.isDir)) { item in
                        Button {
                            path = item.path
                        } label: {
                            HStack {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                                Text(item.name)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(28)
        .task(id: path) {
            loading = true
            error = nil
            do {
                items = try await store.list(path: path)
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

// MARK: - tvOS 友好的玻璃按钮样式

private struct BaiduButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                focused ? Color.white
                    : (primary ? Theme.accent : Color.white.opacity(0.12)),
                in: Capsule()
            )
            .foregroundStyle(focused ? Color.black : Color.white)
            .scaleEffect(focused ? 1.03 : 1.0)
    }
}

private extension View {
    func baiduButton(primary: Bool = false) -> some View {
        buttonStyle(BaiduButtonStyle(primary: primary))
    }
}
