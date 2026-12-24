import AppKit
import SwiftUI

/// Bir oynatıcının belli bir andaki durumu. Konum saklanmaz, hesaplanır: kaynaklar
/// "şu anda 42. saniyedeydi ve 1x hızla ilerliyor" der, gerisi saatin işidir. Böylece
/// ilerleme çubuğu yoklama aralığında zıplamaz, her karede doğru yerde durur.
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album = ""
    var isPlaying: Bool
    /// 0: bilinmiyor ya da canlı yayın.
    var duration: Double
    var elapsed: Double
    var capturedAt = Date()
    var rate = 1.0
    var appName: String
    var bundleID: String?

    var trackKey: String { "\(title)|\(artist)|\(album)" }

    var canSeek: Bool { duration > 0 }

    func position(at date: Date = Date()) -> Double {
        let moved = isPlaying ? date.timeIntervalSince(capturedAt) * (rate > 0 ? rate : 1) : 0
        let position = max(elapsed + moved, 0)
        return duration > 0 ? min(position, duration) : position
    }

    func fraction(at date: Date = Date()) -> Double {
        duration > 0 ? position(at: date) / duration : 0
    }

    /// Aynı parça, konumu `date` anına sabitlenmiş ve oynatma durumu değişmiş hâli.
    func toggled(at date: Date = Date()) -> NowPlaying {
        var copy = self
        copy.elapsed = position(at: date)
        copy.capturedAt = date
        copy.isPlaying.toggle()
        return copy
    }

    func seeked(toFraction fraction: Double, at date: Date = Date()) -> NowPlaying {
        var copy = self
        copy.elapsed = min(max(fraction, 0), 1) * duration
        copy.capturedAt = date
        return copy
    }
}

/// Kapak ve ondan çıkarılan ortam rengi. Görsel arka planda çözülür.
struct Artwork: Equatable {
    let id: String
    let image: NSImage
    let tint: Color

    init?(id: String, data: Data) {
        guard let image = NSImage(data: data), image.isValid else { return nil }
        self.init(id: id, image: image)
    }

    init(id: String, image: NSImage) {
        self.id = id
        self.image = image
        tint = Self.vividColor(of: image)
    }

    static func == (a: Artwork, b: Artwork) -> Bool { a.id == b.id }

    /// Kapağın en canlı baskın rengi. Düz ortalama hemen her kapakta çamur rengi
    /// verdiği için pikseller doygunluklarıyla ağırlıklandırılır.
    private static func vividColor(of image: NSImage) -> Color {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return .white }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]) / 255, g = Double(pixels[index + 1]) / 255, b = Double(pixels[index + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b)
            let saturation = high > 0 ? (high - low) / high : 0
            let weight = 0.02 + saturation * saturation * high
            red += r * weight; green += g * weight; blue += b * weight; total += weight
        }
        let color = NSColor(srgbRed: red / total, green: green / total, blue: blue / total, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // Siyah zeminde kaybolmayacak kadar parlak, göz almayacak kadar ölçülü.
        return Color(hue: hue, saturation: min(saturation, 0.8), brightness: min(max(brightness, 0.62), 0.92))
    }
}

/// Oynatıcı bilgisinin geldiği yol. İki uygulaması var: sistem köprüsü ve AppleScript.
@MainActor
protocol PlayerSource: AnyObject {
    var onTrack: ((NowPlaying?, _ artworkID: String) -> Void)? { get set }
    var onArtwork: ((Artwork) -> Void)? { get set }
    func start()
    func stop()
    func send(_ command: PlayerCommand)
}

enum PlayerCommand: Equatable {
    case toggle, next, previous
    case seek(seconds: Double, fraction: Double)
}
