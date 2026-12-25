import AppKit

/// Bir ekranın o an tam ekran bir uygulama gösterip göstermediği.
///
/// macOS bunu başka uygulamalar için açık bir API ile söylemez: arka plandaki uygulamada
/// `currentSystemPresentationOptions` hep boş kalır, pencere listesinde de çentikli ekrandaki
/// tam ekran pencere ekranı kaplatılmış pencereyle aynı görünür. Pencere sunucusunun ekran
/// başına tuttuğu alan türü ikisini ayırır ve izin istemez. Özel bir işlevdir; bir gün
/// bulunamazsa ada yalnızca tam ekranı fark etmez.
enum FullScreenSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let server: (connection: Connection, copySpaces: CopySpaces)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "SLSMainConnectionID"),
              let copySpaces = dlsym(library, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copySpaces, to: CopySpaces.self))
    }()

    static func isActive(on screen: NSScreen) -> Bool {
        guard let server, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let spaces = server.copySpaces(server.connection())?.takeRetainedValue() as? [[String: Any]] else { return false }
        return isActive(display: CFUUIDCreateString(nil, uuid) as String, in: spaces)
    }

    /// "Ekranların ayrı alanları var" kapalıysa tek kayıt gelir ve adı `Main` olur; o alan
    /// bütün ekranları kaplar.
    static func isActive(display: String, in spaces: [[String: Any]]) -> Bool {
        let entry = spaces.first { $0["Display Identifier"] as? String == display }
            ?? spaces.first { $0["Display Identifier"] as? String == "Main" }
        return (entry?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}
