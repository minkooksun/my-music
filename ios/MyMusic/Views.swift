import SwiftUI
import UniformTypeIdentifiers

@main
struct MyMusicApp: App {
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Library.shared)
                .environment(Player.shared)
                .environment(UIState.shared)
                .tint(Color.brand)
                .task {
                    await Library.shared.scanDocuments()
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-demoNowPlaying") {   // 개발 중 화면 확인용
                        Player.shared.start(Library.shared.sorted(.title).map(\.id), at: nil, shuffle: ProcessInfo.processInfo.arguments.contains("-demoShuffle") ? true : nil, context: "모든 곡")
                        Player.shared.showNowPlaying = true
                    }
                    #endif
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await Library.shared.scanDocuments() } }
            if p == .background { Player.shared.saveState(force: true); Library.shared.saveNow() }
        }
    }
}

// MARK: - 루트

struct RootView: View {
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        @Bindable var ui = ui
        @Bindable var player = player
        TabView(selection: $ui.tab) {
            SongsScreen().tabItem { Label("곡", systemImage: "music.note") }.tag(0)
            AlbumsScreen().tabItem { Label("앨범", systemImage: "square.stack.fill") }.tag(1)
            ArtistsScreen().tabItem { Label("가수", systemImage: "music.mic") }.tag(2)
            ListsScreen().tabItem { Label("목록", systemImage: "music.note.list") }.tag(3)
        }
        .sheet(isPresented: $player.showNowPlaying) { NowPlayingView() }
        .fileImporter(isPresented: $ui.showImporter, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r {
                let target = ui.importTarget
                Task { await lib.importURLs(urls, into: target) }
            }
        }
        .trackActions(inNowPlaying: false)
        .overlay(alignment: .top) { StatusOverlay() }
    }
}

/// 각 탭의 공통 틀: 내비게이션, ＋ 버튼, 미니 플레이어
struct Screen<Content: View>: View {
    let tab: Int
    let title: String
    @ViewBuilder var content: () -> Content
    @Environment(UIState.self) private var ui
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var ui = ui
        NavigationStack(path: $ui.paths[tab]) {
            content()
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { ui.importMusic() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("음악 추가")
                    }
                }
                .navigationDestination(for: Route.self) { DetailView(route: $0) }
        }
        .safeAreaInset(edge: .bottom) {
            if player.currentID != nil {
                MiniPlayer().padding(.horizontal, 10).padding(.bottom, 6)
            }
        }
    }
}

struct StatusOverlay: View {
    @Environment(Library.self) private var lib
    var body: some View {
        VStack(spacing: 8) {
            if let s = lib.importStatus {
                HStack(spacing: 8) { ProgressView(); Text(s).font(.subheadline.weight(.semibold)) }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
            if let m = Toaster.shared.message {
                Text(m).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 6).padding(.horizontal, 16)
        .animation(.spring(duration: 0.35), value: Toaster.shared.message)
        .allowsHitTesting(false)
    }
}

// MARK: - 탭 화면

struct SongsScreen: View {
    @Environment(Library.self) private var lib
    @AppStorage("songSort") private var sort: SongSort = .recent
    @State private var query = ""

    var body: some View {
        Screen(tab: 0, title: "곡") {
            Group {
                if lib.tracks.isEmpty {
                    EmptyLibrary()
                } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResults(query: query.trimmingCharacters(in: .whitespaces))
                } else {
                    SongList(tracks: lib.sorted(sort), context: "모든 곡")
                }
            }
            .searchable(text: $query, prompt: "곡, 가수, 앨범 검색")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("정렬", selection: $sort) { ForEach(SongSort.allCases) { Text($0.label).tag($0) } }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel("정렬")
                }
            }
        }
    }
}

struct SongList: View {
    let tracks: [Track]
    let context: String
    var body: some View {
        let ids = tracks.map(\.id)
        List {
            PlayButtons(ids: ids, context: context).listRowSeparator(.hidden)
            Section {
                ForEach(tracks) { TrackRow(track: $0, ids: ids, context: context) }
            } header: { Text(summary(tracks)) }
        }
        .listStyle(.plain)
    }
}

struct SearchResults: View {
    let query: String
    @Environment(Library.self) private var lib
    var body: some View {
        let ts = lib.tracks.filter { [$0.title, $0.artist, $0.album, $0.albumArtist].joined(separator: "\n").localizedCaseInsensitiveContains(query) }
            .sorted { Library.coll($0.title, $1.title) }
        let ar = Array(lib.artists().filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(5))
        let al = Array(lib.albums().filter { ($0.name + "\n" + $0.artist).localizedCaseInsensitiveContains(query) }.prefix(6))
        let ids = ts.map(\.id)
        List {
            if !ar.isEmpty {
                Section("가수") { ForEach(ar) { a in NavigationLink(value: Route.artist(a.name)) { ArtistLabel(a: a) } } }
            }
            if !al.isEmpty {
                Section("앨범") { ForEach(al) { a in NavigationLink(value: Route.album(a.key)) { AlbumLabel(a: a) } } }
            }
            if !ts.isEmpty {
                Section("곡 \(ts.count)개") { ForEach(ts) { TrackRow(track: $0, ids: ids, context: "‘\(query)’ 검색 결과") } }
            }
            if ts.isEmpty && ar.isEmpty && al.isEmpty {
                ContentUnavailableView.search(text: query).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }
}

struct AlbumsScreen: View {
    @Environment(Library.self) private var lib
    var body: some View {
        Screen(tab: 1, title: "앨범") {
            let al = lib.albums()
            if al.isEmpty {
                EmptyLibrary()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 20) {
                        ForEach(al) { a in
                            NavigationLink(value: Route.album(a.key)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    ArtView(id: a.artID, corner: 10)
                                    Text(a.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(a.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }
}

struct ArtistsScreen: View {
    @Environment(Library.self) private var lib
    var body: some View {
        Screen(tab: 2, title: "가수") {
            let ar = lib.artists()
            if ar.isEmpty {
                EmptyLibrary()
            } else {
                List(ar) { a in NavigationLink(value: Route.artist(a.name)) { ArtistLabel(a: a) } }
                    .listStyle(.plain)
            }
        }
    }
}

struct ListsScreen: View {
    @Environment(Library.self) private var lib
    @Environment(UIState.self) private var ui
    @Environment(Player.self) private var player
    @State private var confirmWipe = false

    var body: some View {
        Screen(tab: 3, title: "목록") {
            List {
                Section("자동 목록") {
                    ForEach(SmartList.allCases) { s in
                        NavigationLink(value: Route.smart(s)) {
                            HStack(spacing: 12) {
                                Tile(icon: s.icon)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).fontWeight(.medium)
                                    Text("\(lib.smart(s).count)곡").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section("내 목록") {
                    ForEach(lib.playlists) { p in
                        NavigationLink(value: Route.playlist(p.id)) {
                            let ts = lib.tracks(of: p)
                            HStack(spacing: 12) {
                                if let a = ts.first(where: { $0.artID != nil })?.artID { ArtView(id: a, size: 48) } else { Tile(icon: "music.note.list") }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).fontWeight(.medium).lineLimit(1)
                                    Text("\(ts.count)곡").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { lib.deletePlaylists(at: $0) }
                    .onMove { lib.movePlaylists(from: $0, to: $1) }
                    Button { ui.newListName = ""; ui.newListFor = [] } label: { Label("새 목록 만들기", systemImage: "plus") }
                }
                Section {
                    HelpRow(icon: "plus.circle", text: "오른쪽 위 ＋를 누르고 ‘파일’ 앱에서 곡이나 폴더를 고르면 앱 안으로 복사돼요.")
                    HelpRow(icon: "folder", text: "‘파일’ 앱 → 나의 iPhone → 내 음악 폴더에 음악을 넣어도 앱을 열 때 자동으로 들어와요.")
                    HelpRow(icon: "laptopcomputer", text: "Mac에 연결 → Finder → 내 iPhone → 파일 → ‘내 음악’에 음악을 끌어다 놓아도 돼요.")
                    HelpRow(icon: "lock.iphone", text: "화면을 꺼도 계속 재생돼요. 잠금 화면·제어 센터·이어폰 버튼으로 조작할 수 있어요.")
                    HelpRow(icon: "hand.draw", text: "지금 재생 화면에서 앨범 표지를 좌우로 밀면 이전·다음 곡으로 넘어가요.")
                    Button("모든 음악 삭제", role: .destructive) { confirmWipe = true }
                } header: { Text("도움말") } footer: { Text(lib.storageText) }
            }
            .confirmationDialog("이 기기에 저장한 모든 음악과 목록을 지울까요?", isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("모두 삭제", role: .destructive) { player.stop(); lib.wipeAll() }
            } message: { Text("되돌릴 수 없어요.") }
        }
    }
}

struct HelpRow: View {
    let icon: String, text: String
    var body: some View {
        Label { Text(text).font(.subheadline).foregroundStyle(.secondary) } icon: { Image(systemName: icon).foregroundStyle(Color.brand) }
    }
}

// MARK: - 상세 (앨범 · 가수 · 목록)

struct DetailView: View {
    let route: Route
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        let d = lib.detail(route)
        let ids = d.tracks.map(\.id)
        List {
            VStack(spacing: 10) {
                if let icon = d.icon {
                    Tile(icon: icon, size: 200)
                } else {
                    ArtView(id: d.artID, size: 220, corner: 14, round: d.round, placeholder: d.round ? "music.mic" : "music.note")
                        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
                }
                Text(d.title).font(.title2.bold()).multilineTextAlignment(.center)
                if !d.sub.isEmpty { Text(d.sub).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                PlayButtons(ids: ids, context: d.title).padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowSeparator(.hidden)

            ForEach(d.tracks) { t in
                TrackRow(track: t, ids: ids, context: d.title, number: d.numbered ? t.trackNo : nil, playlistID: d.playlistID)
            }
            .onMove(perform: d.playlistID.map { pid in { from, to in lib.move(in: pid, from: from, to: to) } })

            if d.tracks.isEmpty {
                Text(d.playlistID != nil ? "곡 옆 ⋯ → ‘목록에 추가’로 담거나, 오른쪽 위 메뉴에서 새 음악을 바로 이 목록에 넣을 수 있어요." : "곡이 없어요.")
                    .font(.subheadline).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(d.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if d.playlistID != nil && !d.tracks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { player.enqueue(ids, next: true) } label: { Label("다음에 재생", systemImage: "text.insert") }
                    Button { player.enqueue(ids, next: false) } label: { Label("대기열 끝에 추가", systemImage: "text.append") }
                    if let pid = d.playlistID {
                        Button { ui.importMusic(into: pid) } label: { Label("새 음악을 이 목록에 추가", systemImage: "plus") }
                        Button { newName = d.title; renaming = true } label: { Label("이름 바꾸기", systemImage: "pencil") }
                        Button(role: .destructive) { confirmDelete = true } label: { Label("목록 삭제", systemImage: "trash") }
                    } else {
                        AddToPlaylistMenu(ids: ids)
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("목록 이름", isPresented: $renaming) {
            TextField("이름", text: $newName)
            Button("저장") { if let pid = d.playlistID { lib.rename(pid, to: newName) } }
            Button("취소", role: .cancel) {}
        }
        .confirmationDialog("‘\(d.title)’ 목록을 지울까요?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("목록 삭제", role: .destructive) { if let pid = d.playlistID { lib.deletePlaylist(pid); dismiss() } }
        } message: { Text("곡은 보관함에 남아요.") }
    }
}

// MARK: - 공통 부품

struct PlayButtons: View {
    let ids: [String]
    let context: String
    @Environment(Player.self) private var player
    var body: some View {
        HStack(spacing: 12) {
            Button { player.start(ids, at: nil, shuffle: false, context: context) } label: {
                Label("순서대로 재생", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            Button { player.start(ids, at: nil, shuffle: true, context: context) } label: {
                Label("섞어서 재생", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
        }
        .font(.headline)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(ids.isEmpty)
    }
}

struct TrackRow: View {
    let track: Track
    let ids: [String]
    let context: String
    var number: Int? = nil
    var playlistID: String? = nil
    @Environment(Player.self) private var player
    @Environment(Library.self) private var lib
    @Environment(UIState.self) private var ui

    var body: some View {
        let isCur = player.currentID == track.id
        HStack(spacing: 8) {
            Button {
                if isCur {
                    if player.isPlaying { player.showNowPlaying = true } else { player.play() }
                } else {
                    player.start(ids, at: track.id, context: context)
                }
            } label: {
                HStack(spacing: 12) {
                    if let number {
                        Text(number > 0 ? "\(number)" : "–").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 30)
                    } else {
                        ArtView(id: track.artID, size: 48)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if track.fav { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(Color.brand) }
                            Text(track.title).fontWeight(.medium).foregroundStyle(isCur ? Color.brand : Color.primary).lineLimit(1)
                        }
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isCur && player.isPlaying {
                        Image(systemName: "waveform").foregroundStyle(Color.brand).symbolEffect(.variableColor.iterative)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu { TrackMenuItems(track: track, playlistID: playlistID) } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.title) 메뉴")
        }
        .contextMenu { TrackMenuItems(track: track, playlistID: playlistID) }
        .swipeActions(edge: .leading) {
            Button { player.enqueue([track.id], next: true) } label: { Label("다음에 재생", systemImage: "text.insert") }.tint(.indigo)
        }
        .swipeActions(edge: .trailing) {
            if let playlistID {
                Button { lib.remove(track.id, from: playlistID) } label: { Label("빼기", systemImage: "minus.circle") }.tint(.orange)
            } else {
                Button { ui.deleteID = track.id } label: { Label("삭제", systemImage: "trash") }.tint(.red)
            }
        }
    }

    private var subtitle: String {
        if number != nil { return [track.displayArtist, fmtTime(track.duration)].joined(separator: " · ") }
        return [track.displayArtist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct TrackMenuItems: View {
    let track: Track
    var playlistID: String? = nil
    var showNav = false
    @Environment(Player.self) private var player
    @Environment(Library.self) private var lib
    @Environment(UIState.self) private var ui

    var body: some View {
        Button { player.enqueue([track.id], next: true) } label: { Label("다음에 재생", systemImage: "text.insert") }
        Button { player.enqueue([track.id], next: false) } label: { Label("대기열 끝에 추가", systemImage: "text.append") }
        Button { lib.toggleFav(track.id) } label: { Label(track.fav ? "좋아요 취소" : "좋아요", systemImage: track.fav ? "heart.slash" : "heart") }
        AddToPlaylistMenu(ids: [track.id])
        if showNav {
            if !track.album.isEmpty {
                Button { ui.open(.album(track.albumKey)) } label: { Label("앨범 보기", systemImage: "square.stack") }
            }
            Button { ui.open(.artist(track.artistName)) } label: { Label("가수 보기", systemImage: "music.mic") }
        }
        Button { ui.editID = track.id } label: { Label("정보·가사 편집", systemImage: "pencil") }
        if let playlistID {
            Button(role: .destructive) { lib.remove(track.id, from: playlistID) } label: { Label("이 목록에서 빼기", systemImage: "minus.circle") }
        }
        Button(role: .destructive) { ui.deleteID = track.id } label: { Label("이 기기에서 삭제", systemImage: "trash") }
    }
}

struct AddToPlaylistMenu: View {
    let ids: [String]
    @Environment(Library.self) private var lib
    @Environment(UIState.self) private var ui
    var body: some View {
        Menu {
            ForEach(lib.playlists) { p in Button(p.name) { lib.add(ids, to: p.id) } }
            Divider()
            Button { ui.newListName = ""; ui.newListFor = ids } label: { Label("새 목록…", systemImage: "plus") }
        } label: { Label("목록에 추가", systemImage: "text.badge.plus") }
    }
}

/// 곡 편집·삭제·새 목록 대화상자 (지금 재생 화면이 열려 있으면 그 위에 띄워요)
struct TrackActions: ViewModifier {
    let inNowPlaying: Bool
    @Environment(UIState.self) private var ui
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        @Bindable var ui = ui
        let active = player.showNowPlaying == inNowPlaying
        content
            .sheet(item: Binding(get: { active ? ui.editID.map(IDBox.init) : nil }, set: { if $0 == nil { ui.editID = nil } })) {
                EditTrackView(trackID: $0.id)
            }
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { active && ui.deleteID != nil }, set: { if !$0 { ui.deleteID = nil } }),
                                titleVisibility: .visible, presenting: ui.deleteID) { id in
                Button("삭제", role: .destructive) {
                    player.removeTrack(id)
                    lib.delete(id)
                    Toaster.shared.show("삭제했어요")
                }
            } message: { _ in Text("파일이 이 기기에서 지워져요.") }
            .alert("새 목록", isPresented: Binding(get: { active && ui.newListFor != nil }, set: { if !$0 { ui.newListFor = nil } }),
                   presenting: ui.newListFor) { ids in
                TextField("이름 (예: 운동, 출근길)", text: $ui.newListName)
                Button("만들기") {
                    let n = ui.newListName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    let p = lib.createPlaylist(n)
                    if ids.isEmpty { Toaster.shared.show("‘\(n)’ 목록을 만들었어요") } else { lib.add(ids, to: p.id) }
                }
                Button("취소", role: .cancel) {}
            }
    }

    private var deleteTitle: String {
        ui.deleteID.flatMap { lib.track($0) }.map { "‘\($0.title)’을(를) 삭제할까요?" } ?? "삭제할까요?"
    }
}

struct IDBox: Identifiable { let id: String }

extension View {
    func trackActions(inNowPlaying: Bool) -> some View { modifier(TrackActions(inNowPlaying: inNowPlaying)) }
}

struct ArtView: View {
    let id: String?
    var size: CGFloat? = nil
    var corner: CGFloat = 8
    var round = false
    var placeholder = "music.note"
    @State private var img: UIImage?

    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: placeholder).font(.system(size: (size ?? 120) * 0.38)).foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: round ? (size ?? 200) / 2 : corner, style: .continuous))
            .task(id: id) {
                if let c = ArtCache.shared.cached(id) { img = c; return }
                img = nil
                let i = id
                img = await Task.detached(priority: .userInitiated) { ArtCache.shared.image(i) }.value
            }
    }
}

struct Tile: View {
    let icon: String
    var size: CGFloat = 48
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 1, green: 0.48, blue: 0.27), Color(red: 1, green: 0.18, blue: 0.46)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay { Image(systemName: icon).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white) }
    }
}

struct ArtistLabel: View {
    let a: Artist
    var body: some View {
        HStack(spacing: 12) {
            ArtView(id: a.artID, size: 48, round: true, placeholder: "music.mic")
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).fontWeight(.medium).lineLimit(1)
                Text("\(a.count)곡").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct AlbumLabel: View {
    let a: Album
    var body: some View {
        HStack(spacing: 12) {
            ArtView(id: a.artID, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).fontWeight(.medium).lineLimit(1)
                Text(a.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct EmptyLibrary: View {
    @Environment(UIState.self) private var ui
    var body: some View {
        ContentUnavailableView {
            Label("아직 음악이 없어요", systemImage: "music.note")
        } description: {
            Text("‘파일’ 앱에 있는 음악을 골라 추가하세요.\n‘파일’ 앱 → 나의 iPhone → 내 음악 폴더에 넣어도 자동으로 들어와요.")
        } actions: {
            Button("음악 추가") { ui.importMusic() }.buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - 미니 플레이어

struct MiniPlayer: View {
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player

    var body: some View {
        let t = player.currentID.flatMap { lib.track($0) }
        let p = player.duration > 0 ? min(1, player.time / player.duration) : 0
        HStack(spacing: 10) {
            ArtView(id: t?.artID, size: 44, corner: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    if player.shuffle { Image(systemName: "shuffle").foregroundStyle(Color.brand).accessibilityLabel("셔플 켜짐") }
                    if player.repeatMode != .off { Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").foregroundStyle(Color.brand) }
                    Text(t?.displayArtist ?? "").foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.caption)
            }
            Spacer(minLength: 0)
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(player.isPlaying ? "일시정지" : "재생")
            Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44) }
                .accessibilityLabel("다음 곡")
        }
        .buttonStyle(.plain)
        .padding(.leading, 8).padding(.vertical, 6).padding(.trailing, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { g in
                Capsule().fill(Color.brand).frame(width: max(0, (g.size.width - 24) * p), height: 2).offset(x: 12, y: g.size.height - 3)
            }
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .contentShape(Rectangle())
        .onTapGesture { player.showNowPlaying = true }
        .gesture(DragGesture(minimumDistance: 15).onEnded { if $0.translation.height < -25 { player.showNowPlaying = true } })
    }
}

// MARK: - 곡 정보 편집

struct EditTrackView: View {
    let trackID: String
    @Environment(Library.self) private var lib
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var lyrics = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("곡 정보") {
                    TextField("제목", text: $title)
                    TextField("가수", text: $artist)
                    TextField("앨범", text: $album)
                }
                Section {
                    TextEditor(text: $lyrics).frame(minHeight: 220)
                } header: { Text("가사") } footer: { Text("가사를 붙여넣으면 지금 재생 화면의 ‘가사’에서 볼 수 있어요.") }
                if let t = lib.track(trackID) {
                    Section("파일") {
                        LabeledContent("파일 이름", value: (t.path as NSString).lastPathComponent)
                        LabeledContent("길이", value: fmtTime(t.duration))
                        LabeledContent("재생 횟수", value: "\(t.plays)회")
                    }
                }
            }
            .navigationTitle("정보·가사 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("저장") { save(); dismiss() }.fontWeight(.semibold) }
            }
            .onAppear {
                guard !loaded, let t = lib.track(trackID) else { return }
                loaded = true
                title = t.title
                artist = t.artist
                album = t.album
                lyrics = t.lyrics ?? ""
            }
        }
    }

    private func save() {
        lib.update(trackID) { t in
            let a = artist.trimmingCharacters(in: .whitespaces)
            if a != t.artist { t.albumArtist = "" }
            let nt = title.trimmingCharacters(in: .whitespaces)
            if !nt.isEmpty { t.title = nt }
            t.artist = a
            t.album = album.trimmingCharacters(in: .whitespaces)
            let l = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
            t.lyrics = l.isEmpty ? nil : l
        }
        Player.shared.updateNowPlaying()
        Toaster.shared.show("저장했어요")
    }
}
