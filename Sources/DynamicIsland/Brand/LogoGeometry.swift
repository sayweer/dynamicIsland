import SwiftUI

/// Logonun sayısal tanımı. Ölçüler 4000 px'lik özgün PNG'den alındı ve 1000×1000'lik
/// tuvale indirgendi; bu sayılardan çizilen logo özgün görselle piksel piksel örtüşür.
/// Görsel dosyası gömmek yerine geometri tutulur, çünkü parçalar (yüzler, gözler,
/// dokunaçlar) ayrı ayrı hareket eder ve her boyutta keskin kalmalıdır.
enum LogoGeometry {
    /// Çizimin tuvaldeki sınır kutusu.
    static let bounds = CGRect(x: 318.75, y: 184, width: 362.5, height: 618.25)
    /// Yalnız küp baş (dokunaçsız kırpım).
    static let headBounds = CGRect(x: 318.75, y: 184, width: 362.5, height: 355)
    static let cornerRadius: CGFloat = 13.75
    static let tentacleWidth: CGFloat = 42.875

    static let topFace = [
        CGPoint(x: 500, y: 181.82), CGPoint(x: 667.5, y: 279.54),
        CGPoint(x: 500, y: 377.26), CGPoint(x: 332.5, y: 279.54),
    ]
    static let leftFace = [
        CGPoint(x: 318.75, y: 306.51), CGPoint(x: 486.25, y: 404.22),
        CGPoint(x: 486.25, y: 548.93), CGPoint(x: 318.75, y: 451.23),
    ]
    /// Sağ yüz, sol yüzün x = 500 eksenindeki aynadaki görüntüsüdür.
    static let rightFace = leftFace.map { CGPoint(x: 1000 - $0.x, y: $0.y) }

    static let eyes = [
        CGRect(x: 406.5, y: 420, width: 31, height: 46.75),
        CGRect(x: 562.5, y: 420, width: 31, height: 46.75),
    ]

    struct Tentacle {
        let centerX: CGFloat
        let top: CGFloat
        let length: CGFloat
    }

    static let tentacles = [
        Tentacle(centerX: 369.4, top: 517.5, length: 202.75),
        Tentacle(centerX: 451.2, top: 564.25, length: 238),
        Tentacle(centerX: 537, top: 564.25, length: 183.5),
        Tentacle(centerX: 622.9, top: 513.75, length: 175.5),
    ]

    /// `source` kutusunu `rect` içine oranını koruyarak, ortalayarak sığdıran dönüşüm.
    static func transform(from source: CGRect = bounds, to rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width / source.width, rect.height / source.height)
        return CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: rect.midX - source.midX * scale,
            ty: rect.midY - source.midY * scale
        )
    }

    static func facePath(_ corners: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = corners.first, let last = corners.last else { return path }
        path.move(to: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2))
        for index in corners.indices {
            path.addArc(
                tangent1End: corners[index],
                tangent2End: corners[(index + 1) % corners.count],
                radius: cornerRadius
            )
        }
        path.closeSubpath()
        return path
    }

    /// Dokunacın orta çizgisi. `stretch` boyu, `bend` ucun yatay kaymasını verir
    /// (tuval birimi); `bend == 0` iken yuvarlak uçlu kontur özgün kapsülün aynısıdır.
    static func tentaclePath(_ tentacle: Tentacle, stretch: CGFloat = 1, bend: CGFloat = 0) -> CGPath {
        let radius = tentacleWidth / 2
        let start = CGPoint(x: tentacle.centerX, y: tentacle.top + radius)
        let run = max(tentacle.length * stretch - tentacleWidth, 0.01)
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(
            to: CGPoint(x: start.x + bend, y: start.y + run),
            control: CGPoint(x: start.x, y: start.y + run * 0.55)
        )
        return path
    }
}

/// Logonun tek parça, hareketsiz hâli: filigran, menü çubuğu simgesi ve küçük rozetler.
/// Gözler boşluktur (even-odd), arkadaki yüzey görünür.
struct LogoShape: Shape {
    var headOnly = false

    func path(in rect: CGRect) -> Path {
        let source = headOnly ? LogoGeometry.headBounds : LogoGeometry.bounds
        return Path(Self.cgPath(headOnly: headOnly))
            .applying(LogoGeometry.transform(from: source, to: rect))
    }

    static func cgPath(headOnly: Bool = false) -> CGPath {
        let path = CGMutablePath()
        for face in [LogoGeometry.topFace, LogoGeometry.leftFace, LogoGeometry.rightFace] {
            path.addPath(LogoGeometry.facePath(face))
        }
        for eye in LogoGeometry.eyes { path.addEllipse(in: eye) }
        guard !headOnly else { return path }
        for tentacle in LogoGeometry.tentacles {
            // Kontur kopyası uçlarda kendi üstüne biner ve even-odd dolguda delik açar;
            // hareketsiz çizimde özgün kapsülün kendisi kullanılır.
            let width = LogoGeometry.tentacleWidth
            path.addRoundedRect(
                in: CGRect(x: tentacle.centerX - width / 2, y: tentacle.top, width: width, height: tentacle.length),
                cornerWidth: width / 2, cornerHeight: width / 2
            )
        }
        return path
    }
}

extension LogoShape {
    /// `Shape.fill` varsayılanı gözleri de doldurur; logo her zaman even-odd ile dolmalı.
    func logoFill<S: ShapeStyle>(_ style: S) -> some View {
        fill(style, style: FillStyle(eoFill: true))
    }

    /// Menü çubuğu için şablon görsel: açık/koyu menü çubuğuna sistem kendisi uyarlar.
    static func templateImage(height: CGFloat) -> NSImage {
        let ratio = LogoGeometry.bounds.width / LogoGeometry.bounds.height
        let size = NSSize(width: (height * ratio).rounded(.up), height: height)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.concatenate(LogoGeometry.transform(to: rect))
            context.addPath(cgPath())
            context.setFillColor(.black)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Marka renkleri: logonun kendi değerleri.
enum Brand {
    static let red = Color(.sRGB, red: 227 / 255, green: 14 / 255, blue: 14 / 255)
    static let ink = Color(.sRGB, red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    static let redCG = CGColor(srgbRed: 227 / 255, green: 14 / 255, blue: 14 / 255, alpha: 1)
}
