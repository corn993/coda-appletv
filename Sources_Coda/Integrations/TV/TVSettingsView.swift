#if os(tvOS)
import SwiftUI
import UIKit

/// 百度开放平台设备码授权轮询（Swift Concurrency，不依赖 RunLoop 定时器）
@MainActor
final class TVBaiduAuthModel: ObservableObject {
    @Published var deviceCode: BaiduOpenPlatform.DeviceCode?
    @Published var qrImage: UIImage?
    @Published var status: String = ""
    @Published var checkCount: Int = 0

    private var pollTask: Task<Void, Never>?

    func start(store: BaiduDriveStore) {
        pollTask?.cancel()
        status = "正在获取百度授权码…"
        checkCount = 0
        deviceCode = nil
        qrImage = nil
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let code = try await BaiduOpenPlatform.requestDeviceCode()
                let image = await BaiduOpenPlatform.fetchQRImage(device: code)
                guard !Task.isCancelled else { return }
                self.deviceCode = code
                self.qrImage = image
                self.status = ""
                let interval = UInt64(max(3, code.interval)) * 1_000_000_000
                let deadline = Date().addingTimeInterval(TimeInterval(max(120, code.expiresIn)))
                while Date() < deadline, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: interval)
                    if Task.isCancelled { return }
                    do {
                        if let response = try await BaiduOpenPlatform.pollToken(deviceCode: code.deviceCode) {
                            store.applyToken(response)
                            self.deviceCode = nil
                            self.qrImage = nil
                            self.status = ""
                            return
                        }
                        self.checkCount += 1
                    } catch let error as BaiduDriveError {
                        self.status = error.errorDescription ?? "授权失败，请重新生成二维码"
                        return
                    } catch {
                        // 网络抖动继续轮询
                        self.checkCount += 1
                    }
                }
                if !Task.isCancelled {
                    self.status = "授权码已过期，请重新生成二维码"
                }
            } catch {
                self.status = error.localizedDescription
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }
}

enum TVSettingsRoute: Equatable {
    case root
    case baidu
    case source
    case lyrics
    case playback
    case about
}

struct TVSettingsView: View {
    @ObservedObject var store: BaiduDriveStore
    let initialRoute: TVSettingsRoute
    let onClose: () -> Void

    @State private var route: TVSettingsRoute = .root
    @State private var baiduBrowsing = false
    @StateObject private var auth = TVBaiduAuthModel()

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: nil, intensity: 0)
            switch route {
            case .root:
                rootView
            case .baidu:
                TVBaiduView(store: store, auth: auth, browsing: $baiduBrowsing, onBack: { route = .root })
            case .lyrics:
                TVMediaSettingsView(onBack: { route = .root })
            case .playback:
                TVPlaybackSettingsView(onBack: { route = .root })
            case .source, .about:
                TVSettingsDetailView(route: route, store: store,
                                     onBack: { route = .root },
                                     onOpenBaidu: {
                                         baiduBrowsing = false
                                         route = .baidu
                                     })
            }
        }
        // 返回键只在设置页这个始终存在的容器上处理一次：
        // 1) 子页不会再因为焦点落在已消失的根页按钮上而误触发 onClose 直接退回桌面；
        // 2) TVBackGuard 挡住同一次 Menu 按压在新旧视图上的重复派发，保证一次只退一级。
        .onExitCommand {
            guard TVBackGuard.allow() else { return }
            switch route {
            case .root:
                onClose()
            case .baidu:
                if baiduBrowsing {
                    baiduBrowsing = false
                } else {
                    route = .root
                }
            case .lyrics, .source, .about, .playback:
                route = .root
            }
        }
        .onAppear {
            if route != initialRoute { route = initialRoute }
        }
    }

    private var playbackSubtitle: String {
        let settings = SettingsManager.shared
        guard settings.automixEnabled else { return "AutoMix 已关闭 · 歌曲直接切换" }
        let prefs = AutoMixPreferences.shared
        if prefs.mode == .fixed {
            return String(format: "AutoMix 已开启 · 固定交叉淡化 %.0f 秒", prefs.fixedDuration)
        }
        return "AutoMix 已开启 · 智能混音 \(prefs.transitionBars.rawValue) 小节"
    }

    private var baiduSubtitle: String {
        if !store.isSignedIn { return "未授权 · 扫码登录后绑定音乐目录" }
        if store.folders.isEmpty { return "已授权 · 尚未绑定音乐目录" }
        return "已授权 · \(store.folders.count) 个目录 · \(store.songs.count) 首歌曲"
    }

    private var rootView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("设置")
                    .font(.system(size: 54, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text("Coda TV · 0.9.16")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(TVStyle.secondaryText)
            }
            .padding(.horizontal, TVStyle.pagePadding)
            .padding(.top, 56)
            .padding(.bottom, 34)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    // 每一行都必须是 Button（tvOS 上只有可聚焦控件才能被遥控器选中）
                    Button {
                        baiduBrowsing = false
                        route = .baidu
                    } label: {
                        settingsRow(icon: "cloud.fill", tint: TVStyle.accent,
                                    title: "百度网盘",
                                    subtitle: baiduSubtitle,
                                    showsChevron: true)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()

                    Button {
                        route = .source
                    } label: {
                        settingsRow(icon: "music.note.list", tint: Color(red: 0.30, green: 0.62, blue: 1.0),
                                    title: "音乐库来源",
                                    subtitle: store.songs.isEmpty ? "百度网盘 · 暂无歌曲" : "百度网盘 · \(store.songs.count) 首歌曲",
                                    showsChevron: true)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()

                    Button {
                        route = .lyrics
                    } label: {
                        settingsRow(icon: "text.quote", tint: Color(red: 0.30, green: 0.78, blue: 0.55),
                                    title: "歌词与封面",
                                    subtitle: "网盘 .lrc 优先 · 多源在线匹配 · 支持自定义 API",
                                    showsChevron: true)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()

                    Button {
                        route = .playback
                    } label: {
                        settingsRow(icon: "waveform.path.ecg", tint: Color(red: 1.0, green: 0.62, blue: 0.25),
                                    title: "播放与混音",
                                    subtitle: playbackSubtitle,
                                    showsChevron: true)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()

                    Button {
                        route = .about
                    } label: {
                        settingsRow(icon: "info.circle.fill", tint: Color.white.opacity(0.6),
                                    title: "关于 Coda TV",
                                    subtitle: "基于原版 Coda 源码移植的 tvOS 版本 · 版本 0.9.16",
                                    showsChevron: true)
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .tvCustomFocus()
                }
                .padding(.horizontal, TVStyle.pagePadding)
                .padding(.top, 2)
                .padding(.bottom, 80)
            }
        }
    }

    private func settingsRow(icon: String, tint: Color, title: String, subtitle: String, showsChevron: Bool) -> some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.22))
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 19))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }
}

// MARK: - 百度网盘设置页

struct TVBaiduView: View {
    @ObservedObject var store: BaiduDriveStore
    @ObservedObject var auth: TVBaiduAuthModel
    @Binding var browsing: Bool
    let onBack: () -> Void

    @State private var browsePath = "/"
    @State private var browseItems: [BaiduCloudItem] = []
    @State private var browseLoading = false
    @State private var browseError: String?
    /// 等待确认移除的已绑定目录（整行是一个可聚焦的 Button，按下后弹出确认框，避免行内小按钮在 tvOS 上选不中）
    @State private var pendingRemoval: BaiduMusicFolder?
    @FocusState private var focusedFolder: String?

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: nil, intensity: 0)
            if browsing {
                folderBrowser
            } else {
                mainContent
            }
        }
        .task {
            if !store.isSignedIn {
                auth.start(store: store)
            }
        }
        .onDisappear { auth.stop() }
        .onAppear { applyPreviewFocusIfNeeded() }
        .alert("移除已绑定的目录？", isPresented: removalAlertPresented, presenting: pendingRemoval) { folder in
            Button("取消", role: .cancel) { pendingRemoval = nil }
            Button("移除", role: .destructive) {
                store.removeFolder(folder)
                pendingRemoval = nil
            }
        } message: { folder in
            Text("将不再读取「\(folder.name)」（\(folder.path)）下的歌曲，不会删除网盘里的文件。")
        }
    }

    private var removalAlertPresented: Binding<Bool> {
        Binding(get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } })
    }

    /// 仅用于模拟器截图：CODA_TV_FOCUS=remove 时把焦点落到第一个已绑定目录行，验证聚焦样式。
    private func applyPreviewFocusIfNeeded() {
        guard ProcessInfo.processInfo.environment["CODA_TV_FOCUS"] == "remove",
              let first = store.folders.first else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            focusedFolder = first.id
        }
    }

    // MARK: 顶部标题

    private func header(_ title: String, hint: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 22) {
            Text(title)
                .font(.system(size: 46, weight: .bold))
                .foregroundStyle(.white)
            Text(hint)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(TVStyle.secondaryText)
            Spacer()
        }
    }

    // MARK: 主内容

    @ViewBuilder
    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 26) {
            header("百度网盘", hint: "按返回键回到设置")
                .padding(.horizontal, TVStyle.pagePadding)
            if store.isSignedIn {
                signedInContent
            } else {
                signInContent
                    .padding(.horizontal, TVStyle.pagePadding)
            }
        }
        .padding(.top, 50)
    }

    // 未授权：设备码扫码
    private var signInContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("使用百度网盘开放平台官方设备码授权，只读取你绑定的目录，不会扫描整个网盘。")
                .font(.system(size: 22))
                .foregroundStyle(TVStyle.secondaryText)

            if let code = auth.deviceCode {
                HStack(alignment: .center, spacing: 48) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.white)
                        if let image = auth.qrImage {
                            Image(uiImage: image)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .padding(16)
                        } else {
                            ProgressView().scaleEffect(1.5).tint(.black)
                        }
                    }
                    .frame(width: 320, height: 320)

                    VStack(alignment: .leading, spacing: 16) {
                        Text("用手机百度 App 扫码授权")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(.white)
                        Text("或访问：\(code.verificationURL)")
                            .font(.system(size: 22))
                            .foregroundStyle(TVStyle.secondaryText)
                        HStack(spacing: 12) {
                            Text("授权码")
                                .font(.system(size: 22))
                                .foregroundStyle(TVStyle.secondaryText)
                            Text(code.userCode)
                                .font(.system(size: 38, weight: .bold).monospaced())
                                .foregroundStyle(TVStyle.accent)
                        }
                        Text(auth.status.isEmpty ? "等待手机确认授权…（已检查 \(auth.checkCount) 次）" : auth.status)
                            .font(.system(size: 21))
                            .foregroundStyle(auth.status.isEmpty ? TVStyle.secondaryText : .orange)
                        Button("重新生成二维码") {
                            auth.start(store: store)
                        }
                        .buttonStyle(TVPillButtonStyle())
                        .tvCustomFocus()
                    }
                }
                .padding(.top, 10)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        ProgressView().tint(.white)
                        Text(auth.status.isEmpty ? "正在获取百度授权码…" : auth.status)
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                    }
                    if !auth.status.isEmpty {
                        Button("重新获取授权码") {
                            auth.start(store: store)
                        }
                        .buttonStyle(TVPillButtonStyle(prominent: true))
                        .tvCustomFocus()
                    }
                }
                .padding(.top, 20)
            }
            Spacer()
        }
    }

    // 已授权：目录与歌曲
    private var signedInContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 24))
                    Text("已通过百度网盘开放平台授权")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("退出登录") {
                        auth.stop()
                        store.signOut()
                    }
                    .buttonStyle(TVPillButtonStyle())
                    .tvCustomFocus()
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text("已绑定的音乐目录")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                    if store.folders.isEmpty {
                        Text("尚未绑定目录。点击「添加音乐目录」浏览网盘并绑定存放歌曲的文件夹，目录下的歌曲会自动读取。")
                            .font(.system(size: 21))
                            .foregroundStyle(TVStyle.secondaryText)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(store.folders) { folder in
                                folderRow(folder)
                            }
                        }
                    }

                    HStack(spacing: 16) {
                        Button {
                            browsePath = "/"
                            browseItems = []
                            browseError = nil
                            browsing = true
                        } label: {
                            Label("添加音乐目录", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(TVPillButtonStyle(prominent: true))
                        .tvCustomFocus()

                        Button {
                            Task { await store.rescan() }
                        } label: {
                            Label("重新扫描", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(TVPillButtonStyle())
                        .tvCustomFocus()

                        if store.isScanning {
                            ProgressView().tint(.white)
                            Text("正在扫描…")
                                .font(.system(size: 20))
                                .foregroundStyle(TVStyle.secondaryText)
                        }
                    }
                    .padding(.top, 4)
                }

                if let error = store.lastError {
                    Text(error)
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text("已扫描歌曲")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("\(store.songs.count) 首")
                            .font(.system(size: 22))
                            .foregroundStyle(TVStyle.secondaryText)
                        Spacer()
                    }
                    if store.songs.isEmpty {
                        Text("绑定目录后会自动扫描 mp3 / flac / m4a / wav / aac 等格式的歌曲。")
                            .font(.system(size: 21))
                            .foregroundStyle(TVStyle.secondaryText)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(store.songs.prefix(40))) { song in
                                HStack(spacing: 14) {
                                    Image(systemName: "music.note")
                                        .font(.system(size: 18))
                                        .foregroundStyle(TVStyle.secondaryText)
                                        .frame(width: 24)
                                    Text(song.name)
                                        .font(.system(size: 21))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if !song.artist.isEmpty {
                                        Text("- " + song.artist)
                                            .font(.system(size: 19))
                                            .foregroundStyle(TVStyle.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if song.lrcFsID != nil {
                                        Text("LRC")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(TVStyle.secondaryText)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.white.opacity(0.10)))
                                    }
                                }
                                .padding(.vertical, 5)
                            }
                            if store.songs.count > 40 {
                                Text("… 以及其余 \(store.songs.count - 40) 首")
                                    .font(.system(size: 19))
                                    .foregroundStyle(TVStyle.secondaryText)
                            }
                        }
                    }
                }
                .padding(.bottom, 40)
            }
            // 横向留白放进 ScrollView 内部：ScrollView 本身撑满整行，聚焦放大时左右不会被滚动容器裁掉
            .padding(.horizontal, TVStyle.pagePadding)
            .padding(.top, 2)
        }
    }

    /// 已绑定目录行：整行是一个可聚焦的 Button（与设置页其他可聚焦行同一套样式），
    /// 选中后弹确认框移除，避免行内小号「移除」按钮在 tvOS 焦点引擎里选不中的问题。
    private func folderRow(_ folder: BaiduMusicFolder) -> some View {
        Button {
            pendingRemoval = folder
        } label: {
            HStack(spacing: 16) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(TVStyle.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(folder.name)
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(folder.path)
                        .font(.system(size: 17))
                        .foregroundStyle(TVStyle.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 16)
                HStack(spacing: 7) {
                    Image(systemName: "trash")
                        .font(.system(size: 18, weight: .semibold))
                    Text("移除")
                        .font(.system(size: 20, weight: .semibold))
                }
                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.red.opacity(0.22))
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.red.opacity(0.50), lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(TVRowButtonStyle())
        .tvCustomFocus()
        .focused($focusedFolder, equals: folder.id)
    }

    // MARK: 目录浏览器

    @ViewBuilder
    private var folderBrowser: some View {
        VStack(alignment: .leading, spacing: 20) {
            header("选择音乐目录", hint: "按返回键取消并回到百度网盘")
                .padding(.horizontal, TVStyle.pagePadding)
            Text("当前目录：\(browsePath)")
                .font(.system(size: 22))
                .foregroundStyle(TVStyle.secondaryText)
                .padding(.horizontal, TVStyle.pagePadding)

            HStack(spacing: 16) {
                Button {
                    let parent = (browsePath as NSString).deletingLastPathComponent
                    browsePath = parent.isEmpty ? "/" : parent
                } label: {
                    Label("返回上级", systemImage: "arrow.up")
                }
                .buttonStyle(TVPillButtonStyle())
                .tvCustomFocus()
                .opacity(browsePath == "/" ? 0.4 : 1)

                Button {
                    let name = (browsePath as NSString).lastPathComponent
                    let item = BaiduCloudItem(
                        id: "path:" + browsePath,
                        name: name.isEmpty ? "根目录" : name,
                        path: browsePath,
                        isDir: true,
                        size: 0,
                        thumbnail: nil
                    )
                    store.addFolder(item)
                    browsing = false
                } label: {
                    Label("绑定此目录", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(TVPillButtonStyle(prominent: true))
                .tvCustomFocus()

                Button("取消") {
                    browsing = false
                }
                .buttonStyle(TVPillButtonStyle())
                .tvCustomFocus()

                if browseLoading {
                    ProgressView().tint(.white)
                }
            }
            .padding(.horizontal, TVStyle.pagePadding)

            if let browseError {
                Text(browseError)
                    .font(.system(size: 20))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, TVStyle.pagePadding)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    let folders = browseItems.filter { $0.isDir }
                    if folders.isEmpty, !browseLoading, browseError == nil {
                        Text("此目录下没有子文件夹，可以直接绑定当前目录。")
                            .font(.system(size: 21))
                            .foregroundStyle(TVStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 12)
                    }
                    ForEach(folders) { item in
                        Button {
                            browsePath = item.path
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(TVStyle.accent)
                                Text(item.name)
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                        }
                        .buttonStyle(TVRowButtonStyle())
                        .tvCustomFocus()
                    }
                }
                .padding(.horizontal, TVStyle.pagePadding)
                .padding(.top, 2)
                .padding(.bottom, 60)
            }
            .task(id: browsePath) {
                await loadBrowse()
            }
        }
        .padding(.top, 50)
    }

    private func loadBrowse() async {
        let requested = browsePath
        browseLoading = true
        browseError = nil
        do {
            let items = try await store.list(path: requested)
            guard requested == browsePath else { return }
            browseItems = items
        } catch {
            guard requested == browsePath else { return }
            browseError = error.localizedDescription
            browseItems = []
        }
        if requested == browsePath { browseLoading = false }
    }
}

// MARK: - 设置子页面（音乐库来源 / 歌词与封面 / 关于）

struct TVSettingsDetailView: View {
    let route: TVSettingsRoute
    @ObservedObject var store: BaiduDriveStore
    let onBack: () -> Void
    let onOpenBaidu: () -> Void

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: nil, intensity: 0)
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    Text(title)
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(.white)
                    Text("按返回键回到设置")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(TVStyle.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, TVStyle.pagePadding)
                switch route {
                case .source: sourceContent
                default:
                    aboutContent
                        .padding(.horizontal, TVStyle.pagePadding)
                }
            }
            .padding(.top, 50)
        }
    }

    private var title: String {
        switch route {
        case .source: return "音乐库来源"
        case .about: return "关于 Coda TV"
        default: return "设置"
        }
    }

    // MARK: 音乐库来源

    @ViewBuilder
    private var sourceContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                infoCard(title: "当前来源", lines: [
                    "来源：百度网盘开放平台（已授权设备码登录）",
                    "已绑定目录：\(store.folders.count) 个",
                    "已扫描歌曲：\(store.songs.count) 首",
                    "支持格式：mp3 / flac / m4a / aac / wav / ogg / opus 等"
                ])

                if !store.folders.isEmpty {
                    infoCard(title: "已绑定目录", lines: store.folders.map { "\($0.path)" })
                }

                if let error = store.lastError, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                }

                HStack(spacing: 18) {
                    Button {
                        onOpenBaidu()
                    } label: {
                        Label("管理百度网盘目录", systemImage: "folder.fill")
                    }
                    .buttonStyle(TVPillButtonStyle(prominent: true))
                    .tvCustomFocus()

                    Button {
                        Task { await store.rescan() }
                    } label: {
                        Label("立即重新扫描", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(TVPillButtonStyle())
                    .tvCustomFocus()

                    Button("返回设置") {
                        onBack()
                    }
                    .buttonStyle(TVPillButtonStyle())
                    .tvCustomFocus()

                    if store.isScanning {
                        ProgressView().tint(.white)
                        Text("正在扫描…")
                            .font(.system(size: 20))
                            .foregroundStyle(TVStyle.secondaryText)
                    }
                }
                .padding(.top, 6)

                Text("绑定目录后，目录及子目录下的音频文件会自动加入音乐库；在主页选择任意歌曲即可播放。")
                    .font(.system(size: 21))
                    .foregroundStyle(TVStyle.secondaryText)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TVStyle.pagePadding)
            .padding(.top, 2)
            .padding(.bottom, 60)
        }
    }

    // MARK: 关于

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            infoCard(title: "Coda TV 0.9.16", lines: [
                "基于原版 Coda 源码移植的 tvOS 版本，包名 com.cloudmusictv.app。",
                "保留原版播放引擎、播放队列、进度与歌词链路，界面针对 Apple TV 遥控器重新排布。",
                "歌词渲染由内置 MelismaKit（Core Text + Metal 原生管线）驱动：逐字扫亮、长音强调上浮与辉光、对唱分列、译文/音译副行、日文 Ruby 注音、间奏三点呼吸、非焦点行景深模糊；",
                "歌词格式支持 TTML（AMLL）、YRC、QRC、LRC 等，自动过滤作词、作曲与版权声明并合并译文轨；封面自动匹配多源；",
                "正在播放页从封面提取主题色生成流动背景；支持封面流式浏览专辑，以及 AutoMix 智能混音与固定交叉淡化。",
                "音乐来源：百度网盘开放平台（设备码扫码授权，只读取你绑定的目录，不扫描整个网盘）。",
                "歌词组件 MelismaKit 以 AGPL-3.0-only 许可分发，许可证与修改说明见安装包内 ThirdPartyNotices 与随附源码。",
                "主页图标使用 tvOS 分层视差图标（App Icon 400×240 / App Store 1280×768）与 Top Shelf 横幅（1920×720 / 2320×720）。",
                "不包含任何插件账号登录，不依赖网页 Cookie。"
            ])
            Button("返回设置") {
                onBack()
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()
            Spacer()
        }
    }

    // MARK: 通用信息卡片

    private func infoCard(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(TVStyle.accent.opacity(0.9))
                        .frame(width: 6, height: 6)
                        .padding(.top, 10)
                    Text(line)
                        .font(.system(size: 21))
                        .foregroundStyle(TVStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }
}
#endif
