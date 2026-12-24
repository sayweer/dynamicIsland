import AppKit

/// Menü çubuğu uygulamalarının (accessory) görünen bir ana menüsü yoktur, ama AppKit
/// ⌘V, ⌘C, ⌘A ve ⌘Z gibi kısayolları ana menünün öğeleri üzerinden dağıtır. Menü hiç
/// kurulmazsa adadaki yazı alanları ve mini tarayıcı bu kısayolları yok sayar.
enum MainMenu {
    @MainActor
    static func install() {
        let main = NSMenu()
        main.addItem(submenu("Düzen", [
            item("Geri Al", Selector(("undo:")), "z"),
            item("Yinele", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Kes", #selector(NSText.cut(_:)), "x"),
            item("Kopyala", #selector(NSText.copy(_:)), "c"),
            item("Yapıştır", #selector(NSText.paste(_:)), "v"),
            item("Tümünü Seç", #selector(NSText.selectAll(_:)), "a"),
        ]))
        // ⌘Q bilerek yok: ada anahtar pencereyken basılırsa kullanıcının önündeki
        // uygulama yerine adayı kapatırdı. Çıkış menü çubuğu simgesinde.
        main.addItem(submenu("Pencere", [
            item("Kapat", #selector(NSWindow.performClose(_:)), "w"),
        ]))
        NSApp.mainMenu = main
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    /// Hedef boş bırakılır; eylem o an odakta olan yazı alanına gider.
    private static func item(
        _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
