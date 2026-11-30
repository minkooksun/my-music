import SwiftUI

struct NowPlayingView: View {
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0          // 0 표지 · 1 가사 · 2 대기열
    @State private var scrub: Double?
    @State private var tint = Color(white: 0.25)
    @State private var dragX: CGFloat = 0

    var body: some View {
        let t = player.currentID.flatMap { lib.track($0) }
        ZStack {
            LinearGradient(colors: [tint, tint.opacity(0.6), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: tint)
            VStack(spacing: 0) {
                header(t)
                stage(t).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 12)
                info(t)
                scrubber
                controls
                extras.padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .presentationDragIndicator(.visible)
        .task(id: t?.artID) { tint = await Self.color(for: t?.artID) }
        .overlay(alignment: .top) { StatusOverlay() }
        .trackActions(inNowPlaying: true)
        .onChange(of: player.currentID) { _, new in if new == nil { dismiss() } }
    }

    // 맨 위: 닫기 · 재생 중인 목록 · 메뉴
    @ViewBuilder private func header(_ t: Track?) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("닫기")
            Spacer()
            VStack(spacing: 0) {
                Text("재생 중").font(.caption2).opacity(0.7)
                Text(player.contextName.isEmpty ? "내 음악" : player.contextName).font(.caption.weight(.semibold)).lineLimit(1)
            }
            Spacer()
            if let t {
                Menu { TrackMenuItems(track: t, showNav: true) } label: {
                    Image(systemName: "ellipsis").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("곡 메뉴")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
    }

    // 가운데: 앨범 표지 / 가사 / 대기열
    @ViewBuilder private func stage(_ t: Track?) -> some View {
        switch mode {
        case 1:
            let ly = t?.lyrics ?? ""
            ScrollView {
                Text(ly.isEmpty ? "가사가 없어요.\n\n오른쪽 위 ⋯ → ‘정보·가사 편집’에서 가사를 붙여넣을 수 있어요." : ly)
                    .font(ly.isEmpty ? .body : .title3.weight(.bold))
                    .opacity(ly.isEmpty ? 0.7 : 1)
                    .lineSpacing(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
        case 2:
            QueuePanel()
        default:
            GeometryReader { g in
                let side = min(g.size.width, g.size.height)
                ArtView(id: t?.artID, size: side, corner: 14)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                    .scaleEffect(player.isPlaying ? 1 : 0.84)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                    .offset(x: dragX)
                    .frame(width: g.size.width, height: g.size.height)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 20)
                            .onChanged { v in
                                if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width * 0.4 }
                            }
                            .onEnded { v in
                                let w = v.translation.width
                                if abs(w) > 60 && abs(w) > abs(v.translation.height) { w < 0 ? player.next() : player.prev() }
                                withAnimation(.spring) { dragX = 0 }
                            }
                    )
            }
        }
    }

    @ViewBuilder private func info(_ t: Track?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t?.title ?? "").font(.title2.weight(.bold)).lineLimit(1)
                Text([t?.displayArtist ?? "", t?.album ?? ""].filter { !$0.isEmpty }.joined(separator: " — "))
                    .opacity(0.7).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { if let id = t?.id { lib.toggleFav(id) } } label: {
                Image(systemName: t?.fav == true ? "heart.fill" : "heart").font(.title2)
                    .foregroundStyle(t?.fav == true ? Color.brand : Color.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .symbolEffect(.bounce, value: t?.fav == true)
            .accessibilityLabel(t?.fav == true ? "좋아요 취소" : "좋아요")
        }
    }

    private var scrubber: some View {
        let d = max(player.duration, 0.1)
        let cur = min(scrub ?? player.time, d)
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { cur }, set: { scrub = $0 }), in: 0...d) { editing in
                if !editing, let s = scrub { player.seek(s); scrub = nil }
            }
            .tint(.white)
            HStack {
                Text(fmtTime(cur))
                Spacer()
                Text("-" + fmtTime(max(0, player.duration - cur)))
            }
            .font(.caption.monospacedDigit())
            .opacity(0.65)
        }
        .padding(.top, 14)
    }

    /// 켜진 버튼은 주황 배경 + 흰 아이콘, 꺼진 버튼은 흐린 아이콘만
    private func modeIcon(_ name: String, on: Bool) -> some View {
        Image(systemName: name).font(.title3.weight(.semibold))
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.55))
            .frame(width: 44, height: 44)
            .background(Circle().fill(on ? Color.brand : Color.clear))
    }

    private var modeText: String {
        let s = player.shuffle ? "셔플 켜짐" : "순서대로"
        let r = ["off": "반복 꺼짐", "all": "목록 반복", "one": "한 곡 반복"][player.repeatMode.rawValue]!
        return "\(s) · \(r)"
    }

    private var controls: some View {
        VStack(spacing: 2) {
            controlButtons
            Text(modeText).font(.caption.weight(.semibold)).opacity(0.7)
                .accessibilityLabel("재생 방식: \(modeText)")
        }
    }

    private var controlButtons: some View {
        HStack {
            Button { player.toggleShuffle() } label: { modeIcon("shuffle", on: player.shuffle) }
            .accessibilityLabel(player.shuffle ? "셔플 켜짐, 누르면 끄기" : "셔플 꺼짐, 누르면 켜기")
            Spacer()
            Button { player.prev() } label: { Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 64, height: 64) }
                .accessibilityLabel("이전 곡")
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 50))
                    .frame(width: 80, height: 80)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(player.isPlaying ? "일시정지" : "재생")
            Spacer()
            Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 64, height: 64) }
                .accessibilityLabel("다음 곡")
            Spacer()
            Button { player.cycleRepeat() } label: {
                modeIcon(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off)
            }
            .accessibilityLabel(["off": "반복 꺼짐", "all": "목록 반복 중", "one": "한 곡 반복 중"][player.repeatMode.rawValue]!)
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private var extras: some View {
        HStack(spacing: 10) {
            Button { mode = mode == 1 ? 0 : 1 } label: { pill("가사", "quote.bubble", on: mode == 1) }.buttonStyle(.plain)
            Button { mode = mode == 2 ? 0 : 2 } label: { pill("대기열", "list.bullet", on: mode == 2) }.buttonStyle(.plain)
            Menu {
                ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { r in
                    Button { player.setRate(r) } label: {
                        if r == player.rate { Label(rateText(r), systemImage: "checkmark") } else { Text(rateText(r)) }
                    }
                }
            } label: { pill(rateText(player.rate), "speedometer", on: player.rate != 1) }
            Menu {
                Button("끄기") { player.setSleep(minutes: nil) }
                ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m)분") { player.setSleep(minutes: m) } }
                Button("지금 곡이 끝나면") { player.setSleepAtEnd() }
            } label: {
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    pill(player.sleepLabel ?? "타이머", "moon.zzz", on: player.sleepLabel != nil)
                }
            }
        }
    }

    private func pill(_ title: String, _ icon: String, on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.body)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .background(on ? Color.white : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .foregroundStyle(on ? Color.black : Color.white)
    }

    private func rateText(_ r: Float) -> String { r == 1 ? "1×" : String(format: "%g×", r) }

    /// 앨범 표지의 평균 색으로 배경을 물들여요.
    static func color(for id: String?) async -> Color {
        await Task.detached(priority: .utility) { () -> Color in
            guard let img = ArtCache.shared.image(id), let cg = img.cgImage else { return Color(white: 0.25) }
            var px = [UInt8](repeating: 0, count: 4)
            let ok: Bool = px.withUnsafeMutableBytes { buf in
                guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            guard ok else { return Color(white: 0.25) }
            var r = Double(px[0]), g = Double(px[1]), b = Double(px[2])
            let mn = min(r, g, b)
            r = mn + (r - mn) * 1.4; g = mn + (g - mn) * 1.4; b = mn + (b - mn) * 1.4
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let k = l > 90 ? 90 / l : 1
            return Color(red: min(255, r * k) / 255, green: min(255, g * k) / 255, blue: min(255, b * k) / 255)
        }.value
    }
}

struct QueuePanel: View {
    @Environment(Library.self) private var lib
    @Environment(Player.self) private var player

    var body: some View {
        let start = player.index + 1
        let up = start < player.queue.count ? Array(player.queue[start...]) : []
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("다음 곡").font(.headline)
                Text("\(up.count)곡").opacity(0.6)
                Spacer()
                if player.shuffle { Image(systemName: "shuffle").opacity(0.7) }
                if player.repeatMode != .off { Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").opacity(0.7) }
            }
            if up.isEmpty {
                Text(player.repeatMode == .all ? "목록 처음으로 돌아가요" : "대기열이 비어 있어요")
                    .opacity(0.6).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(up.enumerated()), id: \.offset) { off, id in
                        let t = lib.track(id)
                        Button { player.jump(to: start + off) } label: {
                            HStack(spacing: 10) {
                                ArtView(id: t?.artID, size: 40, corner: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t?.title ?? "").lineLimit(1)
                                    Text(t?.displayArtist ?? "").font(.caption).opacity(0.6).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                    .onDelete { player.removeFromQueue(at: IndexSet($0.map { $0 + start })) }
                    .onMove { player.moveInQueue(from: IndexSet($0.map { $0 + start }), to: $1 + start) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                Text("길게 눌러 끌면 순서를 바꾸고, 왼쪽으로 밀면 빼요.").font(.caption2).opacity(0.5)
            }
        }
    }
}
