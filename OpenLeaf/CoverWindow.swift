import SwiftUI
import UIKit

/// Kilit ekranlarını (uygulama kilidi, kilitli defter, PIN) sahnenin ayrı bir penceresinde, her şeyin üstünde gösterir.
///
/// Kilit ekranları önceden ana görünümün üstüne bindirilmişti. Ama SwiftUI'nin açtığı pencereler (paylaşım sayfası,
/// ayar sayfaları, uyarılar) ana görünümün üstünde sunulduğu için kilit ekranının da üstünde kalıyordu: uygulama
/// kilitliyken paylaşım sayfası görünür ve kullanılabilir kalıyor, sayfa açıkken istenen PIN ekranı sayfanın
/// arkasında kalıyordu. Ayrı pencere bunların hepsinin üstünde durur. Görünürken klavye odağını da alır,
/// böylece donanım klavyesi kısayolları alttaki defterde çalışmaz; VoiceOver da yalnızca kilit ekranını okur.
extension View {
    /// `level`: aynı sahnedeki kilit pencereleri arasındaki sıra (büyük olan üstte)
    func coverWindow<Cover: View>(level: Int, visible: Bool, @ViewBuilder cover: @escaping () -> Cover) -> some View {
        background(CoverWindowAnchor(level: level, visible: visible, cover: cover))
    }
}

/// Kilit ekranını taşıyan pencere. Sınıfı ayrı ki aynı sahnedeki diğer kilit pencereleri bulunabilsin.
final class CoverWindow: UIWindow {
    var order = 0
}

private struct CoverWindowAnchor<Cover: View>: UIViewRepresentable {
    var level: Int
    var visible: Bool
    var cover: () -> Cover

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.isHidden = true
        let coordinator = context.coordinator
        view.onWindowChange = { [weak coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.apply(anchor: view)
        }
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.level = level
        context.coordinator.visible = visible
        context.coordinator.content = AnyView(cover())
        context.coordinator.apply(anchor: view)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    final class AnchorView: UIView {
        var onWindowChange: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?()
        }
    }

    @MainActor
    final class Coordinator {
        var level = 0
        var visible = false
        var content = AnyView(EmptyView())
        private var window: CoverWindow?
        private var host: UIHostingController<AnyView>?
        /// Görünüm ağacındaki ana pencere (kilit kalkınca odak buraya döner)
        private weak var mainWindow: UIWindow?
        private var hideWork: DispatchWorkItem?

        func apply(anchor: UIView) {
            if let w = anchor.window, !(w is CoverWindow) { mainWindow = w }
            guard let scene = mainWindow?.windowScene else { return }
            let window = window ?? makeWindow(scene)
            host?.rootView = content
            window.order = level
            window.windowLevel = .alert + CGFloat(1 + level)
            // Uygulamanın tema seçimi (açık/koyu) ana pencereye uygulanıyor; kilit ekranı da aynı görünsün
            window.overrideUserInterfaceStyle = mainWindow?.overrideUserInterfaceStyle ?? .unspecified

            if visible {
                hideWork?.cancel()
                hideWork = nil
                window.isUserInteractionEnabled = true
                window.accessibilityElementsHidden = false
                if window.isHidden {
                    window.isHidden = false
                    UIAccessibility.post(notification: .screenChanged, argument: nil)
                }
                if !window.isKeyWindow, isTopVisible(window, in: scene) { window.makeKey() }
            } else if !window.isHidden, hideWork == nil {
                // Kapanırken alttaki ekran hemen dokunulabilir olsun
                window.isUserInteractionEnabled = false
                window.accessibilityElementsHidden = true
                // Kapanış geçişi (opaklık) görünsün diye pencere biraz sonra gizlenir
                let work = DispatchWorkItem { [weak self] in
                    guard let self, let window = self.window else { return }
                    self.hideWork = nil
                    guard !self.visible else { return }
                    window.isHidden = true
                    self.restoreKey(in: scene)
                }
                hideWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
        }

        private func makeWindow(_ scene: UIWindowScene) -> CoverWindow {
            let w = CoverWindow(windowScene: scene)
            let h = UIHostingController(rootView: content)
            h.view.backgroundColor = .clear
            // VoiceOver yalnızca kilit ekranını okusun, alttaki pencereleri değil
            w.accessibilityViewIsModal = true
            w.rootViewController = h
            w.backgroundColor = .clear
            w.isHidden = true
            window = w
            host = h
            return w
        }

        /// Bu pencere görünür kilit pencerelerinin en üstündeyse klavye odağını alabilir
        private func isTopVisible(_ window: CoverWindow, in scene: UIWindowScene) -> Bool {
            !scene.windows.contains { ($0 as? CoverWindow).map { $0 !== window && !$0.isHidden && $0.order > window.order } ?? false }
        }

        /// Odağı kalan en üstteki kilit penceresine, yoksa ana pencereye verir
        private func restoreKey(in scene: UIWindowScene) {
            let top = scene.windows.compactMap { $0 as? CoverWindow }.filter { !$0.isHidden }.max { $0.order < $1.order }
            if let top { top.makeKey() } else { mainWindow?.makeKey() }
        }

        func tearDown() {
            hideWork?.cancel()
            hideWork = nil
            if let window, let scene = window.windowScene {
                window.isHidden = true
                restoreKey(in: scene)
            }
            window = nil
            host = nil
        }
    }
}
