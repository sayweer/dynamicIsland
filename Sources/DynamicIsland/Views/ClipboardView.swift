import SwiftUI

/// Pano'nun arama ve klavye durumu. Görünümden ayrıdır, çünkü tuşları pencere denetçisi
/// dinler: panel etkin uygulamaya ait olmadığı için SwiftUI odak zinciri güvenilir değil.
@MainActor
final class ClipboardPicker: ObservableObject {
    static let columns = 3

    @Published var query = "" { didSet { selectedID = results.first?.id } }
    @Published private(set) var selectedID: UUID?
    @Published private(set) var copiedID: UUID?
    @Published private(set) var failedID: UUID?

    private let clipboard: ClipboardManager
    private let vm: NotchViewModel

    init(clipboard: ClipboardManager, vm: NotchViewModel) {
        self.clipboard = clipboard
        self.vm = vm
    }

    /// Sabitlenenler önde, gerisi en yeniden eskiye.
    var results: [ClipboardItem] {
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? clipboard.items
            : clipboard.items.filter { ClipContent.matches($0.searchText, query: query) }
        return found.filter(\.isPinned) + found.filter { !$0.isPinned }
    }

    func appear() { selectedID = vm.openReason == .keyboard ? results.first?.id : nil }

    func disappear() {
        query = ""
        selectedID = nil
        clipboard.settleOrder()
    }

    /// Kopyalar. Klavyeyle gelindiyse ada kapanır ve odak kullanıcının belgesine döner;
    /// geriye yalnız ⌘V kalır.
    func pick(_ item: ClipboardItem, plain: Bool = false) {
        guard clipboard.copy(item, plain: plain) else {
            flash(\.failedID, item.id)
            return
        }
        Preferences.shared.performHaptic(.levelChange)
        flash(\.copiedID, item.id)
        guard vm.openReason == .keyboard || !query.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [vm] in vm.collapseNow() }
    }

    private func flash(_ path: ReferenceWritableKeyPath<ClipboardPicker, UUID?>, _ id: UUID) {
        self[keyPath: path] = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?[keyPath: path] == id { self?[keyPath: path] = nil }
        }
    }

    /// Oklar gezer, ↩ kopyalar, ⇧↩ düz metin, ⌘P sabitler, ⌘⌫ siler, ⌘1-9 doğrudan seçer.
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let list = results
        if flags == .command {
            if let number = Int(event.charactersIgnoringModifiers ?? ""), list.indices.contains(number - 1) {
                pick(list[number - 1])
                return true
            }
            guard let item = list.first(where: { $0.id == selectedID }) else { return false }
            if event.charactersIgnoringModifiers == "p" {
                clipboard.togglePin(item)
                return true
            }
            if event.keyCode == 51 {
                move(by: 1)
                clipboard.remove(item)
                return true
            }
            return false
        }
        switch event.keyCode {
        case 36, 76:
            guard flags.subtracting(.shift).isEmpty, let item = list.first(where: { $0.id == selectedID }) else { return false }
            pick(item, plain: flags == .shift)
        case 125 where flags.isEmpty: move(by: Self.columns)
        case 126 where flags.isEmpty: move(by: -Self.columns)
        // Yazı varken sağ/sol ok imleci taşır.
        case 124 where flags.isEmpty && query.isEmpty: move(by: 1)
        case 123 where flags.isEmpty && query.isEmpty: move(by: -1)
        default: return false
        }
        return true
    }

    private func move(by offset: Int) {
        let list = results
        guard !list.isEmpty else { return }
        guard let index = list.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = list[0].id
            return
        }
        selectedID = list[min(max(index + offset, 0), list.count - 1)].id
    }
}

struct ClipboardView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var clipboard: ClipboardManager
    @EnvironmentObject private var picker: ClipboardPicker
    @FocusState private var isSearching: Bool

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: ClipboardPicker.columns)

    var body: some View {
        VStack(spacing: 10) {
            toolbar.frame(height: 30)
            if clipboard.isDenied {
                EmptyState(
                    mood: .sleepy, title: "Pano erişimi kapalı",
                    detail: "Gizlilik ve Güvenlik ayarlarından izin verince kopyaladıklarınız burada birikir.",
                    actionTitle: "Sistem Ayarları'nı aç"
                ) { SystemSettingsPane.pasteboard.open() }
            } else if clipboard.items.isEmpty {
                EmptyState(
                    mood: clipboard.isPaused ? .sleepy : .calm,
                    title: clipboard.isPaused ? "Kayıt duraklatıldı" : "Henüz bir şey kopyalanmadı",
                    detail: "Kopyaladığınız metin, bağlantı, dosya ve görseller burada birikir. Parola yöneticilerinden gelenler hiç kaydedilmez."
                )
                .background { Watermark() }
            } else if picker.results.isEmpty {
                EmptyState(mood: .sleepy, title: "Sonuç yok", detail: "“\(picker.query)” geçen bir kayıt bulunamadı.")
            } else {
                grid
            }
        }
        .onAppear {
            picker.appear()
            if vm.openReason == .keyboard { isSearching = true }
        }
        .onDisappear { picker.disappear() }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.tertiary)
                TextField("Ara", text: $picker.query, prompt: Text("Panoda ara").foregroundColor(Theme.Ink.tertiary))
                    .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                    .focused($isSearching)
                if !picker.query.isEmpty {
                    IconButton(symbol: "xmark.circle.fill", label: "Aramayı temizle", size: 11, target: 20) { picker.query = "" }
                }
            }
            .padding(.leading, 10).padding(.trailing, 5)
            .frame(width: 260, height: 30)
            .well(in: Capsule(style: .circular))
            Spacer()
            if clipboard.isPaused {
                Button(pausedTitle) { clipboard.resumeRecording() }.buttonStyle(.secondaryCapsule)
            } else {
                Menu {
                    Button("15 dakika") { clipboard.pause(for: 15 * 60) }
                    Button("1 saat") { clipboard.pause(for: 3600) }
                    Button("Ben açana kadar") { clipboard.pause(for: nil) }
                } label: {
                    Text("Kaydı duraklat")
                }
                .menuStyle(.button)
                .buttonStyle(.secondaryCapsule)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            IconButton(symbol: "trash", label: "Panoyu temizle") { clipboard.clear() }
                .disabled(clipboard.items.allSatisfy(\.isPinned))
        }
    }

    private var pausedTitle: String {
        guard let until = clipboard.pausedUntil, until != .distantFuture else { return "Kayıt kapalı · Sürdür" }
        return "\(Format.time(until)) saatine dek kapalı · Sürdür"
    }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(picker.results) { item in
                        ClipTile(item: item).id(item.id).transition(.opacity)
                    }
                }
                .padding(.bottom, 8)
                .animation(Motion.standard, value: picker.results.map(\.id))
            }
            .onChange(of: picker.selectedID) { id in
                guard let id else { return }
                withAnimation(Motion.quick) { scroll.scrollTo(id) }
            }
        }
    }
}

private struct ClipTile: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var clipboard: ClipboardManager
    @EnvironmentObject private var shelf: ShelfManager
    @EnvironmentObject private var picker: ClipboardPicker
    let item: ClipboardItem
    @ViewState private var isHovering = false
    @ViewState private var image: NSImage?

    private var isSelected: Bool { picker.selectedID == item.id }

    var body: some View {
        Button { picker.pick(item) } label: { surface }
            .buttonStyle(PressStyle())
            // Odak ya da izin gerektirmeyen yapıştırma: karoyu belgenin içine sürükle.
            .overlay { DragArea(items: { dragged }, allowsMove: false, onClick: { _ in picker.pick(item) }, vm: vm) }
            .overlay(alignment: .topTrailing) { tools }
            .islandHover { isHovering = $0 }
            .animation(Motion.quick, value: isHovering)
            .contextMenu { menu }
            .task(id: item.value) { await loadImage() }
            .accessibilityLabel("\(item.kind.title): \(String(item.title.prefix(120)))")
            .accessibilityHint("Yeniden kopyalar")
            .accessibilityAction(named: item.isPinned ? "Sabitlemeyi kaldır" : "Sabitle") { clipboard.togglePin(item) }
            .accessibilityAction(named: "Sil") { clipboard.remove(item) }
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: 0) {
            if item.kind != .image || image == nil { summary }
            Spacer(minLength: 2)
            footer
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 88)
        .background {
            if item.kind == .image, let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom) }
            }
        }
        .background(isHovering || isSelected ? Theme.Surface.pressed : Theme.Surface.raised)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.Ink.primary, lineWidth: isSelected ? 2 : 0)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var summary: some View {
        switch item.kind {
        case .file:
            HStack(spacing: 8) {
                if let image { Image(nsImage: image).resizable().scaledToFit().frame(width: 30, height: 30) }
                Text(item.title).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(2).truncationMode(.middle)
            }
        case .link:
            let url = URL(string: item.value)
            VStack(alignment: .leading, spacing: 1) {
                Text((url?.host ?? item.value).replacingOccurrences(of: "www.", with: ""))
                    .font(Theme.Text.bodyStrong).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                Text(url.map { $0.path + ($0.query.map { "?\($0)" } ?? "") } ?? "")
                    .font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary).lineLimit(1).truncationMode(.middle)
            }
        case .text, .image:
            Text(String(item.title.prefix(400))).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                .lineLimit(3).multilineTextAlignment(.leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if picker.copiedID == item.id {
                Image(systemName: "checkmark")
                Text("Kopyalandı")
            } else if picker.failedID == item.id {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("Kaynağı artık yok")
            } else {
                if item.isPinned { Image(systemName: "pin.fill") }
                Text([item.kind == .image ? item.dimensions ?? "Görsel" : nil, Format.ago(item.date), item.source.flatMap(AppNames.name)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .lineLimit(1)
            }
        }
        .font(Theme.Text.label)
        .foregroundStyle(
            picker.failedID == item.id ? Theme.attention
                : picker.copiedID == item.id || item.kind == .image && image != nil ? Theme.Ink.primary : Theme.Ink.tertiary
        )
    }

    @ViewBuilder
    private var tools: some View {
        if isHovering || isSelected {
            HStack(spacing: 2) {
                IconButton(
                    symbol: item.isPinned ? "pin.slash.fill" : "pin.fill", label: item.isPinned ? "Sabitlemeyi kaldır" : "Sabitle",
                    size: 10, target: 24, ink: Theme.Ink.primary, isOn: true
                ) { clipboard.togglePin(item) }
                IconButton(symbol: "xmark", label: "Sil", size: 10, target: 24, ink: Theme.Ink.primary, isOn: true) { clipboard.remove(item) }
            }
            .padding(5)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Kopyala") { picker.pick(item) }
        if item.rtf != nil || item.html != nil {
            Button("Düz Metin Olarak Kopyala") { picker.pick(item, plain: true) }
        }
        switch item.kind {
        case .link:
            Button("Aç") { leave { URL(string: item.value).map { _ = NSWorkspace.shared.open($0) } } }
        case .file, .image:
            let urls = item.kind == .file ? item.filePaths.map { URL(fileURLWithPath: $0) } : [URL(fileURLWithPath: item.value)]
            Button("Hızlı Bak") { leave { QuickLook.shared.show(urls) } }
            if item.kind == .file {
                Button("Finder'da Göster") { leave { NSWorkspace.shared.activateFileViewerSelecting(urls) } }
            }
            Button("Rafa Koy") {
                // Görselin aslı pano geçmişinde silinebilir; rafa kopyası konur.
                if item.kind == .image, let data = try? Data(contentsOf: urls[0]) {
                    shelf.add(imageData: data, name: nil, type: .png)
                } else {
                    urls.forEach { shelf.add(fileURL: $0) }
                }
            }
        case .text:
            EmptyView()
        }
        Button(item.isPinned ? "Sabitlemeyi Kaldır" : "Sabitle") { clipboard.togglePin(item) }
        Divider()
        Button("Sil") { clipboard.remove(item) }
        if let source = item.source, let name = AppNames.name(source) {
            Button("\(name) Uygulamasını Kaydetme") { clipboard.exclude(source: source) }
        }
    }

    private func leave(_ action: @escaping () -> Void) {
        vm.collapseNow()
        action()
    }

    private var dragged: [NSPasteboardWriting] {
        switch item.kind {
        case .file: return item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
        case .image: return [URL(fileURLWithPath: item.value) as NSURL]
        case .link: return URL(string: item.value).map { [$0 as NSURL] } ?? []
        case .text: return [item.value as NSString]
        }
    }

    private func loadImage() async {
        guard item.kind == .image || item.kind == .file else { return }
        image = await Thumbnails.image(for: URL(fileURLWithPath: item.value), side: item.kind == .image ? 220 : 30)
    }
}

private extension ClipboardItem.Kind {
    var title: String {
        switch self {
        case .text: return "Metin"
        case .link: return "Bağlantı"
        case .file: return "Dosya"
        case .image: return "Görsel"
        }
    }
}
