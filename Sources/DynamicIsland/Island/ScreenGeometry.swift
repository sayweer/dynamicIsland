import AppKit

enum ScreenGeometry {
    /// Adanın duracağı ekran. `NSScreen.main` bilerek kullanılmıyor: anahtar pencereye göre
    /// değişir ve ada ekranlar arasında kendiliğinden "atlar".
    @MainActor
    static func target(for placement: Preferences.Placement, pointer: CGPoint = NSEvent.mouseLocation) -> NSScreen? {
        let screens = NSScreen.screens
        let preferred: NSScreen?
        switch placement {
        case .notch: preferred = screens.first(where: \.hasNotch)
        case .main: preferred = screens.first
        case .pointer: preferred = screens.first { NSMouseInRect(pointer, $0.frame, false) }
        }
        return preferred ?? screens.first
    }
}

extension NSScreen {
    var hasNotch: Bool { safeAreaInsets.top > 0 }

    /// Fiziksel çentiğin ekran koordinatındaki dikdörtgeni; çentik yoksa nil.
    var notchRect: CGRect? {
        guard hasNotch, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
        return CGRect(
            x: frame.minX + left.width,
            y: frame.maxY - safeAreaInsets.top,
            width: frame.width - left.width - right.width,
            height: safeAreaInsets.top
        )
    }

    /// Adanın yatay merkezi: varsa fiziksel çentiğin ortası, yoksa ekran ortası.
    var notchCenterX: CGFloat { notchRect?.midX ?? frame.midX }

    /// Ekranın üst kenarına yapışık, çentiğe ortalanmış dikdörtgen.
    func topAnchoredRect(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: notchCenterX - width / 2, y: frame.maxY - height, width: width, height: height)
    }

    /// Kapalı adanın çekirdeği: fiziksel çentik ya da onun yerini tutan kısa bir hap.
    /// Çentiksiz ekranda ortada saklanacak kamera yok, bu yüzden daha dardır ve menü
    /// çubuğundan aşağı taşmaz.
    var islandSize: CGSize {
        if let notch = notchRect { return notch.size }
        let menuBar = frame.maxY - visibleFrame.maxY
        return CGSize(width: 116, height: menuBar > 0 ? min(menuBar, 32) : 26)
    }
}
