import SwiftUI

/// Raf: dosyaları beklet, tek tek ya da topluca dışarı sürükle, AirDrop'la.
struct ShelfView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var shelf: ShelfManager
    @EnvironmentObject private var prefs: Preferences
    @ViewState private var selection: Set<UUID> = []

    private let columns = [GridItem(.adaptive(minimum: 88, maximum: 110), spacing: 8, alignment: .top)]

    var body: some View {
        if shelf.items.isEmpty {
            EmptyState(
                title: "Raf boş",
                detail: "Dosya, görsel ya da bağlantı sürükleyip çentiğe bırakın. Burada bekler, istediğiniz yere geri sürüklersiniz.",
                actionTitle: "Dosya Seç…", action: add
            )
            .background { Watermark() }
        } else {
            VStack(spacing: 8) {
                toolbar.frame(height: 28)
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(shelf.items) { tile($0).transition(.opacity) }
                    }
                    .padding(.bottom, 8)
                    .animation(Motion.standard, value: shelf.items.map(\.id))
                }
            }
        }
    }

    /// Seçilip sonra raftan çıkan öğenin kimliği `selection`'da kalabilir; kararlar yalnız
    /// ekranda gerçekten seçili duranlara göre verilir.
    private var picked: [ShelfItem] { shelf.items.filter { selection.contains($0.id) } }
    private var chosen: [ShelfItem] { picked.isEmpty ? shelf.items : picked }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Text(shelf.failure ?? (picked.isEmpty ? "\(shelf.items.count) öğe" : "\(picked.count) öğe seçili"))
                .font(Theme.Text.label)
                .foregroundStyle(shelf.failure == nil ? Theme.Ink.tertiary : Theme.attention)
            Spacer()
            // Tek hareketle hepsini taşımanın tutamağı.
            Label(picked.isEmpty ? "Tümünü sürükle" : "Seçilenleri sürükle", systemImage: "hand.draw")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Ink.primary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(Theme.Surface.raised))
                .overlay(dragArea { chosen })
                .accessibilityHidden(true)
            Button("AirDrop") {
                vm.collapseNow()
                shelf.airDrop(chosen)
            }
            .buttonStyle(.secondaryCapsule)
            IconButton(symbol: "plus", label: "Rafa dosya ekle", action: add)
            IconButton(symbol: "trash", label: picked.isEmpty ? "Rafı boşalt" : "Seçilenleri raftan çıkar") {
                shelf.remove(chosen)
                selection = []
            }
        }
    }

    private func tile(_ item: ShelfItem) -> some View {
        ShelfTile(item: item, isSelected: selection.contains(item.id), isFresh: shelf.fresh.contains(item.id)) {
            dragArea(onClick: { select(item, $0) }, onDoubleClick: { open(item) }) {
                selection.contains(item.id) ? chosen : [item]
            }
        } onRemove: {
            shelf.remove([item])
        }
        .contextMenu {
            Button("Aç") { open(item) }
            Button("Kopyala") { shelf.copy(item) }
            if !item.isLink {
                Button("Hızlı Bak") { preview(item) }
                Button("Finder'da Göster") {
                    vm.collapseNow()
                    shelf.revealInFinder(item)
                }
            }
            Button("AirDrop ile Gönder") {
                vm.collapseNow()
                shelf.airDrop([item])
            }
            Divider()
            Button("Raftan Çıkar") { shelf.remove([item]) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.fileName)
        .accessibilityAddTraits(selection.contains(item.id) ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open(item) }
        .accessibilityAction(named: "Raftan çıkar") { shelf.remove([item]) }
    }

    private func select(_ item: ShelfItem, _ modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) || modifiers.contains(.shift) {
            if selection.remove(item.id) == nil { selection.insert(item.id) }
        } else {
            selection = selection == [item.id] ? [] : [item.id]
        }
    }

    private func add() {
        // Dosya penceresi panelin altında kalmasın; eklenenler sonra kısaca gösterilir.
        vm.collapseNow()
        if shelf.addViaOpenPanel() { vm.preview(tab: .shelf, for: 2.5) }
    }

    private func open(_ item: ShelfItem) {
        vm.collapseNow()
        shelf.open(item)
    }

    private func preview(_ item: ShelfItem) {
        guard let url = shelf.resolve(item) else { return }
        vm.collapseNow()
        QuickLook.shared.show([url])
    }

    private func dragArea(
        onClick: @escaping (NSEvent.ModifierFlags) -> Void = { _ in }, onDoubleClick: @escaping () -> Void = {},
        items: @escaping () -> [ShelfItem]
    ) -> some View {
        let shelf = shelf, vm = vm, keeps = prefs.shelfKeepsAfterDrag
        var carried: [ShelfItem] = []
        return DragArea(
            items: {
                carried = items().filter { shelf.resolve($0) != nil }
                return carried.compactMap { shelf.resolve($0) as NSURL? }
            },
            // Rafta kalacak bir kopyayı Finder taşırsa kayıt boşa düşer.
            allowsMove: !keeps,
            onClick: onClick, onDoubleClick: onDoubleClick,
            vm: vm,
            onEnd: { accepted in if accepted, !keeps { shelf.remove(carried, keepsFiles: true) } }
        )
    }
}

private struct ShelfTile<Drag: View>: View {
    let item: ShelfItem
    let isSelected: Bool
    let isFresh: Bool
    @ViewBuilder let drag: () -> Drag
    let onRemove: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        VStack(spacing: 6) {
            FileThumbnail(item: item, size: 56)
            Text(item.fileName)
                .font(Theme.Text.label)
                .foregroundStyle(Theme.Ink.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .top)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected || isFresh ? Theme.Surface.pressed : Theme.Surface.raised)
                .opacity(isSelected || isFresh || isHovering ? 1 : 0)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.Ink.primary, lineWidth: isSelected ? 1.5 : 0)
        )
        .overlay { drag() }
        .overlay(alignment: .topTrailing) {
            if isHovering {
                IconButton(symbol: "xmark", label: "Raftan çıkar", size: 9, target: 22, ink: Theme.Ink.primary, isOn: true, action: onRemove)
                    .padding(3)
                    .transition(.opacity)
            }
        }
        .islandHover { isHovering = $0 }
        .animation(Motion.quick, value: isHovering)
        .animation(Motion.standard, value: isFresh)
    }
}

/// Boş ekranların ardındaki büyük, kırpılmış logo. Marka rengi değil, zemin tonudur:
/// okunur ama göz almaz.
struct Watermark: View {
    var body: some View {
        GeometryReader { geometry in
            LogoShape()
                .logoFill(Theme.Surface.well)
                .frame(width: 270, height: 460)
                .rotationEffect(.degrees(-10))
                .position(x: geometry.size.width - 96, y: geometry.size.height - 18)
        }
        .padding(.horizontal, -Theme.Space.l)
        .padding(.bottom, -Theme.Space.l)
        .accessibilityHidden(true)
    }
}
