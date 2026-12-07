import SwiftUI

/// Yazı tura: el parayı baş parmağıyla fırlatır, avucunu açar, para avuca düşer.
struct CoinView: View {
    let exit: () -> Void

    @State private var began: Date?
    @State private var first = true         // ilk atışta el zaten hazır duruyor
    @State private var from = 0             // paranın atıştan önceki yüzü (yarım tur sayısı)
    @State private var to = 0
    @State private var flipping = false
    @State private var result: Bool?        // true = yazı

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.coin.ignoresSafeArea()

            GeometryReader { geo in
                TimelineView(.animation(paused: !flipping && result == nil)) { tl in
                    scene(Toss(t: time(tl.date), fromRest: !first, from: from, to: to), geo.size)
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 2) {
                Text(result.map { $0 ? "Tails" : "Heads" } ?? " ")
                    .font(.heavy(64))
                    .scaleEffect(result == nil ? 0.5 : 1)
                    .opacity(result == nil ? 0 : 1)
                Text(flipping ? " " : result == nil ? "Tap to flip" : "Tap to flip again")
                    .font(.label(18)).opacity(0.7)
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity)
            .padding(.top, 84)

            Color.clear.contentShape(Rectangle()).onTapGesture(perform: flip)
                .accessibilityLabel("Flip the coin").accessibilityAddTraits(.isButton)

            RoundIconButton(icon: "xmark", label: "Back to menu", action: exit).padding(16)
        }
    }

    private func time(_ now: Date) -> Double {
        guard let began else { return -1 }
        return now.timeIntervalSince(began)
    }

    private func flip() {
        guard !flipping else { return }
        flipping = true
        first = began == nil
        let tails = Bool.random()
        from = to
        var n = from + 12
        if (n % 2 == 0) != tails { n += 1 }
        to = n
        began = .now
        withAnimation(.easeOut(duration: 0.15)) { result = nil }
        let lead = first ? 0 : Toss.gather
        Task {
            try? await Task.sleep(for: .seconds(lead + Toss.launch))
            Haptic.tap()
            try? await Task.sleep(for: .seconds(Toss.flight))
            Haptic.pop()
            try? await Task.sleep(for: .seconds(0.45))
            Haptic.win()
            withAnimation(.spring(duration: 0.4, bounce: 0.45)) { result = tails }
            flipping = false
        }
    }

    private func scene(_ toss: Toss, _ size: CGSize) -> some View {
        let k = min(size.width / 402, size.height / 800) * 0.94
        let origin = CGPoint(x: size.width * 0.42, y: size.height * 0.70)
        let coin = toss.coin
        let place = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: k, y: k)
        let at = CGPoint(x: coin.x, y: coin.y).applying(place)
        return ZStack {
            Canvas { ctx, _ in
                ctx.concatenate(toss.arm.concatenating(place))
                SideHand(open: toss.open, thumb: toss.thumb, shadow: toss.shadow).draw(ctx)
            }
            SpinningCoin(angle: coin.angle)
                .scaleEffect(coin.scale * k)
                .position(at)
        }
    }
}

// MARK: Zaman çizelgesi

private func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
private func smooth(_ x: Double) -> Double { let k = clamp(x); return k * k * (3 - 2 * k) }
private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

/// Atışın herhangi bir anındaki duruş; yalnızca zamana bağlı.
private struct Toss {
    static let gather = 0.55   // avuç kapanıp parayı baş parmağa alır
    static let launch = 0.36   // gerilip fırlatma anı
    static let flight = 1.35

    let t: Double
    let fromRest: Bool
    let from: Int
    let to: Int

    private var lead: Double { fromRest ? Self.gather : 0 }
    /// Fırlatma hareketinin başından beri geçen süre; toplama sırasında negatif.
    private var s: Double { t < 0 ? -0.001 : t - lead }
    private var air: Double { (s - Self.launch) / Self.flight }
    private var gathering: Double { fromRest && t >= 0 ? smooth(t / Self.gather) : 1 }

    var open: Double {
        if s < Self.launch { return 1 - gathering }
        return smooth((s - Self.launch - 0.12) / 0.5)
    }

    /// 0: para altında bekler, 1: fırlatmış, 2: yana açık.
    var thumb: Double {
        if s < Self.launch - 0.07 { return 2 * (1 - gathering) }
        let flick = clamp((s - Self.launch + 0.07) / 0.1)
        return flick + smooth((s - Self.launch - 0.1) / 0.5)
    }

    /// Kol dirsekten (sağda, ekran dışında) döner. Pozitif: el aşağı.
    private var swing: Double {
        var d = 0.0
        if s > 0 { d += 5 * smooth(s / 0.26) }                                          // geril
        d -= 14 * smooth((s - 0.26) / 0.13) - 9 * smooth((s - 0.45) / 0.55)             // savur, yerine dön
        let land = s - Self.launch - Self.flight
        if land > 0 { d += 6 * exp(-5 * land) * sin(land * 15) }                        // para düşünce esne
        return d
    }

    var arm: CGAffineTransform {
        let e = CGPoint(x: 420, y: 70)
        return CGAffineTransform(translationX: -e.x, y: -e.y)
            .concatenating(CGAffineTransform(rotationAngle: -swing * .pi / 180))
            .concatenating(CGAffineTransform(translationX: e.x, y: e.y))
    }

    private static let ready = CGPoint(x: 2, y: -116), palm = CGPoint(x: 34, y: -32)
    private static let tilt = 1.17, size = 0.36

    /// Para yaklaştıkça avuçta koyulaşan gölge.
    var shadow: Double { air <= 0 ? 0 : smooth((air - 0.6) / 0.4) }

    var coin: (x: Double, y: Double, angle: Double, scale: Double) {
        let a0 = Double(from) * .pi, a1 = Double(to) * .pi
        if air <= 0 {   // elde
            let g = gathering
            let p = CGPoint(x: mix(Self.palm.x, Self.ready.x, g), y: mix(Self.palm.y, Self.ready.y, g) - sin(g * .pi) * 30).applying(arm)
            return (p.x, p.y, a0 + Self.tilt, Self.size)
        }
        if air < 1 {    // havada: düz yukarı, düz aşağı
            let p0 = Toss(t: lead + Self.launch, fromRest: fromRest, from: from, to: to).coin
            let p1 = Self.palm.applying(Toss(t: lead + Self.launch + Self.flight, fromRest: fromRest, from: from, to: to).arm)
            let y = mix(p0.y, p1.y, air) - 4 * 375 * air * (1 - air)
            return (mix(p0.x, p1.x, smooth(air)), y, mix(a0 + Self.tilt, a1 + Self.tilt, air), Self.size + 0.1 * sin(air * .pi))
        }
        let land = s - Self.launch - Self.flight
        let bounce = 20 * abs(sin(land * 11)) * exp(-6 * land)
        let p = CGPoint(x: Self.palm.x, y: Self.palm.y - bounce).applying(arm)
        return (p.x, p.y, a1 + Self.tilt + 0.3 * exp(-6 * land) * sin(land * 20), Self.size)
    }
}

// MARK: El

/// Yandan, hafif yukarıdan görülen, avucu yukarı bakan el. Parmaklar sola uzanır,
/// kol sağdan gelir. `open` 0: parmaklar kıvrık, 1: avuç açık.
private struct SideHand {
    let open: Double
    let thumb: Double
    let shadow: Double

    private let line: CGFloat = 5
    private let skin = Color(hex: 0xF2C6A0)
    private let shade = Color(hex: 0xDDA27B)

    private struct Finger {
        let root: CGPoint, seg: [Double], width: [CGFloat], lag: Double
    }
    /// Uzaktan yakına: serçe, yüzük, orta, işaret. Uzaktakiler ekranda biraz yukarıda.
    private let fingers = [
        Finger(root: .init(x: 8, y: -28), seg: [44, 28, 24], width: [27, 25, 23], lag: 0.0),
        Finger(root: .init(x: -8, y: -18), seg: [56, 37, 28], width: [31, 29, 26], lag: 0.06),
        Finger(root: .init(x: -14, y: -6), seg: [61, 41, 30], width: [34, 31, 28], lag: 0.12),
        Finger(root: .init(x: -10, y: 8), seg: [57, 37, 29], width: [36, 32, 29], lag: 0.18),
    ]
    private let wrist = CGPoint(x: 128, y: 6)

    func draw(_ ctx: GraphicsContext) {
        // Kol ve avuç tek parça: önce konturlar, sonra dolgular.
        let arm = armPath
        let slabs = fingers.map { f -> (Path, CGFloat) in
            (segment(f.root, .init(x: wrist.x - 14, y: wrist.y + f.root.y * 0.35)), 46)
        }
        outline(ctx, arm)
        for (p, w) in slabs { limb(ctx, p, w + line * 2, .ink) }
        ctx.fill(arm, with: .color(skin))
        for (p, w) in slabs { limb(ctx, p, w, skin) }

        // Alt yüzün gölgesi
        var under = ctx
        under.clip(to: union(arm, slabs))
        var dark = Path()
        dark.move(to: .init(x: -60, y: 44)); dark.addQuadCurve(to: .init(x: 120, y: 42), control: .init(x: 40, y: 34))
        dark.addLine(to: .init(x: 420, y: 94))
        under.stroke(dark, with: .color(shade), style: .init(lineWidth: 26, lineCap: .round, lineJoin: .round))

        for f in fingers { draw(ctx, f) }

        if shadow > 0 {
            let w = 40 + 46 * shadow
            ctx.fill(Path(ellipseIn: CGRect(x: 34 - w / 2, y: -20 - w * 0.17, width: w, height: w * 0.34)),
                     with: .color(Color(hex: 0x8A4F2E).opacity(0.45 * shadow)))
        }

        drawThumb(ctx)

        // Kol ağzı
        let sleeve = sleevePath
        outline(ctx, sleeve)
        ctx.fill(sleeve, with: .color(Theme.finger))
        var fold = Path()
        fold.move(to: .init(x: 226, y: -30)); fold.addQuadCurve(to: .init(x: 218, y: 72), control: .init(x: 236, y: 22))
        ctx.stroke(fold, with: .color(Color.ink), style: .init(lineWidth: 4, lineCap: .round))
    }

    private func draw(_ ctx: GraphicsContext, _ f: Finger) {
        let o = smooth(open * 1.2 - f.lag)
        let curl = [mix(72, 3, o), mix(98, 9, o), mix(58, 12, o)]
        var pts = [f.root], a = 0.0
        for i in 0..<3 {
            a += curl[i] * .pi / 180
            let l = pts[i]
            pts.append(.init(x: l.x - cos(a) * f.seg[i], y: l.y - sin(a) * f.seg[i]))
        }
        let segs = (0..<3).map { segment(pts[$0], pts[$0 + 1]) }
        limb(ctx, segs[0], f.width[0] + line * 2, .ink)
        limb(ctx, segs[0], f.width[0], skin)
        // Kökü avuca kaynaştır; kıvrık parmağın ucu bunun üstünde kalır.
        limb(ctx, segment(f.root, .init(x: f.root.x + 26, y: f.root.y)), f.width[0], skin)
        limb(ctx, segs[1], f.width[1] + line * 2, .ink)
        limb(ctx, segs[1], f.width[1], skin)
        // Boğumdaki dikiş çizgisini kapat, sonra ucu üstüne çiz.
        let q = 0.8
        limb(ctx, segment(.init(x: mix(pts[0].x, pts[1].x, q), y: mix(pts[0].y, pts[1].y, q)), pts[1]), f.width[0], skin)
        if o < 0.2 {   // yumrukta kıvrımın iç köşesinde kalan çizgi ucu
            let c = CGPoint(x: mix(pts[0].x, pts[1].x, 0.72) + 12, y: mix(pts[0].y, pts[1].y, 0.72))
            limb(ctx, segment(c, .init(x: pts[0].x + 18, y: pts[0].y - 6)), 22, skin)
        }
        limb(ctx, segs[2], f.width[2] + line * 2, .ink)
        limb(ctx, segs[2], f.width[2], skin)
        limb(ctx, segs[1], f.width[1], skin)
        if o > 0.5 { limb(ctx, segs[0], f.width[0], skin) }
        // Boğum çizgileri, avuç tarafında
        var b = 0.0
        for i in 1..<3 {
            b += curl[i - 1] * .pi / 180
            let n: Double = b + curl[i] * .pi / 360 + .pi / 2, w = Double(f.width[i]) * 0.5
            let c = pts[i]
            let inner = CGPoint(x: c.x - cos(n) * w, y: c.y - sin(n) * w)
            let mid = CGPoint(x: c.x - cos(n) * w * 0.45, y: c.y - sin(n) * w * 0.45)
            ctx.stroke(segment(inner, mid), with: .color(Color.ink.opacity(0.55 * o)), style: .init(lineWidth: 3, lineCap: .round))
        }
    }

    private func drawThumb(_ ctx: GraphicsContext) {
        let keys: [[CGPoint]] = [   // kök, boğum, orta, uç
            [.init(x: 92, y: 8), .init(x: 66, y: -30), .init(x: 42, y: -72), .init(x: 8, y: -92)],
            [.init(x: 92, y: 8), .init(x: 64, y: -32), .init(x: 44, y: -84), .init(x: 30, y: -128)],
            [.init(x: 96, y: 10), .init(x: 64, y: 22), .init(x: 34, y: 34), .init(x: 4, y: 34)],
        ]
        let i = min(1, Int(thumb)), k = min(1, max(0, thumb - Double(i)))
        let p = (0..<4).map { j in
            CGPoint(x: mix(keys[i][j].x, keys[i + 1][j].x, k), y: mix(keys[i][j].y, keys[i + 1][j].y, k))
        }
        // Yumuşak eğri boyunca incelen gövde
        let n = 30
        // Dört noktadan geçen eğri (Lagrange, t = 0, 1/3, 2/3, 1)
        let curve: [CGPoint] = (0...n).map { i in
            let u = Double(i) / Double(n) * 3
            let w0: Double = -(u - 1) * (u - 2) * (u - 3) / 6
            let w1: Double = u * (u - 2) * (u - 3) / 2
            let w2: Double = -u * (u - 1) * (u - 3) / 2
            let w3: Double = u * (u - 1) * (u - 2) / 6
            let w: [Double] = [w0, w1, w2, w3]
            var x = 0.0, y = 0.0
            for j in 0..<4 { x += w[j] * Double(p[j].x); y += w[j] * Double(p[j].y) }
            return CGPoint(x: x, y: y)
        }
        for pass in 0..<2 {
            for i in 0..<n {
                let w = CGFloat(mix(46, 30, Double(i) / Double(n)))
                limb(ctx, segment(curve[i], curve[i + 1]), pass == 0 ? w + line * 2 : w, pass == 0 ? .ink : skin)
            }
        }
        // Kökü avuca kaynaştır.
        limb(ctx, segment(p[0], .init(x: 120, y: 8)), 44, skin)
        // Tırnak
        let a = atan2(p[3].y - p[2].y, p[3].x - p[2].x)
        var nc = ctx
        nc.translateBy(x: p[3].x, y: p[3].y)
        nc.rotate(by: .radians(a))
        let nail = Path(roundedRect: CGRect(x: -8, y: -9, width: 20, height: 17), cornerRadius: 8)
        nc.fill(nail, with: .color(Color(hex: 0xFBE3D0)))
        nc.stroke(nail, with: .color(shade), lineWidth: 2.5)
    }

    private var armPath: Path {
        var p = Path()
        p.move(to: .init(x: 96, y: -24))
        p.addCurve(to: .init(x: 460, y: -12), control1: .init(x: 150, y: -22), control2: .init(x: 240, y: -32))
        p.addLine(to: .init(x: 460, y: 112))
        p.addCurve(to: .init(x: 96, y: 34), control1: .init(x: 260, y: 78), control2: .init(x: 150, y: 34))
        p.closeSubpath()
        return p
    }

    private var sleevePath: Path {
        var p = Path()
        p.move(to: .init(x: 206, y: -40))
        p.addLine(to: .init(x: 520, y: -46))
        p.addLine(to: .init(x: 520, y: 150))
        p.addLine(to: .init(x: 198, y: 76))
        p.addQuadCurve(to: .init(x: 206, y: -40), control: .init(x: 188, y: 18))
        p.closeSubpath()
        return p
    }

    private func union(_ a: Path, _ slabs: [(Path, CGFloat)]) -> Path {
        var u = a
        for (p, w) in slabs { u = u.union(p.strokedPath(.init(lineWidth: w, lineCap: .round))) }
        return u
    }
    private func segment(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a); p.addLine(to: b)
        return p
    }
    private func outline(_ ctx: GraphicsContext, _ p: Path) {
        ctx.stroke(p, with: .color(Color.ink), style: .init(lineWidth: line * 2, lineJoin: .round))
    }
    private func limb(_ ctx: GraphicsContext, _ p: Path, _ w: CGFloat, _ c: Color) {
        ctx.stroke(p, with: .color(c), style: .init(lineWidth: w, lineCap: .round, lineJoin: .round))
    }
}

/// Yatay eksende dönen, kalınlığı olan para. Açı her karede okunur ki
/// yüz tam yan dönünce değişsin.
private struct SpinningCoin: View, Animatable {
    var angle: Double
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    private let d: CGFloat = 250
    private let thickness: CGFloat = 26

    var body: some View {
        let c = cos(angle), s = sin(angle)
        let squash = max(abs(c), 0.001)
        // Önden bakışta da hafif kalınlık kalsın.
        let edge = thickness * max(abs(s), 0.4)
        ZStack {
            Ellipse().fill(Color.ink).frame(width: d, height: d * squash).offset(y: edge / 2)
            Rectangle().fill(Color.ink).frame(width: d, height: edge)
            CoinFace(tails: c >= 0)
                .frame(width: d, height: d)
                .scaleEffect(x: 1, y: squash)
                .offset(y: -edge / 2)
        }
    }
}

private struct CoinFace: View {
    let tails: Bool
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xFFE39A))
            Circle().strokeBorder(Color.ink, lineWidth: 6)
            Circle().stroke(Color.ink, style: .init(lineWidth: 5, lineCap: .round, dash: [0.1, 13])).padding(22)
            VStack(spacing: 0) {
                if tails {
                    Text("1").font(.heavy(104)).frame(height: 104)
                } else {
                    Image(systemName: "person.fill").font(.system(size: 84)).frame(height: 104)
                }
                Text(tails ? "TAILS" : "HEADS").font(.heavy(26)).kerning(3)
            }
            .foregroundStyle(tails ? Color.ink : Palette.people[0])
        }
    }
}
