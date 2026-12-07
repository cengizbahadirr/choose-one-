import SwiftUI

@MainActor @Observable
final class FingerGame {
    struct Finger: Identifiable {
        let id: ObjectIdentifier
        var point: CGPoint
        let born: Date
        var poppedAt: Date?
    }
    enum Phase: Equatable {
        case waiting
        case pulsing(since: Date)
        case popping(since: Date)
        case done(since: Date)
    }

    static let settle = 1.5       // son dokunuştan sonra beklenen süre
    static let pulseLength = 3.0  // şiş-in süresi
    static let popGap = 0.5       // patlamalar arası
    static let swell = 0.25       // patlamadan hemen önceki son şişme
    static let showWinner = 1.0   // erken çekilse de kazanan en az bu kadar görünür

    private(set) var fingers: [Finger] = []
    private(set) var phase: Phase = .waiting
    var popAll = false
    private var task: Task<Void, Never>?
    private var down: Set<ObjectIdentifier> = []   // o an ekranda olan bütün parmaklar

    var locked: Bool {
        switch phase {
        case .popping, .done: true
        default: false
        }
    }

    func touch(_ kind: TouchLayer.Kind, _ id: ObjectIdentifier, _ p: CGPoint) {
        switch kind {
        case .began:
            if case .done(let since) = phase, winnerLifted, Date().timeIntervalSince(since) > 0.5 { reset() }
            down.insert(id)
            guard !locked, fingers.count < 10 else { return }
            fingers.append(.init(id: id, point: p, born: .now))
            Haptic.tap()
            restart()
        case .moved:
            guard let i = fingers.firstIndex(where: { $0.id == id }), fingers[i].poppedAt == nil else { return }
            fingers[i].point = p
        case .ended:
            down.remove(id)
            refreshIfLifted()
            // Patlama başladıktan sonra parmağını çekmek sonucu değiştirmez.
            guard !locked, fingers.contains(where: { $0.id == id }) else { return }
            fingers.removeAll { $0.id == id }
            restart()
        }
    }

    func reset() {
        task?.cancel()
        fingers = []
        phase = .waiting
    }

    private func restart() {
        task?.cancel()
        phase = .waiting
        guard fingers.count >= 2 else { return }
        task = Task { [weak self] in
            do { try await self?.run() } catch {}
        }
    }

    private func wait(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }

    private func run() async throws {
        try await wait(Self.settle)
        phase = .pulsing(since: .now)
        try await wait(Self.pulseLength)

        phase = .popping(since: .now)
        let winner = fingers.randomElement()!.id
        let losers = fingers.map(\.id).filter { $0 != winner }.shuffled()
        for group in popAll ? [losers] : losers.map({ [$0] }) {
            let at = Date.now.addingTimeInterval(Self.swell)
            for i in fingers.indices where group.contains(fingers[i].id) { fingers[i].poppedAt = at }
            try await wait(Self.swell)
            Haptic.pop()
            try await wait(Self.popGap)
        }
        phase = .done(since: .now)
        Haptic.win()
        refreshIfLifted()
    }

    private var winnerLifted: Bool {
        !fingers.contains { $0.poppedAt == nil && down.contains($0.id) }
    }

    /// Kazanan elini çekince yeni tura dön. Sonuçtan önce çekmişse kısa süre göster.
    private func refreshIfLifted() {
        guard case .done(let since) = phase, winnerLifted else { return }
        let rest = max(0, Self.showWinner - Date().timeIntervalSince(since))
        task?.cancel()
        guard rest > 0 else { reset(); return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(rest))
            guard !Task.isCancelled else { return }
            self?.reset()
        }
    }
}

struct FingerView: View {
    let exit: () -> Void
    @State private var game = FingerGame()
    @AppStorage("popAllAtOnce") private var popAll = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                Theme.finger
                if game.fingers.isEmpty {
                    Text("Everyone hold a finger.\nOne survives.")
                        .font(.heavy(26))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.ink.opacity(0.3))
                }
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                TouchLayer { game.touch($0, $1, $2) }
                    .accessibilityLabel("Touch area")
            }
            .ignoresSafeArea()

            if game.fingers.isEmpty || isDone {
                HStack {
                    RoundIconButton(icon: "xmark", label: "Back to menu", action: exit)
                    Spacer()
                    PopModePicker(allAtOnce: $popAll)
                }
                .padding(16)
            }
        }
        .onAppear { game.popAll = popAll }
        .onChange(of: popAll) { _, v in game.popAll = v }
        .onDisappear { game.reset() }
    }

    private var isDone: Bool { if case .done = game.phase { true } else { false } }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        for f in game.fingers {
            if let pop = f.poppedAt, now >= pop {
                drawBurst(ctx, f, now.timeIntervalSince(pop))
                continue
            }
            var r = 58 * grow(now.timeIntervalSince(f.born)) * pulse(now)
            if let pop = f.poppedAt {
                let k = 1 - pop.timeIntervalSince(now) / FingerGame.swell
                r *= 1 + 0.45 * max(0, k) * max(0, k)
            }
            if case .done(let since) = game.phase {
                // Hafif taşıp yerine oturan büyüme.
                let k = min(1, max(0, now.timeIntervalSince(since) / 0.5)) - 1
                r *= 1 + 1.1 * (1 + 2.7 * k * k * k + 1.7 * k * k)
            }
            ctx.fill(circle(f.point, r), with: .color(Color.ink))
        }
    }

    private func grow(_ t: Double) -> Double {
        let k = min(1, max(0, t / 0.3))
        return 1 - pow(1 - k, 3)
    }

    /// Zamanla hem hızlanan hem büyüyen şiş-in.
    private func pulse(_ now: Date) -> Double {
        let total = FingerGame.pulseLength
        switch game.phase {
        case .pulsing(let since):
            let t = min(total, max(0, now.timeIntervalSince(since)))
            let cycles = 0.9 * t + (3.2 - 0.9) * t * t / (2 * total)
            return 1 + (0.08 + 0.14 * t / total) * sin(2 * .pi * cycles)
        case .popping(let since):
            return 1 + 0.07 * sin(2 * .pi * 3.2 * now.timeIntervalSince(since))
        default:
            return 1
        }
    }

    private func drawBurst(_ ctx: GraphicsContext, _ f: FingerGame.Finger, _ t: Double) {
        guard t < 0.6 else { return }
        let k = t / 0.6, e = 1 - pow(1 - k, 3)
        ctx.stroke(circle(f.point, 80 + 50 * e), with: .color(Color.ink.opacity(1 - k)), lineWidth: 10 * (1 - k))
        for i in 0..<14 {
            let a = Double(i) / 14 * 2 * .pi
            let d = 50 + e * (i.isMultiple(of: 2) ? 110 : 70)
            let p = CGPoint(x: f.point.x + cos(a) * d, y: f.point.y + sin(a) * d)
            ctx.fill(circle(p, (i.isMultiple(of: 2) ? 9 : 13) * (1 - k)), with: .color(Color.ink))
        }
    }

    private func circle(_ c: CGPoint, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }
}

/// Kaybedenler tek tek mi, hep birden mi patlasın.
private struct PopModePicker: View {
    @Binding var allAtOnce: Bool

    var body: some View {
        HStack(spacing: 0) {
            option("1 by 1", on: !allAtOnce, label: "Pop one by one") { allAtOnce = false }
            option("At once", on: allAtOnce, label: "Pop all at once") { allAtOnce = true }
        }
        .padding(4)
        .frame(height: 46)
        .background(Capsule().fill(Color.ink))
        .overlay(Capsule().stroke(Color.paper.opacity(0.35), lineWidth: 1.5))
    }

    private func option(_ text: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); action() } label: {
            Text(text)
                .font(.label(15))
                .foregroundStyle(on ? Color.ink : Color.paper.opacity(0.7))
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
                .background(Capsule().fill(on ? Color.paper : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
