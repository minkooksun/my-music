import AVFoundation
import MediaPlayer
import SwiftUI

enum RepeatMode: String, Codable { case off, all, one }

@Observable final class Player {
    static let shared = Player()

    var queue: [String] = []
    var index: Int = -1
    var base: [String] = []
    var isPlaying = false
    var time: Double = 0
    var duration: Double = 0
    var shuffle = false
    var repeatMode: RepeatMode = .off
    var rate: Float = 1
    var sleepAt: Date?
    var sleepAtEnd = false
    var contextName = ""
    var showNowPlaying = false

    var currentID: String? { index >= 0 && index < queue.count ? queue[index] : nil }

    @ObservationIgnored let avp = AVPlayer()
    @ObservationIgnored private var loadedID: String?
    @ObservationIgnored private var resumeTime: Double = 0
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var durFixed = false
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var tokens: [Any] = []
    @ObservationIgnored private var statusObs: NSKeyValueObservation?
    @ObservationIgnored private var itemObs: NSKeyValueObservation?
    @ObservationIgnored private var timer: Timer?
    private var lib: Library { Library.shared }

    private struct Saved: Codable {
        var queue: [String], index: Int, base: [String], time: Double
        var shuffle: Bool, repeatMode: RepeatMode, rate: Float, context: String
    }

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        observe()
        setupRemote()
        restore()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkSleep() }
    }

    // MARK: 재생 시작

    func start(_ ids: [String], at id: String?, shuffle sh: Bool? = nil, context: String) {
        guard !ids.isEmpty else { return }
        base = ids
        contextName = context
        if let sh { shuffle = sh }
        buildQueue(around: id)
        playCurrent()
    }

    private func buildQueue(around id: String?) {
        if shuffle {
            var r = base.filter { $0 != id }.shuffled()
            if let id { r.insert(id, at: 0) }
            queue = r
            index = 0
        } else {
            queue = base
            index = id.flatMap { queue.firstIndex(of: $0) } ?? 0
        }
    }

    func playCurrent(at seek: Double = 0, autoplay: Bool = true) {
        guard let id = currentID else { stop(); return }
        guard let t = lib.track(id), FileManager.default.fileExists(atPath: lib.url(for: t).path) else {
            queue.remove(at: index)
            if index >= queue.count { index = 0 }
            if queue.isEmpty { stop() } else { playCurrent(at: 0, autoplay: autoplay) }
            return
        }
        let item = AVPlayerItem(url: lib.url(for: t))
        item.audioTimePitchAlgorithm = .spectral
        itemObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed { DispatchQueue.main.async { self?.failed(id) } }
        }
        avp.replaceCurrentItem(with: item)
        loadedID = id
        counted = false
        durFixed = false
        time = seek
        duration = t.duration
        if seek > 0 { avp.seek(to: CMTime(seconds: seek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        if autoplay { startPlayback() }
        updateNowPlaying()
        saveState(force: true)
    }

    private func startPlayback() {
        try? AVAudioSession.sharedInstance().setActive(true)
        avp.defaultRate = rate
        avp.playImmediately(atRate: rate)
    }

    // MARK: 조작

    func play() {
        guard currentID != nil else { toggle(); return }
        if loadedID != currentID {
            let s = resumeTime
            resumeTime = 0
            playCurrent(at: s)
        } else {
            startPlayback()
        }
    }
    func pause() {
        avp.pause()
        saveState(force: true)
    }
    func toggle() {
        if currentID == nil {
            let ids = lib.sorted(.recent).map(\.id)
            if !ids.isEmpty { start(ids, at: nil, context: "모든 곡") }
            return
        }
        if isPlaying { pause() } else { play() }
    }
    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        if index < queue.count - 1 {
            index += 1
        } else if auto && repeatMode == .off {
            avp.pause()
            avp.seek(to: .zero)
            time = 0
            Toaster.shared.show("목록을 다 들었어요")
            return
        } else {
            index = 0
        }
        playCurrent()
    }
    func prev() {
        if loadedID == currentID && time > 3 { seek(0); return }
        guard !queue.isEmpty else { return }
        index = index > 0 ? index - 1 : (repeatMode == .all ? queue.count - 1 : 0)
        playCurrent()
    }
    func seek(_ s: Double) {
        time = s
        if loadedID != currentID { resumeTime = s; return }
        avp.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }
    func stop() {
        avp.pause()
        avp.replaceCurrentItem(with: nil)
        loadedID = nil
        queue = []
        base = []
        index = -1
        time = 0
        duration = 0
        showNowPlaying = false
        updateNowPlaying()
        saveState(force: true)
    }

    // MARK: 대기열

    func enqueue(_ ids: [String], next: Bool) {
        let ids = ids.filter { lib.track($0) != nil }
        guard !ids.isEmpty else { return }
        guard let cur = currentID else {
            start(ids, at: ids[0], context: contextName.isEmpty ? "대기열" : contextName)
            return
        }
        for id in ids where id != cur {
            if let i = queue.firstIndex(of: id) {
                queue.remove(at: i)
                if i < index { index -= 1 }
            }
        }
        let ins = ids.filter { $0 != cur }
        if next { queue.insert(contentsOf: ins, at: index + 1) } else { queue.append(contentsOf: ins) }
        saveState(force: true)
        Toaster.shared.show(next ? "다음에 재생할게요" : "대기열 끝에 넣었어요")
    }
    func jump(to i: Int) {
        guard i >= 0, i < queue.count, i != index else { return }
        index = i
        playCurrent()
    }
    func removeFromQueue(at offs: IndexSet) {
        for i in offs.sorted(by: >) where i != index && i < queue.count {
            queue.remove(at: i)
            if i < index { index -= 1 }
        }
        saveState(force: true)
    }
    func moveInQueue(from: IndexSet, to: Int) {
        let cur = currentID
        queue.move(fromOffsets: from, toOffset: to)
        if let cur, let i = queue.firstIndex(of: cur) { index = i }
        saveState(force: true)
    }
    func removeTrack(_ id: String) {
        base.removeAll { $0 == id }
        if currentID == id { stop(); return }
        if let i = queue.firstIndex(of: id) {
            queue.remove(at: i)
            if i < index { index -= 1 }
        }
        saveState(force: true)
    }

    // MARK: 모드

    func toggleShuffle() {
        shuffle.toggle()
        if let id = currentID {
            if !base.contains(id) { base.insert(id, at: 0) }
            buildQueue(around: id)
        }
        saveState(force: true)
        Toaster.shared.show(shuffle ? "셔플 켬" : "셔플 끔")
    }
    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        saveState(force: true)
        Toaster.shared.show(["off": "반복 끔", "all": "전체 반복", "one": "한 곡 반복"][repeatMode.rawValue]!)
    }
    func setRate(_ r: Float) {
        rate = r
        avp.defaultRate = r
        if isPlaying { avp.rate = r }
        updateNowPlaying()
        saveState(force: true)
    }
    func setSleep(minutes: Int?) {
        sleepAtEnd = false
        sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        Toaster.shared.show(minutes == nil ? "수면 타이머를 껐어요" : "\(minutes!)분 뒤에 멈출게요")
    }
    func setSleepAtEnd() {
        sleepAt = nil
        sleepAtEnd = true
        Toaster.shared.show("지금 곡이 끝나면 멈출게요")
    }
    var sleepLabel: String? {
        if sleepAtEnd { return "곡 끝" }
        guard let s = sleepAt else { return nil }
        return "\(max(1, Int(ceil(s.timeIntervalSinceNow / 60))))분"
    }
    private func checkSleep() {
        if let s = sleepAt, Date() >= s {
            sleepAt = nil
            pause()
            Toaster.shared.show("수면 타이머로 멈췄어요")
        }
    }

    // MARK: 이벤트

    private func observe() {
        let nc = NotificationCenter.default
        tokens.append(avp.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            self?.tick(t.seconds)
        })
        tokens.append(nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            guard let self, let item = n.object as? AVPlayerItem, item === self.avp.currentItem else { return }
            self.itemEnded()
        })
        tokens.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended,
                  let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) else { return }
            self?.play()
        })
        tokens.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.pause()   // 이어폰을 빼면 멈춤
        })
        statusObs = avp.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let playing = p.timeControlStatus != .paused
                if playing != self.isPlaying {
                    self.isPlaying = playing
                    self.updateNowPlaying()
                }
            }
        }
    }

    private func tick(_ s: Double) {
        guard loadedID != nil, loadedID == currentID else { return }
        time = s.isFinite ? s : 0
        if let d = avp.currentItem?.duration.seconds, d.isFinite, d > 0 {
            duration = d
            if !durFixed, let id = loadedID {
                durFixed = true
                if let t = lib.track(id), abs(t.duration - d) > 1 { lib.update(id) { $0.duration = d } }
            }
        }
        if !counted && time > min(30, max(duration, 2) * 0.5) { countPlay() }
        saveState()
    }
    private func itemEnded() {
        countPlay()
        if sleepAtEnd {
            sleepAtEnd = false
            pause()
            Toaster.shared.show("수면 타이머: 곡이 끝나 멈췄어요")
            return
        }
        if repeatMode == .one { seek(0); startPlayback(); return }
        next(auto: true)
    }
    private func failed(_ id: String) {
        guard loadedID == id else { return }
        Toaster.shared.show("재생할 수 없는 파일이에요: \(lib.track(id)?.title ?? "")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if self?.loadedID == id { self?.next(auto: true) }
        }
    }
    private func countPlay() {
        guard !counted, let id = loadedID else { return }
        counted = true
        lib.update(id) { $0.plays += 1; $0.lastPlayed = .now }
    }

    // MARK: 잠금 화면 · 제어 센터

    func updateNowPlaying() {
        let c = MPNowPlayingInfoCenter.default()
        guard let id = currentID, let t = lib.track(id) else { c.nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.displayArtist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        if let img = ArtCache.shared.image(t.artID) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        c.nowPlayingInfo = info
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.prev(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime)
            return .success
        }
    }

    // MARK: 이어 듣기

    func saveState(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastSave) > 5 else { return }
        lastSave = Date()
        let s = Saved(queue: queue, index: index, base: base, time: loadedID == currentID ? time : resumeTime,
                      shuffle: shuffle, repeatMode: repeatMode, rate: rate, context: contextName)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: "player.state") }
    }
    private func restore() {
        guard let d = UserDefaults.standard.data(forKey: "player.state"),
              let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        shuffle = s.shuffle
        repeatMode = s.repeatMode
        rate = s.rate
        contextName = s.context
        let cur = s.index >= 0 && s.index < s.queue.count ? s.queue[s.index] : nil
        queue = s.queue.filter { lib.track($0) != nil }
        base = s.base.filter { lib.track($0) != nil }
        index = cur.flatMap { queue.firstIndex(of: $0) } ?? (queue.isEmpty ? -1 : 0)
        resumeTime = (cur != nil && currentID == cur) ? s.time : 0
        time = resumeTime
        if let id = currentID, let t = lib.track(id) { duration = t.duration }
        updateNowPlaying()
    }
}
