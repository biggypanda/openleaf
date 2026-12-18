import SwiftUI
import UIKit

// MARK: - Bir defter yalnızca bir pencerede
//
// iPad'de uygulama birden fazla pencerede (Split View, Stage Manager) açık olabilir. Her pencerenin kendi
// tuvali vardır ve tuval sayfayı bütün olarak kaydeder: aynı defter iki pencerede açıkken eski hâli gösteren
// pencere, öbürünün yazdıklarını ezerdi. Bu yüzden bir defter açıkken başka pencerede açılmak istenirse,
// açık olduğu pencere öne getirilir.

/// Açık bir belgenin kaydı: hangi defter, bekleyen çizgiyi diske yazdıran işlev
struct OpenEditor {
    let notebook: UUID
    let flush: () -> Void
}

extension Library {
    /// Belge bir pencerede açıldı
    func editorOpened(_ notebook: UUID, scene: String, flush: @escaping () -> Void) {
        openEditors[scene] = OpenEditor(notebook: notebook, flush: flush)
    }

    /// Belge kapandı (yalnızca o pencerede hâlâ aynı defter kayıtlıysa silinir: yenisi önce açılmış olabilir)
    func editorClosed(_ notebook: UUID, scene: String) {
        if openEditors[scene]?.notebook == notebook { openEditors[scene] = nil }
    }

    /// Bütün açık belgelerin bekleyen çizgisini kaydettirir
    func flushOpenEditors() {
        dropClosedScenes()
        for editor in openEditors.values { editor.flush() }
    }

    /// Defter başka bir (hâlâ bağlı) pencerede açıksa o pencerenin kimliği
    func scene(showing notebook: UUID, except scene: String?) -> String? {
        dropClosedScenes()
        return openEditors.first { $0.key != scene && $0.value.notebook == notebook }?.key
    }

    /// Kapatılan pencerenin kaydı kalmasın (pencere kapanınca belgenin onDisappear'ı her zaman çalışmaz)
    private func dropClosedScenes() {
        let connected = Set(UIApplication.shared.connectedScenes.map(\.session.persistentIdentifier))
        for key in openEditors.keys where !connected.contains(key) { openEditors[key] = nil }
    }
}

enum SceneActivation {
    /// Verilen pencereyi öne getirir. Pencere artık yoksa false.
    @MainActor @discardableResult
    static func activate(_ scene: String) -> Bool {
        guard let target = UIApplication.shared.connectedScenes.first(where: { $0.session.persistentIdentifier == scene })
        else { return false }
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(session: target.session)) { _ in }
        return true
    }

    /// Öndeki pencere: etkin ve anahtar penceresi olan sahne; yoksa etkin herhangi biri, o da yoksa öne gelmekte
    /// olan biri. Hiçbiri yoksa nil: arka plandaki (görünmeyen) bir pencere rastgele seçilmesin.
    @MainActor
    static func frontSceneID() -> String? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let key = active.first { $0.windows.contains(where: \.isKeyWindow) } ?? active.first
            ?? scenes.first { $0.activationState == .foregroundInactive }
        return key?.session.persistentIdentifier
    }

    /// Pencere önde (görünür) mi
    @MainActor
    static func isForeground(_ scene: String) -> Bool {
        UIApplication.shared.connectedScenes.contains {
            $0.session.persistentIdentifier == scene
                && ($0.activationState == .foregroundActive || $0.activationState == .foregroundInactive)
        }
    }

    /// Pencere hâlâ bağlı mı
    @MainActor
    static func isConnected(_ scene: String) -> Bool {
        UIApplication.shared.connectedScenes.contains { $0.session.persistentIdentifier == scene }
    }
}

/// Görünümün içinde bulunduğu pencerenin (sahnenin) kimliğini bildirir
struct SceneIDReader: UIViewRepresentable {
    var onChange: (UIWindowScene?) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onChange = onChange
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((UIWindowScene?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            DispatchQueue.main.async { [weak self] in self?.onChange?(scene) }
        }
    }
}

/// Uygulama açıkken yalnızca bir kez (ve tek pencerede) gösterilecek istemler: tanıtım, yenilikler,
/// yedek soruları. Birden fazla pencere açıkken her birinde ayrı ayrı çıkmasın.
/// Bir istemi gösteren pencere kapanırsa (istem yanıtlanmadan) başka pencere yeniden gösterebilir.
enum OncePerLaunch {
    @MainActor private static var holders: [String: String] = [:]

    /// İstemi bu pencere gösterebilir mi: kimse tutmuyorsa, tutan bu pencereyse ya da tutan pencere kapandıysa evet
    @MainActor static func claim(_ key: String, scene: String?) -> Bool {
        let me = scene ?? ""
        if let holder = holders[key], holder != me, !holder.isEmpty, SceneActivation.isConnected(holder) { return false }
        holders[key] = me
        return true
    }

    /// İstem kapandı (yanıtlandı ya da vazgeçildi): kalıcı "görüldü" bayrağı ayrıca tutulur
    @MainActor static func release(_ key: String) { holders[key] = nil }
}
