import UIKit
import PencilKit

/// El yazısını metne çevirip panoya koyar ("metin olarak kopyala").
/// iPadOS 27'de PencilKit'in kendi tanıyıcısı (vuruşları doğrudan okur, seçim desteği var);
/// daha eski sürümlerde ve tanıyıcı dili desteklemiyorsa Vision ile mürekkebin görüntüsü okunur.
/// İkisi de cihazda çalışır, ağ kullanmaz.
enum HandwritingText {
    /// `drawing` içinden metni çıkarır. `selection` verilirse (iPadOS 27) yalnızca o vuruşlar okunur.
    static func recognize(_ drawing: PKDrawing, selection: Set<UUID> = []) async -> String {
        if #available(iOS 27.0, *) {
            let recognizer = PKStrokeRecognizer(preferredLanguages: preferredLanguages())
            await recognizer.updateDrawing(drawing)
            let text = await recognizer.recognizedText(strokeIDs: selection.isEmpty ? nil : selection)
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
            // Tanıyıcı boş döndüyse seçili vuruşları Vision'a ver
            if !selection.isEmpty {
                let picked = PKDrawing(strokes: drawing.strokes.filter { selection.contains($0.id) })
                return await vision(picked)
            }
        }
        return await vision(drawing)
    }

    private static func vision(_ drawing: PKDrawing) async -> String {
        let data = drawing.dataRepresentation()
        return await Task.detached(priority: .userInitiated) { InkRecognizer.text(data) }.value
    }

    /// Kullanıcının dillerinden tanıyıcının desteklediği kadarı (hiçbiri yoksa nil: tanıyıcı kendisi seçer)
    @available(iOS 27.0, *)
    private static func preferredLanguages() -> [Locale.Language]? {
        let supported = PKStrokeRecognizer.supportedLanguages
        var list: [Locale.Language] = []
        for id in Locale.preferredLanguages {
            let lang = Locale.Language(identifier: id)
            if let match = supported.first(where: { $0.minimalIdentifier == lang.minimalIdentifier })
                ?? supported.first(where: { $0.languageCode == lang.languageCode }),
               !list.contains(match) {
                list.append(match)
            }
        }
        return list.isEmpty ? nil : list
    }
}
