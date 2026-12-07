import AVFoundation
import SwiftUI

@MainActor @Observable
final class FaceGame {
    struct Face: Identifiable {
        let id = UUID()
        var detectorID: Int
        var rect: CGRect
        var latest: CGRect   // yumuşatılmamış son konum
        let color: Color
        let born = Date.now
        var seen = Date.now
        var missing: TimeInterval { Date.now.timeIntervalSince(seen) }
    }
    enum Phase: Equatable { case scanning, hopping, won(since: Date) }

    private(set) var faces: [Face] = []
    private(set) var phase: Phase = .scanning
    private(set) var current: UUID?
    private(set) var frozenAt: Date?
    private var task: Task<Void, Never>?

    var isWon: Bool { if case .won = phase { true } else { false } }
    var isFrozen: Bool { frozenAt != nil }
    var winner: Face? { isWon ? faces.first { $0.id == current } : nil }
    static let react = 0.5   // seçilenin tepki vermesi için donmadan önceki süre
    var canStart: Bool { phase != .hopping && faces.count >= 2 }

    // MARK: Takip

    func update(_ found: [(id: Int, rect: CGRect)]) {
        if isFrozen { return }   // görüntü donuk, işaretler de yerinde kalsın
        var left = found
        var matched = Set<UUID>()

        func follow(_ i: Int, _ f: (id: Int, rect: CGRect)) {
            let a = faces[i].rect, b = f.rect, k = 0.5   // titremeyi yumuşat
            faces[i].rect = CGRect(x: a.minX + (b.minX - a.minX) * k, y: a.minY + (b.minY - a.minY) * k,
                                   width: a.width + (b.width - a.width) * k, height: a.height + (b.height - a.height) * k)
            faces[i].latest = b
            faces[i].detectorID = f.id
            faces[i].seen = .now
            matched.insert(faces[i].id)
        }

        for i in faces.indices {
            if let j = left.firstIndex(where: { $0.id == faces[i].detectorID }) {
                follow(i, left.remove(at: j))
            }
        }
        // Yüz bir an kaybolup yeni numarayla dönerse en yakın eski sahibine bağla.
        for i in faces.indices where !matched.contains(faces[i].id) {
            let c = faces[i].rect
            func dist(_ r: CGRect) -> CGFloat { hypot(r.midX - c.midX, r.midY - c.midY) }
            if let j = left.indices.min(by: { dist(left[$0].rect) < dist(left[$1].rect) }), dist(left[j].rect) < c.width {
                follow(i, left.remove(at: j))
            }
        }
        // Seçim sürerken oyuncular sabit; sadece tararken girilir ve çıkılır.
        guard phase == .scanning else { return }
        prune()
        for f in left {
            guard let color = Palette.people.first(where: { c in !faces.contains { $0.color == c } }) else { break }
            faces.append(.init(detectorID: f.id, rect: f.rect, latest: f.rect, color: color))
        }
    }

    /// Kadraj boşalınca kamera bildirim kesebilir; eski işaretleri ayrıca temizle.
    func prune() {
        guard phase == .scanning, faces.contains(where: { $0.missing > 0.6 }) else { return }
        faces.removeAll { $0.missing > 0.6 }
    }

    // MARK: Seçim

    func start() {
        guard canStart else { return }
        task?.cancel()
        task = Task { do { try await run() } catch {} }
    }

    func reset() {
        task?.cancel()
        if isWon { for i in faces.indices { faces[i].seen = .now } }
        phase = .scanning
        current = nil
        frozenAt = nil
    }

    func clear() {
        reset()
        faces = []
    }

    private func run() async throws {
        // Soldan sağa sırayla dolaş.
        let order = faces.sorted { $0.rect.midX < $1.rect.midX }.map(\.id)
        phase = .hopping
        var at = -1
        var minHops = 20
        while true {
            // Çekip giden olursa boşlukta durmasın: kazanan kadrajdakilerden, eşit şansla.
            let present = order.indices.filter { i in faces.contains { $0.id == order[i] && $0.missing < 1.5 } }
            guard present.count >= 2 else { reset(); return }
            let winner = present.randomElement()!
            var hops = minHops
            while (at + hops) % order.count != winner { hops += 1 }

            for h in 1...hops {
                at = (at + 1) % order.count
                current = order[at]
                Haptic.tick()
                let t = Double(h) / Double(hops)
                try await Task.sleep(for: .seconds(0.09 + 0.5 * t * t * t))
            }
            if let f = faces.first(where: { $0.id == order[at] }), f.missing < 1.5 { break }
            minHops = order.count + 2
        }
        try await Task.sleep(for: .seconds(0.25))
        phase = .won(since: .now)
        Haptic.win()
        try await Task.sleep(for: .seconds(Self.react))
        for i in faces.indices { faces[i].rect = faces[i].latest }
        frozenAt = .now
    }
}

struct FaceView: View {
    let exit: () -> Void
    @State private var game = FaceGame()
    @State private var camera = FaceCamera()
    @State private var status = FaceCamera.Status.starting
    @State private var front = true
    @State private var photo: UIImage?      // yalnızca bellekte
    @State private var saved = false
    @State private var saving = false
    @State private var saveDenied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            ZStack {
                Theme.face
                CameraPreview(camera: camera)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel("\(game.faces.count) faces found")

            switch status {
            case .denied:
                notice("Camera is off") {
                    Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                        .buttonStyle(PillStyle())
                }
            case .unavailable: notice("No camera here") {}
            case .starting, .running: EmptyView()
            }

            VStack {
                HStack {
                    RoundIconButton(icon: "xmark", label: "Back to menu", action: exit)
                    Spacer()
                    if status == .running, game.phase == .scanning || game.isFrozen {
                        RoundIconButton(icon: "arrow.triangle.2.circlepath.camera", label: "Switch camera") {
                            game.clear()
                            front.toggle()
                        }
                    }
                }
                Spacer()
                if status == .running { controls }
            }
            .padding(16)
        }
        .task(id: front) {
            camera.onFaces = { game.update($0) }
            camera.onStatus = { status = $0 }
            await camera.start(position: front ? .front : .back)
        }
        .task {
            while !Task.isCancelled {
                game.prune()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        .onChange(of: game.isFrozen) { _, frozen in
            photo = nil
            saved = false
            if frozen, let w = game.winner {
                Task {
                    guard let shot = await camera.capture(), game.isFrozen, game.winner?.id == w.id else { return }
                    photo = marked(shot)
                }
            }
            camera.freeze(frozen)
        }
        .alert("Can't save photo", isPresented: $saveDenied) {
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow photo access in Settings.") }
        .onChange(of: scenePhase) { _, p in
            // Arka planda donuk kare kaybolabilir; dönünce taze başla.
            if p == .background { game.clear() }
        }
        .onDisappear {
            game.clear()
            camera.stop()
        }
    }

    @ViewBuilder private var controls: some View {
        switch game.phase {
        case .scanning:
            if game.canStart {
                Button("Pick 1 of \(game.faces.count)") { game.start() }.buttonStyle(PillStyle())
            } else {
                Text("Get 2+ faces in view")
                    .font(.label(18)).foregroundStyle(Color.ink)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Capsule().fill(Theme.face))
            }
        case .hopping: EmptyView()
        case .won:
            if game.isFrozen {
                HStack(spacing: 12) {
                    Button("Again") { game.reset() }.buttonStyle(PillStyle())
                    Button(action: savePhoto) {
                        Image(systemName: saved ? "checkmark" : "photo.badge.arrow.down")
                            .font(.system(size: 22, weight: .bold))
                            .frame(width: 30, height: 29)
                    }
                    .buttonStyle(PillStyle(side: 17))
                    .disabled(photo == nil || saved || saving)
                    .accessibilityLabel(saved ? "Saved" : "Save photo")
                }
            }
        }
    }

    /// Bütün kare, seçilenin işaretiyle birlikte.
    private func marked(_ shot: UIImage) -> UIImage? {
        let size = camera.viewSize
        guard size.width > 0 else { return nil }
        let r = ImageRenderer(content: ZStack {
            Image(uiImage: shot).resizable()
            Canvas { ctx, s in draw(ctx, s, .now, photo: true) }
        }.frame(width: size.width, height: size.height))
        r.scale = max(2, shot.size.width / size.width)
        return r.uiImage
    }

    private func savePhoto() {
        guard let photo, !saving else { return }
        saving = true
        Task {
            let result = await FaceCamera.save(photo)
            saving = false
            switch result {
            case .saved:
                Haptic.win()
                if game.isFrozen { saved = true }
            case .denied: saveDenied = true
            case .failed: Haptic.reject()
            }
        }
    }

    private func notice(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 18) {
            Text(text).font(.heavy(28)).foregroundStyle(Color.ink)
            action()
        }
    }

    // MARK: Çizim

    /// `photo`: kaydedilecek durağan hal; yanıp sönme, halka ve flaş yok, diğerleri daha aydınlık.
    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date, photo: Bool = false) {
        var wonFor: Double?
        if case .won(let since) = game.phase { wonFor = now.timeIntervalSince(since) }

        if let t = wonFor, let w = game.faces.first(where: { $0.id == game.current }) {
            // Kazanan dışındaki her yeri karart.
            var mask = Path(CGRect(origin: .zero, size: size))
            mask.addPath(frame(w.rect, photo ? 1.15 : 1.25))
            ctx.fill(mask, with: .color(Color.ink.opacity(photo ? 0.4 : 0.72 * min(1, t / 0.3))), style: .init(eoFill: true))
        }

        for f in game.faces {
            let active = f.id == game.current
            let appear = min(1, now.timeIntervalSince(f.born) / 0.25)
            let found = game.isFrozen || f.missing < 0.6 ? 1.0 : 0.35

            if active, photo {
                // Fotoğrafta yüz kapanmasın: ince, küçük çerçeve.
                ctx.stroke(frame(f.rect, 1.15), with: .color(f.color), lineWidth: 2.5)
            } else if active {
                let blink = wonFor.map { 0.6 + 0.4 * cos($0 * 2 * .pi * 1.1) } ?? 1
                let p = frame(f.rect, 1.25)
                if wonFor == nil { ctx.fill(p, with: .color(f.color.opacity(0.35))) }
                ctx.stroke(p, with: .color(f.color.opacity(blink)), lineWidth: 12)
                ctx.stroke(frame(f.rect, 1.25, grow: 11), with: .color(Color.paper.opacity(blink)), lineWidth: 4)
                if let t = wonFor {
                    for i in 0..<2 {
                        let k = (t / 1.8 + Double(i) / 2).truncatingRemainder(dividingBy: 1)
                        ctx.stroke(frame(f.rect, 1.25, grow: 14 + k * 80), with: .color(f.color.opacity((1 - k) * 0.7)), lineWidth: 5)
                    }
                }
            } else {
                // Sürekli "seni görüyorum" işareti: köşe ayraçları ve nokta.
                let dim = (wonFor == nil ? 1 : 0.3) * found * appear
                let path = brackets(f.rect, 1.2 + 0.5 * (1 - appear))
                let line = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                ctx.stroke(path, with: .color(Color.ink.opacity(0.5 * dim)), style: .init(lineWidth: 10, lineCap: .round, lineJoin: .round))
                ctx.stroke(path, with: .color(f.color.opacity(dim)), style: line)
                let b = box(f.rect, 1.2)
                let dot = CGRect(x: b.midX - 8, y: b.minY - 26, width: 16, height: 16)
                ctx.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(Color.ink.opacity(0.5 * dim)))
                ctx.fill(Path(ellipseIn: dot), with: .color(f.color.opacity(dim)))
            }
        }

        // Deklanşör flaşı
        if !photo, let at = game.frozenAt, case let t = now.timeIntervalSince(at), t < 0.45 {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.9 * (1 - t / 0.45))))
        }
    }

    private func box(_ r: CGRect, _ scale: CGFloat, grow: CGFloat = 0) -> CGRect {
        r.insetBy(dx: -r.width * (scale - 1) / 2 - grow, dy: -r.height * (scale - 1) / 2 - grow)
    }

    private func frame(_ r: CGRect, _ scale: CGFloat, grow: CGFloat = 0) -> Path {
        let b = box(r, scale, grow: grow)
        return Path(roundedRect: b, cornerRadius: min(b.width, b.height) * 0.28, style: .continuous)
    }

    private func brackets(_ r: CGRect, _ scale: CGFloat) -> Path {
        let b = box(r, scale), c = min(b.width, b.height) * 0.22, l = c * 0.55
        var p = Path()
        for (x, y, sx, sy) in [(b.minX, b.minY, 1.0, 1.0), (b.maxX, b.minY, -1, 1), (b.maxX, b.maxY, -1, -1), (b.minX, b.maxY, 1, -1)] {
            p.move(to: .init(x: x, y: y + sy * (c + l)))
            p.addLine(to: .init(x: x, y: y + sy * c))
            p.addQuadCurve(to: .init(x: x + sx * c, y: y), control: .init(x: x, y: y))
            p.addLine(to: .init(x: x + sx * (c + l), y: y))
        }
        return p
    }
}

private struct PillStyle: ButtonStyle {
    var side: CGFloat = 32
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.heavy(24))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, side).padding(.vertical, 16)
            .background(Capsule().fill(Theme.face))
            .overlay(Capsule().strokeBorder(Color.ink, lineWidth: 4))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}
