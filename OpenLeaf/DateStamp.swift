import UIKit
import PencilKit

/// Tarih damgası: bugünün tarihi, kalemin renginde saydam bir resim olarak sayfaya konur.
/// Resim gibi taşınır, büyütülür ve silinir; dışa aktarılan PDF'te de görünür.
enum DateStamp {
    /// Damganın yazı boyutu (kanonik sayfa noktası; sayfa genişliği 768)
    static let pointSize: CGFloat = 22

    static func text(_ date: Date = Date(), locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale))
    }

    /// Damga resmi mi (saydam zeminli tek renk yazı)? Öyleyse yazının rengi; değilse nil.
    /// Fotoğraflar JPEG olarak kaydedildiği için saydamlık taşımaz; saydam resim yalnızca damgadan gelir.
    static func inkColor(of image: UIImage) -> UIColor? {
        guard let cg = image.cgImage else { return nil }
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return nil
        default: break
        }
        // Küçük bir kopyada en opak pikselin rengini oku
        let w = min(cg.width, 240), h = max(1, cg.height * w / max(cg.width, 1))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var best = -1, bestAlpha: UInt8 = 0, transparent = 0
        for i in 0..<(w * h) {
            let a = px[i * 4 + 3]
            if a == 0 { transparent += 1 }
            if a > bestAlpha { bestAlpha = a; best = i }
        }
        // Damgada piksellerin çoğu saydamdır; neredeyse hiç saydam alanı olmayan resim damga sayılmaz
        guard best >= 0, bestAlpha > 128, transparent * 2 > w * h else { return nil }
        let a = CGFloat(bestAlpha) / 255
        func c(_ v: UInt8) -> CGFloat { min(1, CGFloat(v) / 255 / a) }
        return UIColor(red: c(px[best * 4]), green: c(px[best * 4 + 1]), blue: c(px[best * 4 + 2]), alpha: 1)
    }

    /// Koyu kâğıtta kalem mürekkebi gibi açık renge döner (PencilKit'in kendi dönüşümüyle)
    static func adaptive(_ color: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? PKInkingTool.convertColor(color, from: .light, to: .dark) : color }
    }

    /// Saydam zeminde, keskin görünsün diye 3 kat çözünürlükte çizilmiş yazı ve kanonik boyutu
    static func image(_ text: String, color: UIColor) -> (image: UIImage, size: CGSize)? {
        guard !text.isEmpty else { return nil }
        let base = UIFont.systemFont(ofSize: pointSize, weight: .medium)
        let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: pointSize) } ?? base
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 4
        let size = CGSize(width: ceil(measured.width) + pad * 2, height: ceil(measured.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            (text as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: attrs)
        }
        return (image, size)
    }
}
