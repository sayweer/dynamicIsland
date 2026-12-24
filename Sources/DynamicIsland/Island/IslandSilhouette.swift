import SwiftUI

/// Ekranın üst kenarından dökülen siluet: üstte içbükey omuzlar, altta tam yaylar.
/// `rect` gövdedir; omuzlar gövdenin dışına taşar, böylece içerik ve tıklama alanı
/// omuzlardan etkilenmez.
struct IslandSilhouette: Shape {
    var shoulder: CGFloat
    var bottom: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = edge(in: rect)
        path.closeSubpath()
        return path
    }

    /// Yalnız yanlar ve alt kenar: ekranın en üst çizgisine kontur çizilmez, çünkü orada
    /// ada biter değil, ekran çerçevesine karışır.
    func edge(in rect: CGRect) -> Path {
        let shoulder = min(self.shoulder, rect.height / 2)
        let bottom = min(self.bottom, rect.height - shoulder, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - shoulder, y: rect.minY))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY),
            tangent2End: CGPoint(x: rect.minX, y: rect.minY + max(shoulder, 0.01)), radius: shoulder
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - bottom))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX + bottom, y: rect.maxY), radius: bottom
        )
        path.addLine(to: CGPoint(x: rect.maxX - bottom, y: rect.maxY))
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.maxY - bottom), radius: bottom
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + shoulder))
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX + max(shoulder, 0.01), y: rect.minY), radius: shoulder
        )
        return path
    }
}

/// Siluetin açık hâldeki ince kenar çizgisi.
struct IslandEdge: Shape {
    var shoulder: CGFloat
    var bottom: CGFloat

    func path(in rect: CGRect) -> Path {
        IslandSilhouette(shoulder: shoulder, bottom: bottom).edge(in: rect)
    }
}

/// Genişlik ve yüksekliğin ayrı yaylarla sürülmesini sağlar. SwiftUI'nin `.frame`'i kendi
/// başına ara değer üretmez; bu görünümler her karede gerçek sayıyı içeriğe verir, böylece
/// siyah şekil ile içeriğin maskesi hiçbir karede ayrışmaz.
struct HorizontalDriver<Content: View>: View, Animatable {
    var width: CGFloat
    var offset: CGFloat
    let content: (_ width: CGFloat, _ offset: CGFloat) -> Content

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, offset) }
        set { (width, offset) = (newValue.first, newValue.second) }
    }

    var body: some View { content(width, offset) }
}

struct VerticalDriver<Content: View>: View, Animatable {
    var height: CGFloat
    var bottom: CGFloat
    var shoulder: CGFloat
    let content: (_ height: CGFloat, _ bottom: CGFloat, _ shoulder: CGFloat) -> Content

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(height, AnimatablePair(bottom, shoulder)) }
        set { (height, bottom, shoulder) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    var body: some View { content(max(height, 0), max(bottom, 0), max(shoulder, 0)) }
}
