import Foundation
import AVFoundation
import UIKit
import SwiftUI

// MARK: - 경로

let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "wav", "aif", "aiff", "aifc", "caf", "mp4", "alac"]

enum Paths {
    static let fm = FileManager.default
    static let docs: URL = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support: URL = make(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    static let art: URL = make(support.appendingPathComponent("Artwork"))
    /// '파일' 앱 → 나의 iPhone → 내 음악 → 음악
    static let music: URL = make(docs.appendingPathComponent("음악"))
    static let libraryFile = support.appendingPathComponent("library.json")

    static func make(_ u: URL) -> URL {
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func relative(_ u: URL) -> String {
        let base = docs.resolvingSymlinksInPath().path
        let p = u.resolvingSymlinksInPath().path
        return p.hasPrefix(base + "/") ? String(p.dropFirst(base.count + 1)) : u.lastPathComponent
    }
    static func uniqueURL(in dir: URL, name: String) -> URL {
        var u = dir.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: u.path) {
            u = dir.appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return u
    }
}

// MARK: - 모델

struct Track: Codable, Identifiable, Hashable {
    var id: String
    var key: String          // 원래 파일 이름 + 크기 (중복 확인용)
    var path: String         // Documents 기준 상대 경로
    var title: String
    var artist: String = ""
    var album: String = ""
    var albumArtist: String = ""
    var trackNo: Int = 0
    var discNo: Int = 0
    var year: String = ""
    var duration: Double = 0
    var added: Date = .now
    var seq: Int = 0
    var size: Int64 = 0
    var artID: String? = nil
    var lyrics: String? = nil
    var fav: Bool = false
    var favAt: Date? = nil
    var plays: Int = 0
    var lastPlayed: Date? = nil

    var displayArtist: String { artist.isEmpty ? "알 수 없는 가수" : artist }
    var artistName: String { albumArtist.isEmpty ? displayArtist : albumArtist }
    var albumKey: String { (albumArtist.isEmpty ? artist : albumArtist).lowercased() + "|" + album.lowercased() }
}

struct Playlist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var ids: [String]
    var created: Date
}

struct Album: Identifiable, Hashable {
    var id: String { key }
    let key: String, name: String, artist: String, year: String, artID: String?, count: Int
}

struct Artist: Identifiable, Hashable {
    var id: String { name }
    let name: String, artID: String?, count: Int
}

enum SongSort: String, CaseIterable, Identifiable {
    case recent, title, artist, plays
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: "최근 추가순"
        case .title: "제목순"
        case .artist: "가수순"
        case .plays: "많이 들은 순"
        }
    }
}

enum SmartList: String, CaseIterable, Identifiable, Hashable {
    case fav, recent, played, top
    var id: String { rawValue }
    var name: String {
        switch self {
        case .fav: "좋아요"
        case .recent: "최근 추가"
        case .played: "최근 재생"
        case .top: "많이 들은 곡"
        }
    }
    var icon: String {
        switch self {
        case .fav: "heart.fill"
        case .recent: "sparkles"
        case .played: "clock.arrow.circlepath"
        case .top: "chart.bar.fill"
        }
    }
}

enum Route: Hashable {
    case album(String), artist(String), playlist(String), smart(SmartList)
}

struct DetailData {
    var title: String
    var sub: String = ""
    var artID: String? = nil
    var tracks: [Track] = []
    var numbered = false
    var playlistID: String? = nil
    var round = false
    var icon: String? = nil
}

// MARK: - 보관함

@Observable final class Library {
    static let shared = Library()

    var tracks: [Track] = []
    var playlists: [Playlist] = []
    var importStatus: String? = nil

    @ObservationIgnored private var index: [String: Int] = [:]
    @ObservationIgnored private var saveItem: DispatchWorkItem?
    @ObservationIgnored private var busy = false

    private struct Store: Codable { var tracks: [Track]; var playlists: [Playlist] }

    init() { load() }

    // 저장
    func load() {
        guard let d = try? Data(contentsOf: Paths.libraryFile),
              let s = try? JSONDecoder().decode(Store.self, from: d) else { return }
        tracks = s.tracks
        playlists = s.playlists
        reindex()
    }
    private func reindex() {
        var d: [String: Int] = [:]
        for (i, t) in tracks.enumerated() { d[t.id] = i }
        index = d
    }
    func save() {
        reindex()
        let s = Store(tracks: tracks, playlists: playlists)
        saveItem?.cancel()
        let w = DispatchWorkItem { Library.write(s) }
        saveItem = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    func saveNow() {
        saveItem?.cancel()
        Library.write(Store(tracks: tracks, playlists: playlists))
    }
    private static func write(_ s: Store) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Paths.libraryFile, options: .atomic) }
    }

    // 조회
    func track(_ id: String) -> Track? {
        if let i = index[id], i < tracks.count, tracks[i].id == id { return tracks[i] }
        return tracks.first { $0.id == id }
    }
    func url(for t: Track) -> URL { Paths.docs.appendingPathComponent(t.path) }
    func update(_ id: String, _ f: (inout Track) -> Void) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        f(&tracks[i])
        save()
    }

    static func coll(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
    static func albumOrder(_ a: Track, _ b: Track) -> Bool {
        let da = max(a.discNo, 1), db = max(b.discNo, 1)
        if da != db { return da < db }
        let ta = a.trackNo == 0 ? 999 : a.trackNo, tb = b.trackNo == 0 ? 999 : b.trackNo
        if ta != tb { return ta < tb }
        return coll(a.title, b.title)
    }
    func sorted(_ s: SongSort) -> [Track] {
        switch s {
        case .recent: return tracks.sorted { $0.added != $1.added ? $0.added > $1.added : $0.seq < $1.seq }
        case .title: return tracks.sorted { Library.coll($0.title, $1.title) }
        case .artist: return tracks.sorted {
            if $0.displayArtist != $1.displayArtist { return Library.coll($0.displayArtist, $1.displayArtist) }
            if $0.album != $1.album { return Library.coll($0.album, $1.album) }
            return Library.albumOrder($0, $1)
        }
        case .plays: return tracks.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : Library.coll($0.title, $1.title) }
        }
    }
    func albums() -> [Album] {
        var m: [String: [Track]] = [:]
        for t in tracks { m[t.albumKey, default: []].append(t) }
        return m.map { k, ts in
            let f = ts[0]
            return Album(key: k, name: f.album.isEmpty ? "알 수 없는 앨범" : f.album, artist: f.artistName,
                         year: ts.first { !$0.year.isEmpty }?.year ?? "", artID: ts.first { $0.artID != nil }?.artID, count: ts.count)
        }.sorted { Library.coll($0.name, $1.name) }
    }
    func artists() -> [Artist] {
        var m: [String: [Track]] = [:]
        for t in tracks { m[t.artistName, default: []].append(t) }
        return m.map { k, ts in Artist(name: k, artID: ts.first { $0.artID != nil }?.artID, count: ts.count) }
            .sorted { Library.coll($0.name, $1.name) }
    }
    func smart(_ s: SmartList) -> [Track] {
        switch s {
        case .fav: return tracks.filter(\.fav).sorted { ($0.favAt ?? .distantPast) > ($1.favAt ?? .distantPast) }
        case .recent: return Array(sorted(.recent).prefix(100))
        case .played: return Array(tracks.filter { $0.lastPlayed != nil }.sorted { $0.lastPlayed! > $1.lastPlayed! }.prefix(100))
        case .top: return Array(tracks.filter { $0.plays > 0 }.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }.prefix(100))
        }
    }
    func tracks(of p: Playlist) -> [Track] { p.ids.compactMap { track($0) } }

    func detail(_ r: Route) -> DetailData {
        var d: DetailData
        switch r {
        case .album(let k):
            let ts = tracks.filter { $0.albumKey == k }.sorted(by: Library.albumOrder)
            let f = ts.first
            d = DetailData(title: (f?.album.isEmpty ?? true) ? "알 수 없는 앨범" : f!.album)
            d.sub = [f?.artistName ?? "", ts.first { !$0.year.isEmpty }?.year ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            d.artID = ts.first { $0.artID != nil }?.artID
            d.tracks = ts
            d.numbered = true
        case .artist(let n):
            let ts = tracks.filter { $0.artistName == n }.sorted {
                $0.album != $1.album ? Library.coll($0.album, $1.album) : Library.albumOrder($0, $1)
            }
            d = DetailData(title: n)
            d.sub = "앨범 \(Set(ts.map(\.albumKey)).count)개"
            d.artID = ts.first { $0.artID != nil }?.artID
            d.tracks = ts
            d.round = true
        case .smart(let s):
            d = DetailData(title: s.name)
            d.tracks = smart(s)
            d.icon = s.icon
        case .playlist(let id):
            let p = playlists.first { $0.id == id }
            d = DetailData(title: p?.name ?? "목록")
            d.tracks = p.map(tracks(of:)) ?? []
            d.artID = d.tracks.first { $0.artID != nil }?.artID
            d.playlistID = p?.id
            if d.artID == nil { d.icon = "music.note.list" }
        }
        d.sub = [d.sub, summary(d.tracks)].filter { !$0.isEmpty }.joined(separator: " · ")
        return d
    }

    var storageText: String {
        let used = tracks.reduce(Int64(0)) { $0 + $1.size }
        let free = (try? Paths.docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        let f = ByteCountFormatter()
        return "음악 \(tracks.count)곡 · \(f.string(fromByteCount: used)) 사용 · 남은 공간 \(f.string(fromByteCount: free))"
    }

    // 좋아요 · 목록
    func toggleFav(_ id: String) {
        var on = false
        update(id) { $0.fav.toggle(); $0.favAt = .now; on = $0.fav }
        Toaster.shared.show(on ? "좋아요 목록에 담았어요" : "좋아요를 취소했어요")
    }
    @discardableResult func createPlaylist(_ name: String) -> Playlist {
        let p = Playlist(id: UUID().uuidString, name: name, ids: [], created: .now)
        playlists.append(p)
        save()
        return p
    }
    func add(_ ids: [String], to pid: String, quiet: Bool = false) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        var n = 0
        for id in ids where !playlists[i].ids.contains(id) { playlists[i].ids.append(id); n += 1 }
        save()
        if !quiet { Toaster.shared.show(n > 0 ? "‘\(playlists[i].name)’에 \(n)곡 담았어요" : "이미 들어 있어요") }
    }
    func remove(_ id: String, from pid: String) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].ids.removeAll { $0 == id }
        save()
    }
    func move(in pid: String, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        var ids = tracks(of: playlists[i]).map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        playlists[i].ids = ids
        save()
    }
    func rename(_ pid: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].name = n
        save()
    }
    func deletePlaylist(_ pid: String) { playlists.removeAll { $0.id == pid }; save() }
    func deletePlaylists(at o: IndexSet) { playlists.remove(atOffsets: o); save() }
    func movePlaylists(from: IndexSet, to: Int) { playlists.move(fromOffsets: from, toOffset: to); save() }

    // 삭제
    private func removeRecord(_ id: String) {
        guard let t = track(id) else { return }
        tracks.removeAll { $0.id == id }
        for i in playlists.indices { playlists[i].ids.removeAll { $0 == id } }
        if let a = t.artID, !tracks.contains(where: { $0.artID == a }) {
            try? FileManager.default.removeItem(at: Paths.art.appendingPathComponent(a + ".jpg"))
            ArtCache.shared.remove(a)
        }
        save()
    }
    func delete(_ id: String) {
        if let t = track(id) { try? FileManager.default.removeItem(at: url(for: t)) }
        removeRecord(id)
    }
    func wipeAll() {
        for t in tracks { try? FileManager.default.removeItem(at: url(for: t)) }
        try? FileManager.default.removeItem(at: Paths.art)
        _ = Paths.make(Paths.art)
        ArtCache.shared.clear()
        tracks = []
        playlists = []
        saveNow()
        Toaster.shared.show("모두 지웠어요")
    }

    // MARK: 가져오기

    static func audioFiles(in u: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return audioExtensions.contains(u.pathExtension.lowercased()) ? [u] : [] }
        var out: [URL] = []
        if let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            while let f = en.nextObject() as? URL {
                if audioExtensions.contains(f.pathExtension.lowercased()) { out.append(f) }
            }
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
    private static func fileSize(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
    private func albumArtMap() -> [String: String] {
        var m: [String: String] = [:]
        for t in tracks where !t.album.isEmpty { if let a = t.artID, m[t.albumKey] == nil { m[t.albumKey] = a } }
        return m
    }
    private func backfillArt(_ m: [String: String]) {
        for i in tracks.indices where tracks[i].artID == nil && !tracks[i].album.isEmpty {
            if let a = m[tracks[i].albumKey] { tracks[i].artID = a }
        }
    }
    @MainActor private func lock() async {
        while busy { try? await Task.sleep(for: .milliseconds(150)) }
        busy = true
    }

    /// '파일' 앱에서 고른 곡·폴더를 앱 안으로 복사해 보관함에 넣어요.
    @MainActor func importURLs(_ urls: [URL], into playlistID: String?) async {
        await lock()
        defer { busy = false; importStatus = nil }
        var scoped: [URL] = []
        var files: [URL] = []
        for u in urls {
            if u.startAccessingSecurityScopedResource() { scoped.append(u) }
            files += Library.audioFiles(in: u)
        }
        defer { for u in scoped { u.stopAccessingSecurityScopedResource() } }
        guard !files.isEmpty else { Toaster.shared.show("음악 파일을 찾지 못했어요"); return }

        var ok = 0, dup = 0, fail = 0
        var ids: [String] = []
        var artMap = albumArtMap()
        let batch = Date()
        for (i, f) in files.enumerated() {
            importStatus = "음악 추가 중… \(i + 1)/\(files.count)"
            let size = Library.fileSize(f)
            let key = f.lastPathComponent + ":\(size)"
            if let ex = tracks.first(where: { $0.key == key }) { dup += 1; ids.append(ex.id); continue }
            let dest = Paths.uniqueURL(in: Paths.music, name: f.lastPathComponent)
            do {
                try await Task.detached { try FileManager.default.copyItem(at: f, to: dest) }.value
            } catch { fail += 1; continue }
            let t = await makeTrack(at: dest, key: key, size: size, batch: batch, seq: i, artMap: &artMap)
            tracks.append(t)
            ids.append(t.id)
            ok += 1
            if ok % 20 == 0 { save() }
        }
        backfillArt(artMap)
        if let pid = playlistID { add(ids, to: pid, quiet: true) }
        save()
        var msg = "\(ok)곡 추가했어요"
        if dup > 0 { msg += " · \(dup)곡은 이미 있어요" }
        if fail > 0 { msg += " · \(fail)곡 실패" }
        Toaster.shared.show(msg)
    }

    /// '파일' 앱이나 Mac Finder로 앱 폴더에 직접 넣은 곡을 찾아 보관함에 넣고, 지워진 곡은 빼요.
    @MainActor func scanDocuments() async {
        if busy { return }
        await lock()
        defer { busy = false; importStatus = nil }
        _ = Paths.music
        let files = Library.audioFiles(in: Paths.docs)
        var byRel: [String: URL] = [:]
        for f in files { byRel[Paths.relative(f)] = f }
        // 폴더를 읽지 못한 경우(잠금 직후 등)에는 아무것도 지우지 않아요
        if !(files.isEmpty && !tracks.isEmpty) {
            let missing = tracks.filter { byRel[$0.path] == nil && !FileManager.default.fileExists(atPath: url(for: $0).path) }.map(\.id)
            for id in missing { Player.shared.removeTrack(id); removeRecord(id) }
        }
        let known = Set(tracks.map(\.path))
        let new = byRel.filter { !known.contains($0.key) }.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        guard !new.isEmpty else { return }
        var artMap = albumArtMap()
        let batch = Date()
        for (i, (_, u)) in new.enumerated() {
            importStatus = "새 음악 정리 중… \(i + 1)/\(new.count)"
            let size = Library.fileSize(u)
            let t = await makeTrack(at: u, key: u.lastPathComponent + ":\(size)", size: size, batch: batch, seq: i, artMap: &artMap)
            tracks.append(t)
        }
        backfillArt(artMap)
        save()
        Toaster.shared.show("새 음악 \(new.count)곡을 보관함에 넣었어요")
    }

    @MainActor private func makeTrack(at url: URL, key: String, size: Int64, batch: Date, seq: Int, artMap: inout [String: String]) async -> Track {
        let m = await MetaReader.read(url)
        var t = Track(id: UUID().uuidString, key: key, path: Paths.relative(url),
                      title: m.title ?? url.deletingPathExtension().lastPathComponent)
        t.artist = m.artist ?? ""
        t.album = m.album ?? ""
        t.albumArtist = m.albumArtist ?? ""
        t.trackNo = m.track
        t.discNo = m.disc
        t.year = m.year
        t.duration = m.duration
        t.added = batch
        t.seq = seq
        t.size = size
        t.lyrics = m.lyrics
        if !t.album.isEmpty, let a = artMap[t.albumKey] {
            t.artID = a
        } else if let d = m.artwork, let a = await ArtCache.shared.store(d) {
            t.artID = a
            if !t.album.isEmpty { artMap[t.albumKey] = a }
        }
        return t
    }
}

func summary(_ ts: [Track]) -> String {
    let d = ts.reduce(0) { $0 + $1.duration }
    return d > 0 ? "\(ts.count)곡 · \(longDur(d))" : "\(ts.count)곡"
}
func fmtTime(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let t = Int(s), h = t / 3600, m = (t % 3600) / 60, x = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
}
func longDur(_ s: Double) -> String {
    if s < 60 { return "\(Int(s.rounded()))초" }
    let m = Int((s / 60).rounded())
    return m >= 60 ? "\(m / 60)시간 \(m % 60)분" : "\(m)분"
}

// MARK: - 앨범 표지

final class ArtCache {
    static let shared = ArtCache()
    private let cache = NSCache<NSString, UIImage>()

    func cached(_ id: String?) -> UIImage? { id.flatMap { cache.object(forKey: $0 as NSString) } }
    func image(_ id: String?) -> UIImage? {
        guard let id else { return nil }
        if let i = cache.object(forKey: id as NSString) { return i }
        guard let i = UIImage(contentsOfFile: Paths.art.appendingPathComponent(id + ".jpg").path) else { return nil }
        cache.setObject(i, forKey: id as NSString)
        return i
    }
    func remove(_ id: String) { cache.removeObject(forKey: id as NSString) }
    func clear() { cache.removeAllObjects() }

    /// 표지를 600px JPEG로 줄여 저장하고 ID를 돌려줘요.
    func store(_ data: Data) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            guard let img = UIImage(data: data), img.size.width > 0 else { return nil }
            let s = min(1, 600 / max(img.size.width, img.size.height))
            let size = CGSize(width: max(1, (img.size.width * s).rounded()), height: max(1, (img.size.height * s).rounded()))
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1
            fmt.opaque = true
            let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpg = out.jpegData(compressionQuality: 0.86) else { return nil }
            let id = "a" + UUID().uuidString
            do { try jpg.write(to: Paths.art.appendingPathComponent(id + ".jpg")) } catch { return nil }
            return id
        }.value
    }
}

// MARK: - 태그 읽기

struct Meta {
    var title: String?, artist: String?, album: String?, albumArtist: String?
    var track = 0, disc = 0
    var year = ""
    var duration: Double = 0
    var lyrics: String?
    var artwork: Data?
}

enum MetaReader {
    static func read(_ url: URL) async -> Meta {
        var m = Meta()
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.seconds.isFinite { m.duration = d.seconds }
        let common = (try? await asset.load(.commonMetadata)) ?? []
        var all = (try? await asset.load(.metadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for f in formats { all += (try? await asset.loadMetadata(for: f)) ?? [] }
        }
        m.title = await string(common + all, [.commonIdentifierTitle, .id3MetadataTitleDescription, .iTunesMetadataSongName])
        m.artist = await string(common + all, [.commonIdentifierArtist, .id3MetadataLeadPerformer, .iTunesMetadataArtist])
        m.album = await string(common + all, [.commonIdentifierAlbumName, .id3MetadataAlbumTitle, .iTunesMetadataAlbum])
        m.albumArtist = await string(all, [.id3MetadataBand, .iTunesMetadataAlbumArtist])
        m.track = await number(all, [.id3MetadataTrackNumber, .iTunesMetadataTrackNumber])
        m.disc = await number(all, [.id3MetadataPartOfASet, .iTunesMetadataDiscNumber])
        m.year = String((await string(common + all, [.id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate, .quickTimeMetadataYear, .commonIdentifierCreationDate]) ?? "").prefix(4))
        m.lyrics = await string(all, [.id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics])
        if m.lyrics == nil {   // 일부 프로그램은 가사를 TXXX(LYRICS) 칸에 저장해요
            for i in AVMetadataItem.metadataItems(from: all, filteredByIdentifier: .id3MetadataUserText) {
                let info = ((try? await i.load(.extraAttributes))?[.info] as? String ?? "").uppercased()
                if ["LYRICS", "UNSYNCEDLYRICS", "USLT"].contains(info), let s = try? await i.load(.stringValue), !s.isEmpty { m.lyrics = s; break }
            }
        }
        if m.lyrics == nil, let l = try? await asset.load(.lyrics), !l.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { m.lyrics = l }
        for i in AVMetadataItem.metadataItems(from: common + all, filteredByIdentifier: .commonIdentifierArtwork) + AVMetadataItem.metadataItems(from: all, filteredByIdentifier: .id3MetadataAttachedPicture) {
            if let d = try? await i.load(.dataValue), d.count > 100 { m.artwork = d; break }
        }
        if url.pathExtension.lowercased() == "flac" { flac(url, into: &m) }
        return m
    }

    private static func string(_ items: [AVMetadataItem], _ ids: [AVMetadataIdentifier]) async -> String? {
        for id in ids {
            for i in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                if let s = try? await i.load(.stringValue) {
                    let v = s.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { return fixKorean(v) }
                }
            }
        }
        return nil
    }
    private static func number(_ items: [AVMetadataItem], _ ids: [AVMetadataIdentifier]) async -> Int {
        for id in ids {
            for i in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                if let s = try? await i.load(.stringValue), let n = Int(s.prefix { $0.isNumber }), n > 0 { return n }
                if let n = try? await i.load(.numberValue), n.intValue > 0 { return n.intValue }
                if let d = try? await i.load(.dataValue), d.count >= 4 {
                    let n = Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3])
                    if n > 0 { return n }
                }
            }
        }
        return 0
    }

    /// 옛 MP3의 EUC-KR 한글 태그가 깨져 보이면 바로잡아요.
    static func fixKorean(_ s: String) -> String {
        let sc = s.unicodeScalars
        guard sc.allSatisfy({ $0.value < 256 }), sc.contains(where: { $0.value >= 0x80 }) else { return s }
        let bytes = sc.map { UInt8($0.value) }
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        if let k = String(data: Data(bytes), encoding: enc), k.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return k }
        return s
    }

    /// FLAC(Vorbis comment·그림) 읽기
    static func flac(_ url: URL, into m: inout Meta) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        guard let magic = try? h.read(upToCount: 4), magic == Data("fLaC".utf8) else { return }
        for _ in 0..<64 {
            guard let hd = try? h.read(upToCount: 4), hd.count == 4 else { return }
            let b = [UInt8](hd)
            let last = b[0] & 0x80 != 0, type = b[0] & 0x7f
            let len = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if type == 4 || (type == 6 && m.artwork == nil) {
                guard let body = try? h.read(upToCount: len), body.count == len else { return }
                let d = [UInt8](body)
                func le(_ p: Int) -> Int { Int(d[p]) | Int(d[p + 1]) << 8 | Int(d[p + 2]) << 16 | Int(d[p + 3]) << 24 }
                func be(_ p: Int) -> Int { Int(d[p]) << 24 | Int(d[p + 1]) << 16 | Int(d[p + 2]) << 8 | Int(d[p + 3]) }
                if type == 4, d.count >= 8 {
                    var p = 4 + le(0)
                    guard p + 4 <= d.count else { continue }
                    let n = le(p); p += 4
                    for _ in 0..<n {
                        guard p + 4 <= d.count else { break }
                        let l = le(p); p += 4
                        guard l >= 0, p + l <= d.count else { break }
                        let s = String(decoding: d[p..<(p + l)], as: UTF8.self); p += l
                        guard let eq = s.firstIndex(of: "=") else { continue }
                        let k = s[..<eq].uppercased()
                        let v = String(s[s.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if v.isEmpty { continue }
                        switch k {
                        case "TITLE": if m.title == nil { m.title = v }
                        case "ARTIST": if m.artist == nil { m.artist = v }
                        case "ALBUM": if m.album == nil { m.album = v }
                        case "ALBUMARTIST", "ALBUM ARTIST": if m.albumArtist == nil { m.albumArtist = v }
                        case "TRACKNUMBER": if m.track == 0 { m.track = Int(v.prefix { $0.isNumber }) ?? 0 }
                        case "DISCNUMBER": if m.disc == 0 { m.disc = Int(v.prefix { $0.isNumber }) ?? 0 }
                        case "DATE", "YEAR": if m.year.isEmpty { m.year = String(v.prefix(4)) }
                        case "LYRICS", "UNSYNCEDLYRICS": if m.lyrics == nil { m.lyrics = v }
                        default: break
                        }
                    }
                } else if type == 6, d.count >= 32 {
                    var p = 4
                    let ml = be(p); p += 4 + ml
                    guard p + 4 <= d.count else { continue }
                    let dl = be(p); p += 4 + dl + 16
                    guard p + 4 <= d.count else { continue }
                    let l = be(p); p += 4
                    guard l > 0, p + l <= d.count else { continue }
                    m.artwork = Data(d[p..<(p + l)])
                }
            } else if let off = try? h.offset() {
                try? h.seek(toOffset: off + UInt64(len))
            }
            if last { return }
        }
    }
}

// MARK: - 알림 · 화면 상태

@Observable final class Toaster {
    static let shared = Toaster()
    var message: String?
    @ObservationIgnored private var work: DispatchWorkItem?
    func show(_ s: String) {
        message = s
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.message = nil }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: w)
    }
}

@Observable final class UIState {
    static let shared = UIState()
    var tab = 0
    var paths: [[Route]] = [[], [], [], []]
    var editID: String?
    var deleteID: String?
    var newListFor: [String]?
    var newListName = ""
    var showImporter = false
    var importTarget: String?

    func open(_ r: Route) {
        Player.shared.showNowPlaying = false
        paths[tab].append(r)
    }
    func importMusic(into pid: String? = nil) {
        importTarget = pid
        showImporter = true
    }
}

extension Color {
    static let brand = Color(red: 1, green: 0.369, blue: 0.227)
}
