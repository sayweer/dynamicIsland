import AppKit
import Carbon.HIToolbox
import Combine

/// Sistem genelinde kısayol. Carbon'un `RegisterEventHotKey`'i Erişilebilirlik izni
/// istemeyen tek yoldur; global klavye monitörü o izni gerektirir.
struct KeyCombo: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let island = KeyCombo(keyCode: UInt32(kVK_ANSI_I), modifiers: UInt32(controlKey | optionKey))
    static let clipboard = KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    static let escape = KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0)

    /// Tek başına bir harf kısayol olamaz: kullanıcı o harfi bir daha yazamazdı.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var carbon = 0
        if flags.contains(.command) { carbon |= cmdKey }
        if flags.contains(.option) { carbon |= optionKey }
        if flags.contains(.control) { carbon |= controlKey }
        if flags.contains(.shift) { carbon |= shiftKey }
        guard carbon & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(carbon))
    }

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// "⌃⌥N": tuşun adı kullanıcının klavye düzenine göre okunur.
    var label: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + keyName
    }

    /// Durum menüsünde kısayolun yanında görünmesi için.
    var menuKey: String { keyName.count == 1 ? keyName.lowercased() : "" }
    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    private var keyName: String {
        let special: [Int: String] = [
            kVK_Space: "Boşluk", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        ]
        if let name = special[Int(keyCode)] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var characters = [UniChar](repeating: 0, count: 4), length = 0, deadKeys: UInt32 = 0
        let status = data.withUnsafeBytes { buffer in
            UCKeyTranslate(
                buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode),
                UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var actions: [UInt32: () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?

    /// Kaydı başka bir uygulama tutuyorsa `nil` döner; arayüz bunu kullanıcıya söyler.
    @discardableResult
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, EventHotKeyID(signature: 0x4441_4441, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else { return nil }
        references[id] = reference
        actions[id] = action
        return id
    }

    func unregister(_ id: UInt32?) {
        guard let id, let reference = references.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(reference)
        actions[id] = nil
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            let pressed = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeyCenter.shared.actions[pressed]?() } }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

/// Kullanıcının değiştirebildiği genel kısayollar.
@MainActor
final class ShortcutCenter: ObservableObject {
    enum Name: Hashable { case island, clipboard }

    static let shared = ShortcutCenter()
    /// Başka bir uygulamanın tuttuğu, bu yüzden çalışmayan kısayollar.
    @Published private(set) var conflicts: Set<Name> = []
    private var registered: [Name: UInt32] = [:]

    func bind(_ name: Name, to combo: KeyCombo?, action: @escaping () -> Void) {
        HotKeyCenter.shared.unregister(registered.removeValue(forKey: name))
        guard let combo else {
            conflicts.remove(name)
            return
        }
        if let id = HotKeyCenter.shared.register(combo, action: action) {
            registered[name] = id
            conflicts.remove(name)
        } else {
            conflicts.insert(name)
        }
    }
}
