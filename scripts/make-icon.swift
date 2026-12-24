// Uygulama ikonunun 1024 px ana görselini logonun geometrisinden çizer.
// Doğrudan çalıştırılmaz; geometriyi uygulamayla paylaşabilmek için scripts/make-icon.sh derler.

import AppKit

@main
enum MakeIcon {
    static func main() throws {
        let output = CommandLine.arguments.dropFirst().first ?? "icon-1024.png"
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // macOS ikon ızgarası: 1024'lük tuvalde 824'lük plaka ve yumuşak bir gölge.
        let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
        context.addPath(shape)
        context.setFillColor(CGColor(srgbRed: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1))
        context.fillPath()
        context.restoreGState()

        // Düz siyah Dock'ta delik gibi durur; üstten gelen hafif bir ışık yüzey hissi verir.
        context.saveGState()
        context.addPath(shape)
        context.clip()
        let light = CGGradient(
            colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.10), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1]
        )!
        context.drawLinearGradient(light, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 420), options: [])
        context.restoreGState()

        // Logo geometrisi y'si aşağı artan bir tuvaldedir.
        context.translateBy(x: 0, y: 1024)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(LogoGeometry.transform(to: CGRect(x: 212, y: 212, width: 600, height: 600)))
        context.addPath(LogoShape.cgPath())
        context.setFillColor(Brand.redCG)
        context.fillPath(using: .evenOdd)

        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: output))
    }
}
