import SwiftUI

/// Bütün hareketin tek kaynağı. Eğriler buradan alınır ki ada tek bir malzemeden yapılmış
/// gibi davransın; hız tercihi ve Hareketi Azalt burada uygulanır.
@MainActor
enum Motion {
    static var factor: Double { Preferences.shared.animationSpeed.factor }

    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Şekil

    /// Ada önce yana açılır, sonra aşağı dökülür: genişlik yükseklikten hızlıdır.
    static func width(to presentation: IslandPresentation) -> Animation? { shape(to: presentation, response: 0.38) }
    static func height(to presentation: IslandPresentation) -> Animation? { shape(to: presentation, response: 0.46) }

    private static func shape(to presentation: IslandPresentation, response: Double) -> Animation? {
        guard !reduced else { return nil }
        switch presentation {
        case .open: return .spring(response: response * factor, dampingFraction: damping(travel: 400))
        case .peek, .drop: return .spring(response: response * factor, dampingFraction: damping(travel: 190))
        // Kapanış yaylanmaz: bir an bile gerçek çentikten kısa görünmemeli.
        case .rest, .compact: return .spring(response: 0.32 * factor, dampingFraction: 1)
        }
    }

    /// Uzun yolda da kısa yolda da taşma yaklaşık 5 pt kalsın diye sönüm yola göre seçilir.
    nonisolated static func damping(travel: Double) -> Double {
        let decay = -log(min(5 / max(travel, 1), 0.09))
        return decay / (Double.pi * Double.pi + decay * decay).squareRoot()
    }

    /// İmleç çentiğe değdiğinde verilen anlık karşılık.
    static var wake: Animation? { reduced ? nil : .spring(response: 0.26 * factor, dampingFraction: 0.62) }

    // MARK: - İçerik

    static var contentIn: Animation { .easeOut(duration: 0.2 * factor).delay(reduced ? 0 : 0.07 * factor) }
    static var contentOut: Animation { .easeIn(duration: 0.09 * factor) }

    /// Küçük geri bildirimler: basma, üzerine gelme, bırakma bölgesi vurgusu.
    static var quick: Animation { .easeOut(duration: 0.15 * factor) }

    /// Liste ekleme/silme, sekme kapsülü, ilerleme çubukları.
    static var standard: Animation {
        reduced ? .easeOut(duration: 0.15) : .spring(response: 0.3 * factor, dampingFraction: 0.9)
    }
}

/// İçerik değişimi: eskisi yerinde bulanıklaşıp söner, yenisi hafifçe düşerek netleşir.
private struct ContentHandoff: ViewModifier {
    let opacity: Double
    let blur: CGFloat
    let drop: CGFloat

    func body(content: Content) -> some View {
        content.opacity(opacity).blur(radius: blur).offset(y: drop)
    }
}

extension AnyTransition {
    @MainActor
    static var handoff: AnyTransition {
        let resting = ContentHandoff(opacity: 1, blur: 0, drop: 0)
        guard !Motion.reduced else {
            return .opacity.animation(.easeOut(duration: 0.15))
        }
        return .asymmetric(
            insertion: .modifier(active: ContentHandoff(opacity: 0, blur: 8, drop: -6), identity: resting)
                .animation(Motion.contentIn),
            removal: .modifier(active: ContentHandoff(opacity: 0, blur: 6, drop: 0), identity: resting)
                .animation(Motion.contentOut)
        )
    }

    /// Kamera ve web görünümü AppKit katmanlarıdır; bulanıklaştırılamazlar.
    @MainActor
    static var plainFade: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.contentIn), removal: .opacity.animation(Motion.contentOut))
    }
}
