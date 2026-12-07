import SwiftUI

/// Merkezden çıkan dilim. `offset` dilimi kendi yönünde dışarı iter.
struct SectorShape: Shape {
    var start: Double
    var end: Double
    var radius: Double
    var offset: Double

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(start, end), .init(radius, offset)) }
        set {
            start = newValue.first.first; end = newValue.first.second
            radius = newValue.second.first; offset = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let mid = (start + end) / 2
        let c = CGPoint(x: rect.midX + cos(mid) * offset, y: rect.midY + sin(mid) * offset)
        var p = Path()
        p.move(to: c)
        p.addArc(center: c, radius: max(0, radius), startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        p.closeSubpath()
        return p
    }
}

@MainActor @Observable
final class WheelGame {
    struct Person: Identifiable {
        let id = UUID()
        let color: Color
        let seated = Date.now
        let point: CGPoint
        let angle: Double      // ekran merkezine göre, [0, 2π)
        var start: Double
        var end: Double
        var radius: Double
        var offset = 0.0
        var dim = 1.0
    }
    enum Phase { case seating, gathering, spinning, revealing, won }

    var people: [Person] = []
    var phase: Phase = .seating
    var rotation = 0.0
    var winner: UUID?
    /// İlk kişinin rengi boş zemin üstünde yelpaze gibi açılır.
    private(set) var opening = false
    var size: CGSize = .zero
    private var task: Task<Void, Never>?

    var center: CGPoint { .init(x: size.width / 2, y: size.height / 2) }
    var fullRadius: Double { hypot(size.width, size.height) / 2 + 20 }
    var wheelRadius: Double { min(size.width, size.height) * 0.4 }

    // MARK: Oturma düzeni

    func tap(_ p: CGPoint) {
        guard phase == .seating else { return }
        if let i = people.firstIndex(where: { hypot($0.point.x - p.x, $0.point.y - p.y) < 34 }) {
            people.remove(at: i)
            opening = false
            Haptic.tap()
            layoutSeats()
            return
        }
        let dx = p.x - center.x, dy = p.y - center.y
        var a = atan2(dy, dx)
        if a < 0 { a += 2 * .pi }
        // Merkeze ya da başka birinin yönüne fazla yakınsa aralık anlamsız kalır.
        let clash = people.contains { abs(remainder($0.angle - a, 2 * .pi)) < 0.14 }
        guard hypot(dx, dy) > 85, !clash,
              let color = Palette.people.first(where: { c in !people.contains { $0.color == c } })
        else { Haptic.reject(); return }

        Haptic.tap()
        people.append(.init(color: color, point: p, angle: a, start: a, end: a, radius: fullRadius))
        people.sort { $0.angle < $1.angle }
        // Yeni dilim, iki komşunun eski sınırından açılsın: sınırlar hep çakışık
        // kalır, arada zemin görünmez.
        let i = people.firstIndex { $0.angle == a }!, n = people.count
        opening = n == 1
        if n > 1 {
            let prev = i > 0 ? people[i - 1].angle : people[n - 1].angle - 2 * .pi
            let next = i < n - 1 ? people[i + 1].angle : people[0].angle + 2 * .pi
            people[i].start = (prev + next) / 2
            people[i].end = (prev + next) / 2
        }
        // Dilim önce sıfır genişlikte çizilsin, sonra açılsın.
        Task { if self.phase == .seating { self.layoutSeats() } }
    }

    /// Son oturanı geri al.
    func undo() {
        guard phase == .seating, let last = people.max(by: { $0.seated < $1.seated }) else { return }
        Haptic.tap()
        people.removeAll { $0.id == last.id }
        opening = false
        layoutSeats()
    }

    func seat(_ i: Int) -> (start: Double, end: Double) {
        let n = people.count, a = people[i].angle
        guard n > 1 else { return (a - .pi, a + .pi) }
        let prev = i > 0 ? people[i - 1].angle : people[n - 1].angle - 2 * .pi
        let next = i < n - 1 ? people[i + 1].angle : people[0].angle + 2 * .pi
        return ((prev + a) / 2, (a + next) / 2)
    }

    private func layoutSeats() {
        withAnimation(.spring(duration: 0.5, bounce: 0.15)) {
            for i in people.indices { (people[i].start, people[i].end) = seat(i) }
        }
    }

    func clear() {
        task?.cancel()
        withAnimation(.easeOut(duration: 0.3)) {
            people = []
            phase = .seating
            winner = nil
            rotation = 0
        }
    }
    func stop() { task?.cancel() }

    // MARK: Çevirme

    func spin() {
        guard people.count >= 2, phase == .seating else { return }
        task = Task { do { try await run() } catch {} }
    }

    private func wait(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }

    private func run() async throws {
        let n = people.count, slot = 2 * .pi / Double(n)

        // 1. Eşit olmayan aralıklar eşit dilimler olarak çarka girer.
        phase = .gathering
        winner = nil
        rotation = 0
        Haptic.tap()
        let base = people.indices.map { people[$0].angle - Double($0) * slot }.reduce(0, +) / Double(n)
        withAnimation(.spring(duration: 1.1, bounce: 0.2)) {
            for i in 0..<n {
                let c = base + Double(i) * slot
                // Önceki turdan tam tur farkı kaldıysa en kısa yoldan gel.
                let now = (people[i].start + people[i].end) / 2
                let k = ((now - c) / (2 * .pi)).rounded() * 2 * .pi
                people[i].start = c - slot / 2 + k
                people[i].end = c + slot / 2 + k
                people[i].radius = wheelRadius
                people[i].offset = 0
                people[i].dim = 1
            }
        }
        try await wait(1.5)

        // 2. Kazanan eşit olasılıkla seçilir, çark ona denk gelecek şekilde döner.
        phase = .spinning
        let w = Int.random(in: 0..<n)
        let target = -Double.pi / 2 - (people[w].start + people[w].end) / 2 + Double.random(in: -0.4...0.4) * slot
        var total = target.truncatingRemainder(dividingBy: 2 * .pi)
        if total < 0 { total += 2 * .pi }
        total += 9 * 2 * .pi

        let began = Date(), length = 6.5
        var lastTick = 0
        while true {
            let t = min(1, Date().timeIntervalSince(began) / length)
            rotation = total * (1 - pow(1 - t, 3.2))
            let tick = Int(((rotation + Double.pi / 2 + people[0].start) / slot).rounded(.down))
            if tick != lastTick { lastTick = tick; Haptic.tick() }
            if t >= 1 { break }
            try await Task.sleep(for: .milliseconds(8))
        }
        try await wait(0.6)

        // 3. Kazanan dilim çarktan çıkar, kendi oturma aralığına döner.
        phase = .revealing
        for i in 0..<n { people[i].start += rotation; people[i].end += rotation }
        rotation = 0
        winner = people[w].id
        Haptic.pop()
        try await wait(0.03)
        withAnimation(.spring(duration: 0.5, bounce: 0.4)) { people[w].offset = 34 }
        try await wait(0.75)
        withAnimation(.spring(duration: 1.1, bounce: 0.1)) {
            let s = seat(w)
            let now = (people[w].start + people[w].end) / 2
            let k = ((now - (s.start + s.end) / 2) / (2 * .pi)).rounded() * 2 * .pi
            people[w].start = s.start + k
            people[w].end = s.end + k
            people[w].radius = fullRadius
            people[w].offset = 0
            // Çarkın kalanı da kazananın oturduğu yöne döner.
            let turn = (s.start + s.end) / 2 + k - now
            for i in 0..<n where i != w {
                people[i].start += turn
                people[i].end += turn
                people[i].dim = 0.22
            }
        }
        try await wait(1.1)
        withAnimation { phase = .won }
        Haptic.win()
    }
}

struct WheelView: View {
    let exit: () -> Void
    @State private var game = WheelGame()

    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    Color.ink
                    TouchLayer { kind, _, p in if kind == .began { game.tap(p) } }
                        .accessibilityLabel("Seating area")
                    sectors.allowsHitTesting(false)
                    seats.allowsHitTesting(false)
                    if showsPointer {
                        Pointer().fill(Color.paper)
                            .frame(width: 34, height: 38)
                            .position(x: game.center.x, y: game.center.y - game.wheelRadius - 14)
                            .transition(.opacity)
                    }
                    hub.position(game.center)
                }
                .clipped()
                .onAppear { game.size = geo.size }
                .onChange(of: geo.size) { _, s in game.size = s }
            }
            .ignoresSafeArea()

            HStack {
                RoundIconButton(icon: "xmark", label: "Back to menu", action: exit)
                Spacer(minLength: 8)
                if !game.people.isEmpty, game.phase == .seating {
                    RoundIconButton(icon: "trash", label: "Clear all") { game.clear() }
                    RoundIconButton(icon: "arrow.uturn.backward", label: "Undo") { game.undo() }
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)

            if game.people.isEmpty {
                VStack(spacing: 4) {
                    Text("Everyone, tap your side").font(.label(18)).foregroundStyle(Color.paper.opacity(0.8))
                    Text("Same chance for all").font(.label(15)).foregroundStyle(Color.paper.opacity(0.55))
                }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear { game.stop() }
    }

    private var showsPointer: Bool { game.phase == .gathering || game.phase == .spinning }

    private var sectors: some View {
        // Yanıp sönme saniyede yaklaşık 1 kez: ışığa duyarlılık sınırının çok altında.
        TimelineView(.animation(paused: game.phase != .won)) { tl in
            let blink = game.phase == .won ? 0.6 + 0.4 * cos(tl.date.timeIntervalSinceReferenceDate * 2 * .pi * 1.1) : 1
            ZStack {
                // Dilimler yer değiştirirken altta hep son yerleşim dursun.
                if game.phase == .seating, !game.opening {
                    ForEach(Array(game.people.enumerated()), id: \.element.id) { i, p in
                        let s = game.seat(i)
                        SectorShape(start: s.start, end: s.end, radius: game.fullRadius, offset: 0)
                            .fill(p.color)
                            .transition(.identity)
                    }
                    .transaction { $0.animation = nil }
                }
                ForEach(game.people) { p in
                    let won = p.id == game.winner
                    let shape = SectorShape(start: p.start, end: p.end, radius: p.radius, offset: p.offset)
                    shape.fill(p.color)
                        .overlay(shape.stroke(Color.ink, style: .init(lineWidth: 5, lineJoin: .round)))
                        .opacity(won ? blink : p.dim)
                        .background(shape.fill(Color.ink))
                        .zIndex(won ? 1 : 0)
                }
            }
            .rotationEffect(.radians(game.rotation))
        }
    }

    private var seats: some View {
        ForEach(game.people) { p in
            let won = p.id == game.winner && game.phase == .won
            Circle().fill(p.color)
                .overlay(Circle().stroke(Color.paper, lineWidth: 5))
                .frame(width: won ? 64 : 46, height: won ? 64 : 46)
                .opacity(showsPointer ? 0 : game.phase == .seating || won ? 1 : 0.35)
                .animation(.easeInOut(duration: 0.3), value: showsPointer)
                .position(p.point)
        }
    }

    @ViewBuilder private var hub: some View {
        let canSpin = game.people.count >= 2 && (game.phase == .seating || game.phase == .won)
        let big = game.phase == .seating || game.phase == .won
        Button { game.phase == .won ? game.clear() : game.spin() } label: {
            ZStack {
                Circle().fill(canSpin ? Color.paper : Color.ink)
                Circle().strokeBorder(canSpin ? Color.ink : Color.paper.opacity(0.5), lineWidth: 5)
                if game.phase == .won {
                    Text("Again").font(.heavy(22))
                } else if game.phase == .seating {
                    if canSpin {
                        Text("Spin").font(.heavy(26))
                    } else {
                        Text("\(game.people.count)/2").font(.heavy(26)).foregroundStyle(Color.paper)
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .frame(width: big ? 124 : 44, height: big ? 124 : 44)
        }
        .buttonStyle(HubStyle())
        .disabled(!canSpin)
        .animation(.spring(duration: 0.4), value: game.phase)
    }
}

private struct Pointer: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.minY))
        p.addLine(to: .init(x: r.maxX, y: r.minY))
        p.addLine(to: .init(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Devre dışıyken saydamlaşmayan düğme.
private struct HubStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}
