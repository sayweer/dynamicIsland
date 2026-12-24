import SwiftUI

/// Üzerine dosya sürüklenirken adanın aldığı hâl: iki büyük hedef ve dosyaya uzanan
/// karakter. Hedefler yalnız görünümdür; bırakmayı adanın tamamı karşılar.
struct DropView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        HStack(spacing: 10) {
            if vm.dropTargets.contains(.shelf) {
                target(.shelf, title: "Rafa bırak", detail: "Burada beklesin") {
                    MascotView(mood: vm.dropZone == .airDrop ? .calm : .eager, tint: prefs.accentColor, followsPointer: true)
                        .frame(width: 30, height: 50)
                }
            }
            if vm.dropTargets.contains(.airDrop) {
                target(.airDrop, title: "AirDrop", detail: "Hemen gönder") {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(vm.dropZone == .airDrop ? Theme.Ink.primary : Theme.Ink.secondary)
                        .frame(height: 50)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(height: IslandLayout.dropSize.height)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func target(_ zone: DropZone, title: String, detail: String, @ViewBuilder icon: () -> some View) -> some View {
        let isActive = vm.dropZone == zone
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.inner(panel: prefs.expandedCornerRadius) + 4, style: .continuous)
        return VStack(spacing: 6) {
            icon()
            VStack(spacing: 1) {
                Text(title).font(Theme.Text.bodyStrong).foregroundStyle(Theme.Ink.primary)
                Text(detail).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(isActive ? Theme.Surface.pressed : Theme.Surface.well))
        .overlay(shape.strokeBorder(isActive ? Theme.Ink.primary : Theme.Surface.hairline, lineWidth: isActive ? 1.5 : 1))
        .scaleEffect(isActive && !Motion.reduced ? 1.015 : 1)
    }
}
