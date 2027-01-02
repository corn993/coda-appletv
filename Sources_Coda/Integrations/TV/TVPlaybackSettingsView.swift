#if os(tvOS)
import SwiftUI

/// 设置 → 播放与混音：AutoMix 智能混音（节拍/小节分析、自然衔接）、固定交叉淡化时长、节拍匹配。
/// 所有改动直接写入 Coda 原版的设置对象（`SettingsManager.automixEnabled` + `AutoMixPreferences`），
/// 与 `PlayerService` 内部的 AutoMix 播放协调器实时联动。
struct TVPlaybackSettingsView: View {
    let onBack: () -> Void

    @ObservedObject private var settings = SettingsManager.shared
    @ObservedObject private var preferences = AutoMixPreferences.shared
    @FocusState private var focusBack: Bool

    var body: some View {
        ZStack {
            TVAmbientBackdrop(artworkURL: nil, intensity: 0)
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    Text("播放与混音")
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
                        autoMixCard
                        if settings.automixEnabled {
                            modeCard
                            tempoCard
                        }
                        infoCard
                        Button("返回设置") {
                            onBack()
                        }
                        .buttonStyle(TVPillButtonStyle())
                        .tvCustomFocus()
                        .focused($focusBack)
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
    }

    // MARK: AutoMix 总开关

    private var autoMixCard: some View {
        card(title: "AutoMix 智能混音", caption: "下一首提前分析，播放到结尾时与当前歌曲无缝衔接") {
            HStack(spacing: 16) {
                toggleChip("AutoMix", isOn: settings.automixEnabled) {
                    settings.automixEnabled.toggle()
                }
                Text(settings.automixEnabled
                     ? "已开启：会在快播完时提前准备下一首，按节拍/小节衔接；分析失败时自动回退为交叉淡化。"
                     : "已关闭：歌曲之间直接切换，不做混音。")
                    .font(.system(size: 20))
                    .foregroundStyle(TVStyle.secondaryText)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: 混音模式

    private var modeCard: some View {
        card(title: "混音方式", caption: "智能：按节拍与小节对齐；固定：按设定时长交叉淡化") {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    ForEach(AutoMixMode.allCases) { mode in
                        toggleChip(mode.title, isOn: preferences.mode == mode) {
                            preferences.mode = mode
                        }
                    }
                    Spacer(minLength: 0)
                }
                if preferences.mode == .fixed {
                    HStack(spacing: 16) {
                        Text("交叉淡化时长")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(.white)
                        Button("-") {
                            preferences.fixedDuration = max(AutoMixPreferences.fixedDurationRange.lowerBound, preferences.fixedDuration - 1)
                        }
                        .buttonStyle(TVMiniToggleButtonStyle(isOn: true))
                        .tvCustomFocus()

                        Text(String(format: "%.0f 秒", preferences.fixedDuration))
                            .font(.system(size: 23, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 110)

                        Button("+") {
                            preferences.fixedDuration = min(AutoMixPreferences.fixedDurationRange.upperBound, preferences.fixedDuration + 1)
                        }
                        .buttonStyle(TVMiniToggleButtonStyle(isOn: true))
                        .tvCustomFocus()
                    }
                } else {
                    HStack(spacing: 16) {
                        Text("衔接长度")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(.white)
                        ForEach(AutoMixTransitionBars.allCases) { bars in
                            toggleChip(bars.title, isOn: preferences.transitionBars == bars) {
                                preferences.transitionBars = bars
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: 节拍匹配

    private var tempoCard: some View {
        card(title: "节拍与速度", caption: "混音时是否让两首歌的节拍速度对齐") {
            HStack(spacing: 16) {
                toggleChip("节拍匹配", isOn: preferences.tempoMatchingEnabled) {
                    preferences.tempoMatchingEnabled.toggle()
                }
                Text(preferences.tempoMatchingEnabled
                     ? String(format: "在 ±%.0f%% 内对齐两首歌的速度，让衔接处鼓点不断拍。", preferences.maximumTempoAdjustmentPercent)
                     : "不做速度调整，只按时长与淡入淡出衔接。")
                    .font(.system(size: 20))
                    .foregroundStyle(TVStyle.secondaryText)
                Spacer(minLength: 0)
            }
        }
    }

    private var infoCard: some View {
        card(title: "工作方式", caption: "原版 AutoMix 引擎") {
            Text("AutoMix 会在当前歌曲快结束时，提前分析下一首的节拍、小节与音量包络，规划衔接点后与当前歌曲交叉淡化，并在交接完成后自动切换到下一首。分析结果按歌曲缓存，二次播放无需重新分析。流媒体歌曲需要先下载到缓存再分析，会占用少量 CPU 与流量。")
                .font(.system(size: 20))
                .foregroundStyle(TVStyle.secondaryText)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 组件

    private func card<Content: View>(title: String, caption: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                Text(caption)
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
}
#endif
