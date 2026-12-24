import AppKit
import os

/// Sistem genelindeki "şu an çalan" bilgisi: Spotify, Apple Music, Chrome/Safari
/// sekmeleri ve web uygulamaları, podcast oynatıcıları… Hiçbir izin istemez ve yoklama
/// yapmaz; `libNowPlayingBridge.dylib`'i Apple imzalı `/usr/bin/perl`'e yükletip
/// boruları dinler. Neden böyle olduğu NowPlayingBridge.m'de anlatılıyor.
@MainActor
final class SystemPlayer: PlayerSource {
    var onTrack: ((NowPlaying?, String) -> Void)?
    var onArtwork: ((Artwork) -> Void)?
    /// Köprü bu makinede çalışmıyor (kitaplık yok, işlev kaldırılmış, sürekli çöküyor).
    var onUnavailable: (() -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private var failures = 0
    private var startedAt = Date.distantPast
    private var stopped = true
    private static let log = Logger(subsystem: "com.opensource.DynamicIsland", category: "NowPlaying")

    /// Uygulama paketinde Frameworks'te, `swift run` ile çalıştırıldığında ikilinin yanında durur.
    static var libraryURL: URL? {
        let name = "libNowPlayingBridge.dylib"
        return [Bundle.main.privateFrameworksURL, Bundle.main.executableURL?.deletingLastPathComponent()]
            .compactMap { $0?.appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static let loader = """
    use strict; use DynaLoader;
    my $library = DynaLoader::dl_load_file($ARGV[0], 0) or exit 71;
    my $symbol = DynaLoader::dl_find_symbol($library, "nowplaying_bridge_main") or exit 72;
    my $run = DynaLoader::dl_install_xsub("main::run", $symbol); &$run();
    """

    func start() {
        stopped = false
        failures = 0
        launch()
    }

    func stop() {
        stopped = true
        // Boru kapanınca köprü kendi kendine çıkar.
        try? input?.close()
        input = nil
        process = nil
    }

    private func launch() {
        guard !stopped else { return }
        let perl = URL(fileURLWithPath: "/usr/bin/perl")
        guard let library = Self.libraryURL, FileManager.default.isExecutableFile(atPath: perl.path) else {
            Self.log.error("Köprü kitaplığı ya da perl bulunamadı")
            onUnavailable?()
            return
        }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = perl
        process.arguments = ["-e", Self.loader, library.path]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // Köprü çökmüşken yazmak SIGPIPE ile uygulamayı da öldürürdü.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let decoder = LineDecoder { [weak self, weak process] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Eski sürecin borusunda kalmış satırlar yeni durumu ezmesin.
                    guard let self, let process, self.process === process else { return }
                    self.deliver(message)
                }
            }
        }
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { decoder.append(data) }
        }
        process.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.process === ended else { return }
                    self.handleExit(status: status)
                }
            }
        }
        do {
            try process.run()
            self.process = process
            input = stdin.fileHandleForWriting
            startedAt = Date()
        } catch {
            Self.log.error("Köprü başlatılamadı: \(error.localizedDescription, privacy: .public)")
            onUnavailable?()
        }
    }

    private func handleExit(status: Int32) {
        process = nil
        input = nil
        guard !stopped else { return }
        onTrack?(nil, "")
        // 70–72 kalıcı engeldir (işlev ya da kitaplık yok); yeniden denemek anlamsız.
        if (70...72).contains(status) {
            onUnavailable?()
            return
        }
        failures = Date().timeIntervalSince(startedAt) > 60 ? 1 : failures + 1
        guard failures <= 4 else {
            Self.log.error("Köprü üst üste çöktü, yedek yola geçiliyor")
            onUnavailable?()
            return
        }
        let delay = pow(3, Double(failures - 1))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch() }
    }

    private func deliver(_ message: BridgeMessage) {
        switch message {
        case .idle: onTrack?(nil, "")
        case .track(let track, let artworkID): onTrack?(track, artworkID)
        case .artwork(let artwork): onArtwork?(artwork)
        }
    }

    func send(_ command: PlayerCommand) {
        let line: String
        switch command {
        case .toggle: line = "toggle"
        case .next: line = "next"
        case .previous: line = "previous"
        case .seek(let seconds, _): line = String(format: "seek %.2f", locale: Locale(identifier: "en_US_POSIX"), seconds)
        }
        do {
            try input?.write(contentsOf: Data("\(line)\n".utf8))
        } catch {
            Self.log.error("Komut köprüye yazılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }
}

enum BridgeMessage {
    case idle
    case track(NowPlaying, artworkID: String)
    case artwork(Artwork)

    private struct Wire: Decodable {
        let type: String
        var title: String?, artist: String?, album: String?
        var duration: Double?, elapsed: Double?, rate: Double?, timestamp: Double?
        var playing: Bool?
        var bundle: String?, parent: String?, app: String?
        var artwork: String?
        var id: String?, data: String?
    }

    init?(line: Data) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: line) else { return nil }
        switch wire.type {
        case "idle":
            self = .idle
        case "artwork":
            guard let id = wire.id, let text = wire.data, let data = Data(base64Encoded: text),
                  let artwork = Artwork(id: id, data: data) else { return nil }
            self = .artwork(artwork)
        case "track":
            // Safari gibi oynatıcılar yardımcı süreç adına bildirir; kullanıcının tanıdığı
            // uygulama üst süreçtir.
            let bundle = [wire.parent, wire.bundle].compactMap { $0 }.first { !$0.isEmpty }
            let stamp = wire.timestamp ?? 0
            self = .track(
                NowPlaying(
                    title: wire.title ?? "",
                    artist: wire.artist ?? "",
                    album: wire.album ?? "",
                    isPlaying: wire.playing ?? false,
                    duration: max(wire.duration ?? 0, 0),
                    elapsed: max(wire.elapsed ?? 0, 0),
                    capturedAt: stamp > 0 ? Date(timeIntervalSince1970: stamp) : Date(),
                    rate: wire.rate ?? 1,
                    appName: Self.appName(display: wire.app, bundle: bundle),
                    bundleID: bundle
                ),
                artworkID: wire.artwork ?? ""
            )
        default:
            return nil
        }
    }

    private static func appName(display: String?, bundle: String?) -> String {
        if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return display.flatMap { $0.isEmpty ? nil : $0 } ?? "Oynatıcı"
    }
}

/// Boru okumaları satır sınırına denk gelmez; parçaları biriktirip satır satır çözer.
/// Yalnız FileHandle'ın seri okuma kuyruğundan çağrılır.
private final class LineDecoder: @unchecked Sendable {
    private var buffer = Data()
    private let onMessage: (BridgeMessage) -> Void

    init(onMessage: @escaping (BridgeMessage) -> Void) { self.onMessage = onMessage }

    func append(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            if let message = BridgeMessage(line: Data(line)) { onMessage(message) }
            buffer = Data(buffer[buffer.index(after: newline)...])
        }
    }
}
