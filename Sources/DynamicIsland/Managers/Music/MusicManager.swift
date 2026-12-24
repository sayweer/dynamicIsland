import AppKit
import Combine

/// Arayüzün tek müzik kaynağı. Bilgiyi önce sistem köprüsünden alır; köprü yoksa ya da
/// kör kalırsa AppleScript yoluna geçer. Komutlar iyimser uygulanır: düğme basıldığı an
/// tepki verir, oynatıcı uymazsa gerçek duruma geri dönülür.
@MainActor
final class MusicManager: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var artwork: Artwork?
    /// Yalnız yedek yolda oluşabilen izin engeli; arayüz çözümünü gösterir.
    @Published private(set) var issue: AppleScriptPlayer.Issue?

    /// Parça gerçekten değiştiğinde (duraklat/devam ya da sarma değil) haber verir.
    let trackChanged = PassthroughSubject<NowPlaying, Never>()

    private let system = SystemPlayer()
    private let fallback = AppleScriptPlayer()
    private var active: PlayerSource?
    private var cancellables: Set<AnyCancellable> = []

    /// Oynatıcının bildirdiği son durum; iyimser güncelleme tutmazsa buna dönülür.
    private var confirmed: NowPlaying?
    private var revert: DispatchWorkItem?
    private var clearArtwork: DispatchWorkItem?
    private let artworkCache = NSCache<NSString, ArtworkBox>()
    private final class ArtworkBox { let value: Artwork; init(_ value: Artwork) { self.value = value } }

    init() {
        artworkCache.countLimit = 24
        for source in [system, fallback] as [PlayerSource] {
            source.onTrack = { [weak self, weak source] track, artworkID in
                guard let self, let source, self.active === source else { return }
                self.receive(track, artworkID: artworkID)
            }
            source.onArtwork = { [weak self] artwork in self?.receive(artwork) }
        }
        system.onUnavailable = { [weak self] in self?.use(self?.fallback) }
        fallback.onIssue = { [weak self] in self?.issue = $0 }

        Preferences.shared.$musicCompatibilityMode
            .removeDuplicates()
            .sink { [weak self] compatible in
                guard let self else { return }
                self.use(compatible ? self.fallback : self.system)
            }
            .store(in: &cancellables)
        watchForBlindBridge()
    }

    private func use(_ source: PlayerSource?) {
        guard let source, active !== source else { return }
        active?.stop()
        active = source
        receive(nil, artworkID: "")
        source.start()
    }

    /// Gelecek bir macOS köprüye sessizce boş yanıt verebilir. Apple Music ve Spotify,
    /// çalmaya başladıklarını izinsiz dinlenebilen dağıtık bildirimlerle duyurur; onlar
    /// "çalıyorum" derken köprü hiçbir şey görmüyorsa köprü kördür.
    private func watchForBlindBridge() {
        let center = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            center.publisher(for: Notification.Name(name))
                .filter { $0.userInfo?["Player State"] as? String == "Playing" }
                .delay(for: .seconds(3), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, self.active === self.system, self.confirmed == nil else { return }
                    self.use(self.fallback)
                }
                .store(in: &cancellables)
        }
    }

    // MARK: - Kaynaktan gelenler

    private func receive(_ track: NowPlaying?, artworkID: String) {
        revert?.cancel()
        let changed = track.map { $0.trackKey != confirmed?.trackKey } ?? false
        confirmed = track
        if nowPlaying != track { nowPlaying = track }

        guard let track else {
            clearArtwork?.cancel()
            artwork = nil
            return
        }
        if let cached = artworkCache.object(forKey: artworkID as NSString)?.value {
            clearArtwork?.cancel()
            if artwork != cached { artwork = cached }
        } else if changed {
            // Yeni kapak çoğu zaman yarım saniye içinde gelir; araya boş kare sokmamak
            // için eskisi o kadar bekletilir.
            clearArtwork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.artwork = nil }
            clearArtwork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
        if changed, track.isPlaying { trackChanged.send(track) }
    }

    private func receive(_ artwork: Artwork) {
        artworkCache.setObject(ArtworkBox(artwork), forKey: artwork.id as NSString)
        guard confirmed != nil else { return }
        clearArtwork?.cancel()
        self.artwork = artwork
    }

    // MARK: - Komutlar

    func playPause() {
        guard let track = nowPlaying else { return }
        apply(track.toggled(), command: .toggle)
    }

    func nextTrack() { active?.send(.next) }
    func previousTrack() { active?.send(.previous) }

    func seek(toFraction fraction: Double) {
        guard let track = nowPlaying, track.canSeek else { return }
        let target = track.seeked(toFraction: fraction)
        apply(target, command: .seek(seconds: target.elapsed, fraction: min(max(fraction, 0), 1)))
    }

    private func apply(_ expected: NowPlaying, command: PlayerCommand) {
        nowPlaying = expected
        active?.send(command)
        revert?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.nowPlaying != self.confirmed else { return }
            self.nowPlaying = self.confirmed
        }
        revert = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    /// Çalan uygulamayı öne getirir.
    func openPlayer() {
        guard let bundle = nowPlaying?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
