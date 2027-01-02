#if os(tvOS)
import SwiftUI

/// 专辑（按网盘歌曲的专辑名分组），用于封面流与整张专辑播放。
struct TVAlbum: Identifiable, Equatable {
    let id: String
    let name: String
    let artist: String
    let songs: [BaiduSong]

    var coverSong: BaiduSong? { songs.first }
}

enum TVAlbumGrouping {
    static func albums(from songs: [BaiduSong]) -> [TVAlbum] {
        var order: [String] = []
        var groups: [String: [BaiduSong]] = [:]
        for song in songs {
            let raw = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = raw.isEmpty ? "未知专辑" : raw
            if groups[key] == nil {
                order.append(key)
                groups[key] = []
            }
            groups[key]?.append(song)
        }
        return order.map { key in
            let list = groups[key] ?? []
            return TVAlbum(id: key, name: key, artist: list.first?.artist ?? "", songs: list)
        }
    }
}

/// 封面流的两条来源：按专辑分组，或整个音乐库（每首歌一张封面）。
enum TVCoverFlowMode: String, CaseIterable, Identifiable {
    case albums = "专辑"
    case songs = "音乐库"
    var id: String { rawValue }
}

/// 封面流里的一张封面。
struct TVCoverItem: Identifiable {
    let id: String
    let title: String
    let artist: String
    let cover: BaiduSong
    let songs: [BaiduSong]
    let detail: String
}

/// Cover Flow：遥控器左右浏览封面，中间封面正面朝前，两侧封面按距离做 3D 旋转、缩放与错位，
/// 聚焦时整屏背景由该封面提取主题色（`TVFluidBackdrop`）。
/// 可在「专辑」与「音乐库」（全部歌曲）间切换；按确认键播放整张专辑或单曲，Menu 返回。
struct TVCoverFlowView: View {
    @ObservedObject var store: BaiduDriveStore
    @ObservedObject var player: PlayerService
    let onClose: () -> Void
    let onPlayAlbum: ([BaiduSong]) -> Void
    let onPlaySong: (BaiduSong) -> Void

    @State private var mode: TVCoverFlowMode = .albums
    @FocusState private var focusedIndex: Int?
    @State private var focusedCoverURL: String?

    private var items: [TVCoverItem] {
        let songs = store.songs
        switch mode {
        case .albums:
            return TVAlbumGrouping.albums(from: songs).compactMap { album in
                guard let cover = album.coverSong else { return nil }
                return TVCoverItem(
                    id: "album:" + album.id,
                    title: album.name,
                    artist: album.artist.isEmpty ? "未知歌手" : album.artist,
                    cover: cover,
                    songs: album.songs,
                    detail: "\(album.songs.count) 首"
                )
            }
        case .songs:
            return songs.map { song in
                TVCoverItem(
                    id: "song:" + song.fsID,
                    title: song.name,
                    artist: song.artist.isEmpty ? "未知歌手" : song.artist,
                    cover: song,
                    songs: [song],
                    detail: song.album.isEmpty ? "单曲" : song.album
                )
            }
        }
    }

    private var currentIndex: Int {
        let idx = focusedIndex ?? 0
        let count = items.count
        guard count > 0 else { return 0 }
        return min(max(idx, 0), count - 1)
    }

    var body: some View {
        ZStack {
            TVFluidBackdrop(artworkURL: focusedCoverURL)
            VStack(spacing: 0) {
                header
                content
            }
        }
        .onExitCommand {
            if TVBackGuard.allow() { onClose() }
        }
        .task(id: focusedIndex) {
            await refreshFocusedCover()
        }
        .task(id: mode) {
            // 进入页面 / 切换来源后把焦点放到第一张封面
            try? await Task.sleep(nanoseconds: 180_000_000)
            focusedIndex = items.isEmpty ? nil : 0
        }
    }

    private func refreshFocusedCover() async {
        let list = items
        guard list.indices.contains(currentIndex) else {
            focusedCoverURL = nil
            return
        }
        let song = list[currentIndex].cover
        let url = await TVArtworkResolver.shared.resolvedURL(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL)
        focusedCoverURL = url?.absoluteString
    }

    private var header: some View {
        HStack(spacing: 18) {
            Button {
                onClose()
            } label: {
                Label("返回", systemImage: "chevron.left")
            }
            .buttonStyle(TVPillButtonStyle())
            .tvCustomFocus()

            VStack(alignment: .leading, spacing: 2) {
                Text("封面流")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 19))
                    .foregroundStyle(TVStyle.secondaryText)
            }

            Spacer()

            ForEach(TVCoverFlowMode.allCases) { item in
                Button {
                    mode = item
                } label: {
                    Label(item.rawValue, systemImage: mode == item ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(TVMiniToggleButtonStyle(isOn: mode == item))
                .tvCustomFocus()
            }
        }
        .padding(.horizontal, TVStyle.pagePadding)
        .padding(.top, 38)
        .padding(.bottom, 6)
    }

    private var subtitle: String {
        switch mode {
        case .albums:
            return "\(items.count) 张专辑 · \(store.songs.count) 首歌曲"
        case .songs:
            return "\(store.songs.count) 首歌曲 · 音乐库封面流"
        }
    }

    @ViewBuilder
    private var content: some View {
        let list = items
        if list.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "square.stack.3d.up.slash")
                    .font(.system(size: 60, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.30))
                Text("还没有可展示的封面")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("先在「设置 → 百度网盘」绑定音乐目录，扫描完成后这里会按封面流展示。")
                    .font(.system(size: 20))
                    .foregroundStyle(TVStyle.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                let cover = min(geo.size.width * 0.26, geo.size.height * 0.56)
                VStack(spacing: 4) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: cover * 0.05) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                                    Button {
                                        if mode == .albums {
                                            onPlayAlbum(item.songs)
                                        } else {
                                            onPlaySong(item.cover)
                                        }
                                    } label: {
                                        card(item: item, size: cover, distance: Double(index - currentIndex))
                                    }
                                    .buttonStyle(TVCardButtonStyle(cornerRadius: 24))
                                    .tvCustomFocus()
                                    .focused($focusedIndex, equals: index)
                                    .id(index)
                                }
                            }
                            .padding(.horizontal, geo.size.width * 0.38)
                            .padding(.vertical, 42)
                        }
                        .onChange(of: focusedIndex) { index in
                            guard let index else { return }
                            withAnimation(.easeOut(duration: 0.32)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                    infoBar(item: list.indices.contains(currentIndex) ? list[currentIndex] : nil)
                }
            }
        }
    }

    private func card(item: TVCoverItem, size: CGFloat, distance: Double) -> some View {
        let clamped = max(-3.2, min(3.2, distance))
        let angle = -clamped * 54.0
        let scale = 1.0 / (1.0 + abs(clamped) * 0.17)
        let xOffset = CGFloat(clamped) * size * 0.24
        let opacity = abs(clamped) > 1.6 ? 0.72 : 1.0
        return TVCoverView(title: item.cover.name, artist: item.cover.artist,
                           thumbnail: item.cover.thumbnailURL, cornerRadius: 24, symbolSize: 56)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.55), radius: 30, y: 18)
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.55)
            .scaleEffect(scale)
            .offset(x: xOffset, y: abs(clamped) * 8)
            .opacity(opacity)
            .animation(.easeOut(duration: 0.22), value: currentIndex)
    }

    @ViewBuilder
    private func infoBar(item: TVCoverItem?) -> some View {
        if let item {
            VStack(spacing: 8) {
                Text(item.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(item.artist)  ·  \(item.detail)")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(TVStyle.secondaryText)
                Text(mode == .albums
                     ? "◀ ▶ 浏览封面 · 按确认键播放整张专辑 · Menu 返回"
                     : "◀ ▶ 浏览封面 · 按确认键播放这首歌曲 · Menu 返回")
                    .font(.system(size: 16))
                    .foregroundStyle(TVStyle.tertiaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
            .padding(.bottom, 26)
        }
    }
}
#endif
