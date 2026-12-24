import SwiftUI
import UniformTypeIdentifiers

/// Pencerenin kökü. Ada, şeffaf tuvalin üst ortasında durur; yalnız şekli değişir.
struct NotchRootView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var shelf: ShelfManager
    let onShelved: (Int) -> Void
    let dismissAlert: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            IslandBackdrop()
            // İçerik kendi son boyutunda durur, büyüyen siyah şekil onu açığa çıkarır.
            // Maske ile zemin aynı hareketi izlediği için hiçbir karede dışarı taşmaz.
            IslandContent(dismissAlert: dismissAlert)
                .mask(alignment: .top) { IslandShape() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .contentShape(IslandHitShape(target: vm.islandBody))
        .onTapGesture { vm.expand(by: .click) }
        .onDrop(of: IslandDropDelegate.types, delegate: IslandDropDelegate(vm: vm, shelf: shelf, onShelved: onShelved))
        .environment(\.locale, Format.locale)
        // Panel hiçbir zaman etkin uygulamaya ait değil; sistem denetimleri soluk çizilmesin.
        .environment(\.controlActiveState, .key)
    }
}

/// Tıklama ve bırakma alanı: tuvalin tamamı değil, yalnız adanın gövdesi.
private struct IslandHitShape: Shape {
    let target: IslandLayout.Body

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.midX - target.width / 2 + target.offsetX, y: rect.minY,
            width: target.width, height: target.height
        ))
    }
}

/// Adanın o anki silueti. Genişlik ve yükseklik ayrı yaylarla ilerler.
private struct IslandShape: View {
    @EnvironmentObject private var vm: NotchViewModel

    var body: some View {
        let target = vm.islandBody
        let wake = vm.isAwake ? Motion.wake : nil
        HorizontalDriver(width: target.width, offset: target.offsetX) { width, offset in
            VerticalDriver(height: target.height, bottom: target.bottomRadius, shoulder: target.shoulder) { height, bottom, shoulder in
                IslandSilhouette(shoulder: shoulder, bottom: bottom)
                    .frame(width: max(width, 0), height: height)
                    .offset(x: offset)
            }
            .animation(wake ?? Motion.height(to: vm.presentation), value: target)
        }
        .animation(wake ?? Motion.width(to: vm.presentation), value: target)
    }
}

/// Siyah gövde. Kapalıyken gölge ve kontur yoktur: donanım gölge düşürmez.
private struct IslandBackdrop: View {
    @EnvironmentObject private var vm: NotchViewModel

    var body: some View {
        let lifted = !vm.presentation.isClosed
        IslandShape()
            .foregroundStyle(Theme.Surface.base)
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 18, y: 6)
            .animation(Motion.standard, value: lifted)
    }
}

private struct IslandContent: View {
    @EnvironmentObject private var vm: NotchViewModel
    let dismissAlert: () -> Void

    var body: some View {
        let target = vm.layout.body(for: vm.presentation, tab: vm.activeTab, wings: vm.wings)
        ZStack(alignment: .top) {
            switch vm.presentation {
            case .rest, .compact:
                PillView()
                    .frame(width: target.width, height: target.height)
                    .offset(x: target.offsetX)
                    .transition(.handoff)
            case .peek:
                PeekView(dismiss: dismissAlert)
                    .frame(width: target.width, height: target.height)
                    .transition(.handoff)
            case .drop:
                DropView()
                    .frame(width: target.width, height: target.height)
                    .transition(.handoff)
            case .open:
                PanelView()
                    .frame(width: target.width, height: target.height)
                    .transition(.handoff)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Adanın tamamı tek bir bırakma hedefidir; hangi yarıya bırakıldığı konumdan okunur.
/// İç içe hedefler imleç birinden ötekine geçerken adayı kapatıyordu.
struct IslandDropDelegate: DropDelegate {
    let vm: NotchViewModel
    let shelf: ShelfManager
    let onShelved: (Int) -> Void

    static let types: [UTType] = [.fileURL, .image, .url, .plainText]

    func validateDrop(info: DropInfo) -> Bool {
        // Adadan dışarı sürüklenen öğe yine rafa düşüp kendini çoğaltmasın.
        !vm.isDraggingOut && info.hasItemsConforming(to: Self.types) && !vm.targets(hasFiles: hasFiles(info)).isEmpty
    }

    func dropEntered(info: DropInfo) {
        vm.beginDrop(hasFiles: hasFiles(info))
        aim(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        aim(info)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        // Ada şekil değiştirirken sahte bir "çıktı" gelebilir; imleç gerçekten dışarıda mı,
        // pencere denetçisi konuma bakıp karar verir.
        vm.aim(nil)
        vm.onDropExit?()
    }

    func performDrop(info: DropInfo) -> Bool {
        let zone = zone(info)
        let providers = info.itemProviders(for: Self.types)
        vm.endDrop()
        switch zone {
        case .shelf:
            return shelf.handle(providers: providers, completion: onShelved)
        case .airDrop:
            DropUtilities.loadFileURLs(from: providers) { shelf.airDrop(urls: $0) }
            return true
        case nil:
            return false
        }
    }

    private func aim(_ info: DropInfo) { vm.aim(zone(info)) }
    private func hasFiles(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    private func zone(_ info: DropInfo) -> DropZone? {
        let body = vm.layout.body(for: .drop, tab: vm.activeTab, wings: vm.wings)
        // Konum tuval koordinatındadır; ada tuvalin ortasında durur.
        let left = (vm.layout.canvas.width - body.width) / 2
        return IslandLayout.dropZone(x: info.location.x - left, width: body.width, targets: vm.dropTargets)
    }
}
