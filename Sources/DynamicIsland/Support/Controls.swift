import AppKit
import Combine
import SwiftUI

// MARK: - Hover

/// İmleç görünümün üzerinde mi? SwiftUI `.onHover` ve ipuçları, başka uygulama öndeyken bu
/// panele olay teslim etmiyor; konum, adayı da açan tek mouseMoved kaynağından okunur.
/// Yalnız görünüm değiştirir, adayı asla açıp kapatmaz.
private struct HoverReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> HoverView { HoverView() }
    func updateNSView(_ view: HoverView, context: Context) { view.onChange = onChange }

    final class HoverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var token: PointerFeed.Token?
        private var isInside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            token = window == nil ? nil : PointerFeed.shared.subscribe { [weak self] in self?.check($0) }
        }

        private func check(_ point: CGPoint) {
            guard let window else { return }
            // `visibleRect`: kaydırılıp görünmeyen satır, imleç altından geçse de sayılmaz.
            let inside = visibleRect.contains(convert(window.convertPoint(fromScreen: point), from: nil))
            guard inside != isInside else { return }
            isInside = inside
            onChange?(inside)
        }
    }
}

extension View {
    func islandHover(_ onChange: @escaping (Bool) -> Void) -> some View {
        background(HoverReader(onChange: onChange))
    }
}

// MARK: - Düğmeler

/// Basınca küçülür. Düzeni etkilemez, her içeriğe uygulanabilir.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// Yalnız simge taşıyan düğme. Hedef en az 28 pt; adı ekran okuyucuya ve ipucuna gider.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 12
    var target: CGFloat = 28
    var ink = Theme.Ink.secondary
    var isOn = false
    let action: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isHovering || isOn ? Theme.Ink.primary : ink)
                .frame(width: target, height: target)
                .background(Circle().fill(Theme.Surface.raised).opacity(isHovering || isOn ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .islandHover { isHovering = $0 }
        .animation(Motion.quick, value: isHovering)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Metin düğmesi. Ekranda en fazla bir `primary` bulunur.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        Surface(kind: kind, configuration: configuration)
    }

    private struct Surface: View {
        let kind: Kind
        let configuration: Configuration
        @ViewState private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(kind == .primary ? Color.black : Theme.Ink.primary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.96 : 1)
                .islandHover { isHovering = $0 }
                .animation(Motion.quick, value: isHovering)
                .animation(Motion.quick, value: configuration.isPressed)
        }

        private var fill: Color {
            switch kind {
            case .primary: return isHovering ? .white : Theme.Ink.primary
            case .secondary: return isHovering ? Theme.Surface.pressed : Theme.Surface.raised
            }
        }
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static var primaryCapsule: CapsuleButtonStyle { CapsuleButtonStyle(kind: .primary) }
    static var secondaryCapsule: CapsuleButtonStyle { CapsuleButtonStyle(kind: .secondary) }
}

/// Adıyla görünen seçenekler; seçili olanın zemini diğerine kayar.
struct ChipPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Chip(title: title(option), isSelected: option == selection, namespace: namespace) {
                    withAnimation(Motion.standard) { selection = option }
                }
            }
        }
    }
}

struct Chip: View {
    let title: String
    let isSelected: Bool
    let namespace: Namespace.ID
    var padding: CGFloat = 10
    let action: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isSelected || isHovering ? Theme.Ink.primary : Theme.Ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, padding)
                .frame(height: 24)
                .background {
                    if isSelected {
                        Capsule().fill(Theme.Surface.raised).matchedGeometryEffect(id: "selection", in: namespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .islandHover { isHovering = $0 }
        .animation(Motion.quick, value: isHovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Göstergeler

/// Yuvarlak uçlu ilerleme çubuğu; "çalışıyor" demenin tek rengi vurgu rengidir.
struct ProgressTrack: View {
    let fraction: Double
    var tint: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Surface.pressed)
                Capsule().fill(tint)
                    .frame(width: max(geometry.size.width * min(max(fraction, 0), 1), fraction > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Text.label)
            .foregroundStyle(Theme.Ink.tertiary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Boş ya da izin bekleyen ekran: karakter, ne olduğu, sonraki adım.
struct EmptyState: View {
    var mood: MascotMood = .calm
    let title: String
    let detail: String
    var actionTitle: String?
    var action: (() -> Void)?
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(spacing: 10) {
            MascotView(mood: mood, tint: prefs.accentColor, followsPointer: true)
                .frame(width: 46, height: 72)
            VStack(spacing: 3) {
                Text(title).font(Theme.Text.bodyStrong).foregroundStyle(Theme.Ink.primary)
                Text(detail).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 340)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.primaryCapsule)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Geri alma

extension Array where Element: Identifiable {
    /// Geri alınan öğeyi eski yerine koyar; arada eklenen ya da düzenlenenlere dokunmaz.
    mutating func restore(_ element: Element, at index: Int) {
        guard !contains(where: { $0.id == element.id }) else { return }
        insert(element, at: Swift.min(index, count))
    }
}

/// Silme önce yapılır, sonra geri alma önerilir. "Emin misiniz?" sormak hem yavaşlatıyor
/// hem de okunmadan geçiliyordu.
@MainActor
final class UndoCenter: ObservableObject {
    struct Offer: Identifiable {
        let id = UUID()
        let message: String
        fileprivate let undo: () -> Void
        fileprivate let commit: () -> Void
    }

    static let shared = UndoCenter()
    private static let window: TimeInterval = 6

    @Published private(set) var offer: Offer?
    private var expiry: DispatchWorkItem?

    /// `commit` yalnız geri alma süresi dolunca çalışır; diskteki dosyalar o ana dek durur.
    func offer(_ message: String, undo: @escaping () -> Void, commit: @escaping () -> Void = {}) {
        settle()
        let new = Offer(message: message, undo: undo, commit: commit)
        withAnimation(Motion.standard) { offer = new }
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.window, execute: work)
    }

    func undo() {
        expiry?.cancel()
        let current = offer
        withAnimation(Motion.standard) {
            offer = nil
            current?.undo()
        }
    }

    /// Bekleyen silmeyi kesinleştirir. Çıkışta da çağrılır.
    func settle() {
        expiry?.cancel()
        guard let current = offer else { return }
        withAnimation(Motion.standard) { offer = nil }
        current.commit()
    }
}

struct UndoBar: View {
    @ObservedObject private var center = UndoCenter.shared

    var body: some View {
        if let offer = center.offer {
            HStack(spacing: 10) {
                Text(offer.message).font(Theme.Text.label).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                Button("Geri Al") { center.undo() }
                    .buttonStyle(PressStyle())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.Ink.primary)
                    .underline()
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Theme.Surface.pressed))
            .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 1))
            .padding(.bottom, 10)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .id(offer.id)
        }
    }
}
