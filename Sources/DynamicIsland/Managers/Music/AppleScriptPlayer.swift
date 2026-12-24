import AppKit
import CoreGraphics
import os

/// Yedek oynatıcı yolu: sistem köprüsü kullanılamadığında Apple Music, Spotify ve
/// tarayıcıdaki Spotify'ı Apple Events ile yoklar. Otomasyon izni istediği için yalnızca
/// köprü devre dışı kaldığında ya da kullanıcı uyumluluk kipini açtığında başlatılır.
/// Yalnız zaten çalışan uygulamalara seslenir; hiçbir uygulamayı başlatmaz.
@MainActor
final class AppleScriptPlayer: PlayerSource {
    enum Issue { case automationDenied, browserJavaScriptDisabled }

    var onTrack: ((NowPlaying?, String) -> Void)?
    var onArtwork: ((Artwork) -> Void)?
    var onIssue: ((Issue?) -> Void)?

    private enum Player { case appleMusic, spotify }

    private struct Reading {
        var track: NowPlaying
        var player: Player
        /// Tarayıcıdaki Spotify: AppleScript oynatma komutları uygulanmaz.
        var isWeb = false
    }

    private var current: Reading?
    private var timer: Timer?
    /// Reentrancy koruması: bir tur aralıktan uzun sürerse (ör. çok sekmeli Chrome
    /// taraması) kuyruğa yenisi eklenmez, Apple Events seli birikmez.
    private var pollInFlight = false
    private var lastArtworkKey = ""
    private let scriptQueue = DispatchQueue(label: "dynamicisland.music", qos: .utility)
    /// Web Spotify duraklatıldığında (sekme başlığı yalnız "Spotify" olur) son bilinen
    /// parçayı duraklatılmış göstermek için saklanır.
    private var lastWebTrack: NowPlaying?
    // Seek'ten önce başlamış turun bayat konumunu yok saymak için kuşak numarası:
    // yavaş turlar sabit bir zaman penceresini aşabildiğinden süreye güvenilmez.
    private var seekGeneration = 0
    private var lastSeek: (trackKey: String, position: Double, generation: Int)?
    nonisolated private static let log = Logger(subsystem: "com.opensource.DynamicIsland", category: "Music")

    /// Bir oynatıcı aktifken hızlı, hiç yokken yavaş yokla. Chrome/Safari açık
    /// ama Spotify sekmesi yokken AppleScript sekme taramasının maliyetini düşürür.
    private let activeInterval: TimeInterval = 1.5
    private let idleInterval: TimeInterval = 6.0
    private var pollInterval: TimeInterval = 1.5

    nonisolated private static let spotifyBundleID = "com.spotify.client"
    nonisolated private static let musicBundleID = "com.apple.Music"
    nonisolated private static let chromeBundleID = "com.google.Chrome"
    nonisolated private static let safariBundleID = "com.apple.Safari"

    func start() {
        guard timer == nil else { return }
        scheduleTimer(interval: activeInterval)
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        current = nil
        lastArtworkKey = ""
        lastWebTrack = nil
        onIssue?(nil)
    }

    deinit { timer?.invalidate() }

    private func scheduleTimer(interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pollInterval = interval
    }

    /// Yokla aralığını çalan-parça durumuna göre uyarlar (aktif → 1.5s, boşta → 6s).
    private func applyPollInterval(active: Bool) {
        let desired = active ? activeInterval : idleInterval
        guard timer != nil, desired != pollInterval else { return }
        scheduleTimer(interval: desired)
    }

    nonisolated private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func poll() {
        let spotifyRunning = Self.isRunning(Self.spotifyBundleID)
        let musicRunning = Self.isRunning(Self.musicBundleID)
        // Web/PWA Spotify: native Spotify yokken tarayıcıdaki sekmeyi tara.
        let chromeRunning = !spotifyRunning && Self.isRunning(Self.chromeBundleID)
        let safariRunning = !spotifyRunning && Self.isRunning(Self.safariBundleID)
        guard spotifyRunning || musicRunning || chromeRunning || safariRunning else {
            publish(nil, artworkURL: nil)
            onIssue?(nil)
            lastWebTrack = nil
            applyPollInterval(active: false)
            return
        }
        guard !pollInFlight else { return }
        pollInFlight = true

        let lastWeb = lastWebTrack
        let startGen = seekGeneration
        scriptQueue.async { [weak self] in
            Self.sawAutomationDenied = false
            var spotify: Reading?
            var music: Reading?
            var spotifyArtURL: String?

            if spotifyRunning {
                let result = Self.runScript(
                    """
                    tell application "Spotify"
                        if player state is stopped then return "stopped"
                        set t to current track
                        return (player state as string) & "|~|" & (name of t) & "|~|" & (artist of t) & "|~|" & ((duration of t) / 1000) & "|~|" & player position & "|~|" & (artwork url of t)
                    end tell
                    """
                )
                if let parts = Self.split(result), parts.count >= 6 {
                    spotify = Reading(track: Self.track(from: parts, app: "Spotify", bundle: Self.spotifyBundleID), player: .spotify)
                    spotifyArtURL = parts[5]
                }
            }
            if musicRunning {
                let result = Self.runScript(
                    """
                    tell application "Music"
                        if player state is stopped then return "stopped"
                        try
                            set t to current track
                            return (player state as string) & "|~|" & (name of t) & "|~|" & (artist of t) & "|~|" & (duration of t) & "|~|" & player position & "|~|" & ""
                        on error
                            return "stopped"
                        end try
                    end tell
                    """
                )
                if let parts = Self.split(result), parts.count >= 5 {
                    music = Reading(track: Self.track(from: parts, app: "Apple Music", bundle: Self.musicBundleID), player: .appleMusic)
                }
            }

            // Native Spotify yoksa tarayıcıdaki web Spotify'ı dene.
            var web: NowPlaying?
            var webJSMissing = false
            var sawWebTab = false   // bu poll'da bir Spotify sekmesi görüldü mü
            if spotify == nil, chromeRunning || safariRunning {
                switch Self.webSpotify(chrome: chromeRunning, safari: safariRunning) {
                case .playing(var w):
                    sawWebTab = true
                    // "Allow JavaScript from Apple Events" açıksa gerçek pozisyon/süre okunur;
                    // kapalıysa runBrowserJS nil döner → izin eksik olarak işaretle.
                    if let raw = Self.runBrowserJS(Self.playbackTimeJS),
                       let sep = raw.range(of: "|~|") {
                        w.elapsed = Self.parseTimecode(String(raw[raw.startIndex..<sep.lowerBound])) ?? 0
                        w.duration = Self.parseTimecode(String(raw[sep.upperBound...])) ?? 0
                    } else {
                        webJSMissing = true
                    }
                    web = w
                case .pausedTabPresent:
                    // Sekme açık ama duraklatılmış: son bilinen parçayı duraklatılmış göster.
                    sawWebTab = true
                    if var last = lastWeb {
                        last.isPlaying = false
                        web = last
                    }
                case .absent:
                    break
                }
            }

            // Prefer whichever player is actively playing; otherwise show any paused track.
            let candidates = [spotify, music, web.map { Reading(track: $0, player: .spotify, isWeb: true) }].compactMap { $0 }
            let chosen = candidates.first(where: { $0.track.isPlaying }) ?? candidates.first
            let webResult = web
            let sawWebTabResult = sawWebTab
            let denied = Self.sawAutomationDenied

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pollInFlight = false
                guard self.timer != nil else { return }
                var final = chosen
                // Bu tur seek'ten ÖNCE başladıysa raporladığı konum bayattır; hedefi kullan
                // ki ilerleme çubuğu geri zıplamasın.
                if let seek = self.lastSeek, var reading = final, !reading.isWeb,
                   reading.track.trackKey == seek.trackKey, startGen < seek.generation {
                    reading.track.elapsed = seek.position
                    final = reading
                }
                self.publish(final, artworkURL: spotifyArtURL)
                // Web parça hafızası: çalarken güncelle; Spotify sekmesi hiç görülmediyse
                // temizle (başka oynatıcı aktifken kapalı sekmenin hayaleti diriltilmesin).
                if let w = webResult, w.isPlaying {
                    self.lastWebTrack = w
                } else if !sawWebTabResult {
                    self.lastWebTrack = nil
                }
                self.onIssue?(
                    denied && final == nil ? .automationDenied
                        : (final?.isWeb == true && webJSMissing ? .browserJavaScriptDisabled : nil)
                )
                self.applyPollInterval(active: final != nil)
            }
        }
    }

    // MARK: - Web (tarayıcı) Spotify

    private enum WebSpotifyState {
        case playing(NowPlaying)   // "Şarkı • Sanatçı" başlığı → çalıyor
        case pausedTabPresent      // sekme açık ama başlık yalnız "Spotify" → duraklatılmış
        case absent                // hiç Spotify sekmesi yok
    }

    /// Chrome/Safari'de açık `open.spotify.com` sekmesinin başlığından durumu çıkarır.
    /// Web player başlığı çalarken "Şarkı • Sanatçı", duraklatınca yalnızca "Spotify"
    /// olur; boş başlık ise o tarayıcıda Spotify sekmesi yok demektir.
    nonisolated private static func webSpotify(chrome: Bool, safari: Bool) -> WebSpotifyState {
        var browsers: [(app: String, titleProperty: String)] = []
        if chrome { browsers.append(("Google Chrome", "title")) }
        if safari { browsers.append(("Safari", "name")) }
        var tabPresent = false
        for (app, titleProperty) in browsers {
            let script = """
            tell application "\(app)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (URL of t) contains "open.spotify.com" then return (\(titleProperty) of t)
                    end repeat
                end repeat
            end tell
            return ""
            """
            guard let title = runScript(script)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { continue }
            // Boş olmayan başlık → bu tarayıcıda bir Spotify sekmesi mevcut.
            tabPresent = true
            if let playing = parseSpotifyWebTitle(title) { return .playing(playing) }
        }
        return tabPresent ? .pausedTabPresent : .absent
    }

    nonisolated private static func parseSpotifyWebTitle(_ title: String) -> NowPlaying? {
        // Ayraç bullet (U+2022) etrafında boşluklu. Yoksa (yalnızca "Spotify") çalmıyor.
        let separator = " • "
        guard title.contains(separator) else { return nil }
        let parts = title.components(separatedBy: separator)
        let track = parts[0].trimmingCharacters(in: .whitespaces)
        let artist = parts.dropFirst().joined(separator: separator).trimmingCharacters(in: .whitespaces)
        guard !track.isEmpty else { return nil }
        return NowPlaying(title: track, artist: artist, isPlaying: true, duration: 0, elapsed: 0, appName: "Spotify")
    }

    /// AppleScript yanıtı: durum, ad, sanatçı, süre, konum.
    nonisolated private static func track(from parts: [String], app: String, bundle: String) -> NowPlaying {
        NowPlaying(
            title: parts[1], artist: parts[2], isPlaying: parts[0] == "playing",
            duration: seconds(parts[3]), elapsed: seconds(parts[4]), appName: app, bundleID: bundle
        )
    }

    /// AppleScript ondalık sayıyı sistem diline göre yazar: Türkçede "214,5".
    nonisolated private static func seconds(_ text: String) -> Double {
        Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private func publish(_ reading: Reading?, artworkURL: String?) {
        current = reading
        guard let reading else {
            lastArtworkKey = ""
            onTrack?(nil, "")
            return
        }
        // Tarayıcı sekmesinden kapak alınamaz; kimliği boş bırakmak eski kapağı düşürür.
        let key = reading.isWeb ? "" : reading.track.trackKey
        onTrack?(reading.track, key)
        guard !key.isEmpty, key != lastArtworkKey else { return }
        lastArtworkKey = key
        fetchArtwork(for: reading.player, key: key, url: artworkURL)
    }

    private func fetchArtwork(for player: Player, key: String, url: String?) {
        let deliver: @Sendable (Data?) -> Void = { [weak self] data in
            guard let data, let artwork = Artwork(id: key, data: data) else { return }
            Task { @MainActor in self?.onArtwork?(artwork) }
        }
        switch player {
        case .spotify:
            guard let url = url.flatMap(URL.init(string:)) else { return }
            URLSession.shared.dataTask(with: url) { data, _, _ in deliver(data) }.resume()
        case .appleMusic:
            scriptQueue.async {
                let descriptor = Self.runScriptDescriptor(
                    """
                    tell application "Music"
                        try
                            return data of artwork 1 of current track
                        on error
                            return ""
                        end try
                    end tell
                    """
                )
                deliver(descriptor?.data)
            }
        }
    }

    // MARK: - Controls

    private enum Playback {
        case playPause, next, previous

        var appleScriptCommand: String {
            switch self {
            case .playPause: return "playpause"
            case .next: return "next track"
            case .previous: return "previous track"
            }
        }
        /// Spotify web player'daki kontrol düğmesinin data-testid'si.
        var webTestID: String {
            switch self {
            case .playPause: return "control-button-playpause"
            case .next: return "control-button-skip-forward"
            case .previous: return "control-button-skip-back"
            }
        }
        /// NX_KEYTYPE_PLAY / NEXT / PREVIOUS — donanım medya tuşlarının ürettiği aynı sistem olayı.
        var mediaKey: Int32 {
            switch self {
            case .playPause: return 16
            case .next: return 17
            case .previous: return 18
            }
        }
    }

    func send(_ command: PlayerCommand) {
        switch command {
        case .toggle: control(.playPause)
        case .next: control(.next)
        case .previous: control(.previous)
        case .seek(let seconds, let fraction): seek(to: seconds, fraction: fraction)
        }
    }

    /// Native oynatıcıda gerçek saniyeye gider; web'de ilerleme çubuğunun o noktasına
    /// yapılmış bir tıklamayı taklit eder.
    private func seek(to seconds: Double, fraction: Double) {
        guard let reading = current else { return }
        if reading.isWeb {
            scriptQueue.async { _ = Self.runBrowserJS(Self.seekJS(fraction: fraction)) }
            return
        }
        let app = Self.scriptName(reading.player)
        scriptQueue.async {
            _ = Self.runScript("tell application \"\(app)\" to set player position to \(Int(seconds))")
        }
        seekGeneration += 1
        lastSeek = (reading.track.trackKey, seconds, seekGeneration)
    }

    nonisolated private static func scriptName(_ player: Player) -> String {
        player == .spotify ? "Spotify" : "Music"
    }

    private func control(_ playback: Playback) {
        guard let reading = current else { return }
        if reading.isWeb {
            scriptQueue.async { [weak self] in
                // Önce web player'ın kendi düğmesine tıklamayı dene (JS Apple Events'ten kapalıysa
                // nil döner); olmazsa donanım medya tuşunu simüle et — ikisi de aynı sonucu verir.
                if Self.runBrowserJS(Self.clickJS(testID: playback.webTestID)) == nil {
                    Self.postMediaKey(playback.mediaKey)
                }
                Task { @MainActor in self?.poll() }
            }
            return
        }
        let app = Self.scriptName(reading.player)
        scriptQueue.async { [weak self] in
            _ = Self.runScript("tell application \"\(app)\" to \(playback.appleScriptCommand)")
            Task { @MainActor in self?.poll() }
        }
    }

    /// Donanım medya tuşuyla aynı sistem olayını (NX_KEYTYPE_*) üretir; hangi uygulamanın
    /// bunu aldığını macOS kendi "now playing" sahibine göre belirler (fiziksel tuşla aynı davranış).
    nonisolated private static func postMediaKey(_ key: Int32) {
        for keyDown in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: keyDown ? 0xa00 : 0xb00)
            let data1 = (Int(key) << 16) | ((keyDown ? 0xa : 0xb) << 8)
            guard let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: Int16(8), data1: data1, data2: -1
            ), let cgEvent = event.cgEvent else { continue }
            cgEvent.post(tap: CGEventTapLocation.cghidEventTap)
        }
    }

    // MARK: - Web (tarayıcı) JavaScript köprüsü

    /// Chrome/Safari'de açık open.spotify.com sekmesinde JS çalıştırır. Bunun için tarayıcıda
    /// "View > Developer > Allow JavaScript from Apple Events" açık olmalı; kapalıysa (veya
    /// sekme yoksa) nil döner — çağıran taraf bunu "web JS kullanılamıyor" olarak ele alır.
    nonisolated private static func runBrowserJS(_ js: String) -> String? {
        let script = escapeForAppleScript(js)
        if isRunning(chromeBundleID),
           let result = runScript(chromeJSScript(script)), result != "no-tab" {
            return result
        }
        if isRunning(safariBundleID),
           let result = runScript(safariJSScript(script)), result != "no-tab" {
            return result
        }
        return nil
    }

    nonisolated private static func escapeForAppleScript(_ js: String) -> String {
        js.replacingOccurrences(of: "\"", with: "\\\"")
    }

    nonisolated private static func chromeJSScript(_ escapedJS: String) -> String {
        """
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    if (URL of t) contains "open.spotify.com" then
                        return execute t javascript "\(escapedJS)"
                    end if
                end repeat
            end repeat
        end tell
        return "no-tab"
        """
    }

    nonisolated private static func safariJSScript(_ escapedJS: String) -> String {
        """
        tell application "Safari"
            repeat with w in windows
                repeat with t in tabs of w
                    if (URL of t) contains "open.spotify.com" then
                        return do JavaScript "\(escapedJS)" in t
                    end if
                end repeat
            end repeat
        end tell
        return "no-tab"
        """
    }

    nonisolated private static func clickJS(testID: String) -> String {
        "(function(){var b=document.querySelector('[data-testid=\"\(testID)\"]');" +
        "if(b){b.click();return 'ok';}return 'missing';})()"
    }

    /// "pozisyon|~|süre" (ör. "1:23|~|3:45") döndürür.
    nonisolated private static var playbackTimeJS: String {
        "(function(){var p=document.querySelector('[data-testid=\"playback-position\"]');" +
        "var d=document.querySelector('[data-testid=\"playback-duration\"]');" +
        "return (p?p.textContent:'')+'|~|'+(d?d.textContent:'');})()"
    }

    /// İlerleme çubuğunun `fraction` (0...1) noktasında gerçek bir tıklamayı simüle eder —
    /// Spotify'ın ilerleme çubuğu native bir <input> değil, sürüklenebilir bir div olduğundan.
    nonisolated private static func seekJS(fraction: Double) -> String {
        "(function(){var bg=document.querySelector('[data-testid=\"progress-bar-background\"]');" +
        "if(!bg)return 'missing';var r=bg.getBoundingClientRect();" +
        "var x=r.left+r.width*\(fraction);var y=r.top+r.height/2;" +
        "var o={bubbles:true,cancelable:true,clientX:x,clientY:y,button:0};" +
        "bg.dispatchEvent(new PointerEvent('pointerdown',o));" +
        "bg.dispatchEvent(new MouseEvent('mousedown',o));" +
        "window.dispatchEvent(new PointerEvent('pointermove',o));" +
        "window.dispatchEvent(new MouseEvent('mousemove',o));" +
        "window.dispatchEvent(new PointerEvent('pointerup',o));" +
        "window.dispatchEvent(new MouseEvent('mouseup',o));" +
        "bg.dispatchEvent(new MouseEvent('click',o));return 'ok';})()"
    }

    /// "1:23" veya "1:02:03" biçimindeki metni saniyeye çevirir.
    nonisolated private static func parseTimecode(_ text: String) -> Double? {
        let rawParts = text.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
        let parts = rawParts.compactMap { Int($0) }
        guard !parts.isEmpty, parts.count == rawParts.count else { return nil }
        return parts.reversed().enumerated().reduce(0.0) { total, item in
            total + Double(item.element) * pow(60, Double(item.offset))
        }
    }

    // MARK: - AppleScript helpers

    nonisolated private static func split(_ result: String?) -> [String]? {
        guard let result, result != "stopped", !result.isEmpty else { return nil }
        return result.components(separatedBy: "|~|")
    }

    /// Bu poll turunda -1743 (otomasyon izni reddedildi) görüldü mü.
    /// Yalnızca seri `scriptQueue` üzerinde okunup yazılır — yarış yok.
    nonisolated(unsafe) private static var sawAutomationDenied = false

    nonisolated private static func runScript(_ source: String) -> String? {
        runScriptDescriptor(source)?.stringValue
    }

    nonisolated private static func runScriptDescriptor(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            // Hata numarası -1743 → otomasyon (Apple Events) izni verilmemiş.
            // Böylece "izin yok" ile "çalmıyor" ayırt edilebilir; sessizce yutulmuyor.
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
                sawAutomationDenied = true
            }
            log.error("AppleScript hatası: \(error, privacy: .public)")
            return nil
        }
        return descriptor
    }
}
