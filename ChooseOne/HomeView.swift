import SwiftUI

struct HomeView: View {
    let open: (Screen) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Choose\nOne!")
                .font(.heavy(58))
                .lineSpacing(-8)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Tile(title: "Fingers", color: Theme.finger, action: { open(.finger) }) { FingerArt() }
                    Tile(title: "Coin Flip", color: Theme.coin, action: { open(.coin) }) { CoinArt() }
                }
                HStack(spacing: 12) {
                    Tile(title: "Faces", color: Theme.face, action: { open(.face) }) { FaceArt() }
                    Tile(title: "Wheel", color: Theme.wheel, action: { open(.wheel) }) { WheelArt() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper.ignoresSafeArea())
    }
}

private struct Tile<Art: View>: View {
    let title: String
    let color: Color
    let action: () -> Void
    @ViewBuilder let art: Art

    var body: some View {
        Button { Haptic.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                art.frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    Text(title).font(.heavy(22)).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(color))
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(Press())
    }
}

private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// İki yandan uzanıp dairelere basan iki parmak.
private struct FingerArt: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.ink).frame(width: 74).offset(x: 16, y: -46)
            Circle().fill(Color.ink).frame(width: 74).offset(x: -16, y: 46)
            Finger().rotationEffect(.degrees(-118)).offset(x: 16, y: -46)
            Finger().rotationEffect(.degrees(62)).offset(x: -16, y: 46)
        }
    }

    /// Ucu çerçevenin merkezinde, gövdesi aşağı doğru uzanır.
    private struct Finger: View {
        var body: some View {
            ZStack(alignment: .top) {
                Capsule().fill(Color.paper)
                Capsule().strokeBorder(Color.ink, lineWidth: 4)
                UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 7, bottomTrailingRadius: 7, topTrailingRadius: 10)
                    .fill(Theme.finger)
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 7, bottomTrailingRadius: 7, topTrailingRadius: 10).strokeBorder(Color.ink, lineWidth: 3))
                    .frame(width: 21, height: 25)
                    .padding(.top, 8)
            }
            .frame(width: 40, height: 220)
            .offset(y: 92)
            .frame(width: 1, height: 1)
        }
    }
}
private struct CoinArt: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.ink).frame(width: 96).offset(y: 7)
            Circle().fill(Color.paper).frame(width: 96)
            Circle().stroke(Color.ink, lineWidth: 4).frame(width: 72)
            Text("1").font(.heavy(42)).foregroundStyle(Color.ink)
        }
    }
}
/// Kadrajda birden fazla tanınmış yüz.
private struct FaceArt: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            face(ctx, .init(x: c.x - 38, y: c.y - 42), 28)
            face(ctx, .init(x: c.x + 40, y: c.y - 30), 28)
            face(ctx, .init(x: c.x - 2, y: c.y + 44), 34)
        }
        .accessibilityHidden(true)
    }

    private func face(_ ctx: GraphicsContext, _ c: CGPoint, _ h: CGFloat) {
        let k = h * 0.45, l = h * 0.24
        var p = Path()
        for (sx, sy) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
            let x = c.x + sx * h, y = c.y + sy * h
            p.move(to: .init(x: x, y: y - sy * (k + l)))
            p.addLine(to: .init(x: x, y: y - sy * k))
            p.addQuadCurve(to: .init(x: x - sx * k, y: y), control: .init(x: x, y: y))
            p.addLine(to: .init(x: x - sx * (k + l), y: y))
        }
        p.move(to: .init(x: c.x - h * 0.38, y: c.y + h * 0.28))
        p.addQuadCurve(to: .init(x: c.x + h * 0.38, y: c.y + h * 0.28), control: .init(x: c.x, y: c.y + h * 0.72))
        ctx.stroke(p, with: .color(Color.ink), style: .init(lineWidth: h * 0.19, lineCap: .round))
        for s in [-1.0, 1.0] {
            let r = h * 0.14
            ctx.fill(Path(ellipseIn: CGRect(x: c.x + s * h * 0.34 - r, y: c.y - h * 0.22 - r, width: 2 * r, height: 2 * r)), with: .color(Color.ink))
        }
    }
}
private struct WheelArt: View {
    var body: some View {
        ZStack {
            ForEach(0..<4) { i in
                SectorShape(start: Double(i) * .pi / 2 + 0.3, end: Double(i + 1) * .pi / 2 + 0.3, radius: 50, offset: i == 3 ? 12 : 0)
                    .fill([Color.paper, Palette.people[2], Color.ink, Palette.people[0]][i])
            }
        }
    }
}
