import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let ink = Color(hex: 0x1B1926)
    static let paper = Color(hex: 0xF6F1E7)
}

/// Her oyunun rengi. Çarkın sayfası siyah, rengi yalnızca menü kutusunda.
enum Theme {
    static let finger = Color(hex: 0xFF5A4E)
    static let coin = Color(hex: 0xFFC233)
    static let face = Color(hex: 0x19B98A)
    static let wheel = Color(hex: 0x2F7BFF)
}

enum Palette {
    /// Her kişiye ayrı renk. Yan yana geldiklerinde karışmasınlar diye sıra önemli.
    static let people: [Color] = [
        Color(hex: 0xFF5A4E), Color(hex: 0x2F7BFF), Color(hex: 0xFFC233), Color(hex: 0x19B98A),
        Color(hex: 0xA65BFF), Color(hex: 0xFF8A1F), Color(hex: 0xFF7EB6), Color(hex: 0x35CDE8),
        Color(hex: 0x9BD72E), Color(hex: 0x9A6A4B),
    ]
}

@MainActor enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func pop() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
    static func win() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func reject() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

extension Font {
    static func heavy(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded) }
    static func label(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
}

struct RoundIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.paper)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color.ink))
                .overlay(Circle().stroke(Color.paper.opacity(0.35), lineWidth: 1.5))
        }
        .accessibilityLabel(label)
    }
}

/// Çoklu dokunuşu ham haliyle SwiftUI'a taşır.
struct TouchLayer: UIViewRepresentable {
    enum Kind { case began, moved, ended }
    let onTouch: (Kind, ObjectIdentifier, CGPoint) -> Void

    func makeUIView(context: Context) -> TouchUIView {
        let v = TouchUIView()
        v.onTouch = onTouch
        return v
    }
    func updateUIView(_ v: TouchUIView, context: Context) { v.onTouch = onTouch }

    final class TouchUIView: UIView {
        var onTouch: ((Kind, ObjectIdentifier, CGPoint) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError() }

        private func send(_ kind: Kind, _ touches: Set<UITouch>) {
            for t in touches { onTouch?(kind, ObjectIdentifier(t), t.location(in: self)) }
        }
        override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { send(.began, t) }
        override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { send(.moved, t) }
        override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { send(.ended, t) }
        override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { send(.ended, t) }
    }
}
