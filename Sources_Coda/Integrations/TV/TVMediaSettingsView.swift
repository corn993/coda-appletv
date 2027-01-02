#if os(tvOS)
import SwiftUI

/// 设置 → 歌词与封面：内置歌词/封面源开关、自定义 API 模板、连通性自检。
struct TVMediaSettingsView: View {
    let onBack: () -> Void

    @State private var config: TVMediaAPIConfig = .current
    @State private var status: String = ""
    @State private var testing = false
    @FocusState private var focusBack: Bool

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: nil, intensity: 0)
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    Text("歌词与封面")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(.white)
                    Text("按返回键回到设置 · 修改自动保存")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(TVStyle.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, TVStyle.pagePadding)

                // 横向留白放进 ScrollView 内部：ScrollView 撑满整行，聚焦放大时左侧按钮不会被滚动容器裁掉
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        lyricsCard
                        coverCard
                        actionRow
                        if !status.isEmpty || testing {
                            HStack(spacing: 12) {
                                if testing { ProgressView().tint(.white) }
                                Text(status.isEmpty ? "正在测试…" : status)
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .padding(.horizontal, TVStyle.pagePadding)
                    .padding(.top, 2)
                    .padding(.bottom, 60)
                }
            }
            .padding(.top, 50)
        }
        .onAppear {
            // 仅用于模拟器截图：CODA_TV_FOCUS=back 时聚焦左侧「返回设置」按钮，验证聚焦放大不被裁切
            guard ProcessInfo.processInfo.environment["CODA_TV_FOCUS"] == "back" else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                focusBack = true
            }
        }
        .onChange(of: config) { newValue in
            newValue.save()
            TVArtworkResolver.shared.invalidate()
        }
        .task {
            // 仅用于 CI 截图验证：自动跑一次接口自检
            if ProcessInfo.processInfo.environment["CODA_TV_MEDIA_TEST"] == "1" {
                await runTest()
            }
        }
    }

    // MARK: 歌词

    private var lyricsCard: some View {
        card(title: "歌词", chain: config.lyricsChainDescription) {
            HStack(spacing: 14) {
                toggleChip("网易云音乐", isOn: config.netease) { config.netease.toggle() }
                toggleChip("QQ 音乐", isOn: config.qq) { config.qq.toggle() }
                toggleChip("LrcCx", isOn: config.lrccx) { config.lrccx.toggle() }
                Spacer()
            }
            templateField("自定义歌词 API 模板（留空不启用），例如 https://example.com/lyrics?title={title}&artist={artist}",
                          text: $config.customLyrics)
            Text("占位符：{title} 歌名 · {artist} 歌手 · {query} 歌名+歌手；接口需返回 LRC 文本，命中后优先于后面的源。")
                .font(.system(size: 17))
                .foregroundStyle(TVStyle.secondaryText)
        }
    }

    // MARK: 封面

    private var coverCard: some View {
        card(title: "封面", chain: config.coverChainDescription) {
            HStack(spacing: 14) {
                toggleChip("网易云音乐", isOn: config.netease) { config.netease.toggle() }
                toggleChip("iTunes", isOn: config.itunes) { config.itunes.toggle() }
                toggleChip("LrcCx", isOn: config.lrccx) { config.lrccx.toggle() }
                Spacer()
            }
            templateField("自定义封面 API 模板（留空不启用），例如 https://example.com/cover?title={title}&artist={artist}",
                          text: $config.customCover)
            Text("占位符：{title} 歌名 · {artist} 歌手 · {query} 歌名+歌手；接口需直接返回图片。网盘缩略图始终最优先。")
                .font(.system(size: 17))
                .foregroundStyle(TVStyle.secondaryText)
        }
    }

    // MARK: 操作栏

    private var actionRow: some View {
        HStack(spacing: 16) {
            Button {
                Task { await runTest() }
            } label: {
                Label("测试接口", systemImage: "waveform.path.ecg")
            }
            .buttonStyle(TVPillButtonStyle(prominent: true))
            .tvCustomFocus()
            .disabled(testing)

            Button {
                config = TVMediaAPIConfig()
                status = "已恢复默认配置（内置源全部启用，自定义 API 已清空）"
            } label: {
                Label("恢复默认", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()

            Button("返回设置") {
                onBack()
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()
            .focused($focusBack)

            Spacer()
        }
    }

    // MARK: 组件

    private func card<Content: View>(title: String, chain: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                Text(chain)
                    .font(.system(size: 18))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer()
            }
            content()
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private func toggleChip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: isOn ? "checkmark.circle.fill" : "circle")
        }
        .buttonStyle(TVMiniToggleButtonStyle(isOn: isOn))
        .tvCustomFocus()
    }

    private func templateField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 20))
            .foregroundStyle(.white)
            .tint(TVStyle.accent)
            .autocorrectionDisabled(true)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
    }

    // MARK: 自检

    @MainActor
    private func runTest() async {
        guard !testing else { return }
        testing = true
        status = "正在测试歌词与封面接口（示例：晴天 - 周杰伦）…"
        config.save()
        TVArtworkResolver.shared.invalidate()
        let lyric = await TVMediaService.lyrics(title: "晴天", artist: "周杰伦", config: config)
        let cover = await TVMediaService.coverURL(title: "晴天", artist: "周杰伦", config: config)
        var parts: [String] = []
        if let lyric {
            parts.append("歌词：命中 \(lyric.provider)（\(lyric.value.count) 字）")
        } else {
            parts.append("歌词：全部接口未命中")
        }
        if let cover {
            parts.append("封面：命中 \(cover.provider)")
        } else {
            parts.append("封面：全部接口未命中")
        }
        status = parts.joined(separator: "　｜　")
        testing = false
    }
}

/// 小开关胶囊：启用时强调色描边，未启用时灰底
struct TVMiniToggleButtonStyle: ButtonStyle {
    var isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isOn: isOn)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .foregroundStyle(isFocused ? Color.black : (isOn ? Color.white : Color.white.opacity(0.55)))
                .background(
                    Capsule(style: .continuous)
                        .fill(isFocused ? Color.white : (isOn ? TVStyle.accent.opacity(0.85) : Color.white.opacity(0.10)))
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(isFocused ? 0 : 0.18), lineWidth: 1)
                }
                .scaleEffect(isFocused ? 1.06 : (configuration.isPressed ? 0.97 : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}
#endif
