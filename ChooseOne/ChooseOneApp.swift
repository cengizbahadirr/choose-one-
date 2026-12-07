import SwiftUI

@main
struct ChooseOneApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

enum Screen { case home, finger, coin, wheel, face }

/// NavigationStack bilerek yok: kenardan geri kaydırma, oyun sırasında
/// ekranın kenarına basan parmakları yutardı.
struct RootView: View {
    @State private var screen: Screen = .home

    var body: some View {
        ZStack {
            switch screen {
            case .home: HomeView(open: go)
            case .finger: FingerView(exit: { go(.home) })
            case .coin: CoinView(exit: { go(.home) })
            case .face: FaceView(exit: { go(.home) })
            case .wheel: WheelView(exit: { go(.home) })
            }
        }
        .transition(.opacity)
        .statusBarHidden()
        .persistentSystemOverlays(screen == .home ? .automatic : .hidden)
        .defersSystemGestures(on: screen == .home ? [] : .all)
        .preferredColorScheme(.light)
    }

    private func go(_ s: Screen) {
        withAnimation(.easeInOut(duration: 0.25)) { screen = s }
    }
}
