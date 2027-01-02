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

/// Cover Flow：遥控器左右浏览专辑封面，中间封面正面朝前，两侧封面按距离做 3D 旋转、缩放与错位，
/// 聚焦时整屏背景由该专辑封面提取主题色（`TVFluidBackdrop`）。按确认键播放整张专辑，Menu 返回。
struct TVCoverFlowView: View {
    @ObservedObject var store: BaiduDriveStore
    @ObservedObject var player: PlayerService
    let onClose: () -> Void
    let onPlayAlbum: (TVAlbum) -> Void

    @FocusState private var focusedAlbum: Int?
    @State private var focusedCoverURL: String?

    private var albums: [TVAlbum] { TVAlbumGrouping.albums(from: store.songs) }

    private var currentIndex: Int {
        let idx = focusedAlbum ?? 0
        let count = albums.count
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
        .task(id: focusedAlbum) {
            await refreshFocusedCover()
        }
        .task {
            // 进入封面流先把焦点放到第一张封面
            try? await Task.sleep(nanoseconds: 180_000_000)
            if focusedAlbum == nil, !albums.isEmpty { focusedAlbum = 0 }
        }
    }

    private func refreshFocusedCover() async {
        let list = albums
        guard list.indices.contains(currentIndex) else {
            focusedCoverURL = nil
            return
        }
        let album = list[currentIndex]
        guard let song = album.coverSong else { focusedCoverURL = nil; return }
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
                Text("\(albums.count) 张专辑 · \(store.songs.count) 首歌曲")
                    .font(.system(size: 19))
                    .foregroundStyle(TVStyle.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, TVStyle.pagePadding)
        .padding(.top, 38)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var content: some View {
        let list = albums
        if list.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "square.stack.3d.up.slash")
                    .font(.system(size: 60, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.30))
                Text("还没有可展示的专辑封面")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("先在「设置 → 百度网盘」绑定音乐目录，扫描完成后这里会按专辑展示封面流。")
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
                                ForEach(Array(list.enumerated()), id: \.element.id) { index, album in
                                    Button {
                                        onPlayAlbum(album)
                                    } label: {
                                        card(album: album, size: cover, distance: Double(index - currentIndex))
                                    }
                                    .buttonStyle(TVCardButtonStyle(cornerRadius: 24))
                                    .tvCustomFocus()
                                    .focused($focusedAlbum, equals: index)
                                    .id(index)
                                }
                            }
                            .padding(.horizontal, geo.size.width * 0.38)
                            .padding(.vertical, 42)
                        }
                        .onChange(of: focusedAlbum) { index in
                            guard let index else { return }
                            withAnimation(.easeOut(duration: 0.32)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                    infoBar(album: list.indices.contains(currentIndex) ? list[currentIndex] : nil)
                }
            }
        }
    }

    private func card(album: TVAlbum, size: CGFloat, distance: Double) -> some View {
        let clamped = max(-3.2, min(3.2, distance))
        let angle = -clamped * 54.0
        let scale = 1.0 / (1.0 + abs(clamped) * 0.17)
        let xOffset = CGFloat(clamped) * size * 0.24
        let opacity = abs(clamped) > 1.6 ? 0.72 : 1.0
        return Group {
            if let song = album.coverSong {
                TVCoverView(title: song.name, artist: song.artist, thumbnail: song.thumbnailURL, cornerRadius: 24, symbolSize: 56)
            } else {
                TVArtwork(urlString: nil, cornerRadius: 24, symbolSize: 56)
            }
        }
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
    private func infoBar(album: TVAlbum?) -> some View {
        if let album {
            VStack(spacing: 8) {
                Text(album.name)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(album.artist.isEmpty ? "未知歌手" : album.artist)  ·  \(album.songs.count) 首")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(TVStyle.secondaryText)
                Text("◀ ▶ 浏览封面 · 按确认键播放整张专辑 · Menu 返回")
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
