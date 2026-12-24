import AppKit
import QuartzCore
import SwiftUI

/// Karakterin o anki hâli. Durumlar anlam taşır, süs değildir: dokunaçlar müzikte
/// ekolayzır, zamanlayıcıda kalan süre göstergesi, sürüklemede uzanan kollardır.
struct MascotMood: Equatable {
    enum Eyes: Equatable { case open, narrow, wide, closed, smile }
    enum Tentacles: Equatable {
        case rest
        /// Yavaş salınım; yalnız panel açıkken kullanılır.
        case drift
        case equalizer
        /// Dört dokunacın boyu, 0…1 (ör. kalan süre).
        case levels([CGFloat])
        case reach
    }

    var eyes: Eyes = .open
    var tentacles: Tentacles = .rest

    static let calm = MascotMood()
    static let drifting = MascotMood(tentacles: .drift)
    static let listening = MascotMood(tentacles: .equalizer)
    static let paused = MascotMood(eyes: .narrow, tentacles: .levels([0.42, 0.5, 0.46, 0.4]))
    static let eager = MascotMood(eyes: .wide, tentacles: .reach)
    static let happy = MascotMood(eyes: .smile, tentacles: .drift)
    static let sleepy = MascotMood(eyes: .closed)

    /// Zamanlayıcı: dokunaçlar soldan sağa, kalan süre azaldıkça sırayla kısalır.
    static func focus(remaining fraction: Double) -> MascotMood {
        let total = min(max(fraction, 0), 1) * 4
        // Dokunaç başına 20 kademe: her saniye değil, yalnız görünür değişimde güncellenir.
        let levels = (0..<4).map { index -> CGFloat in
            let part = min(max(total - Double(3 - index), 0), 1)
            return CGFloat((part * 20).rounded() / 20)
        }
        return MascotMood(eyes: .narrow, tentacles: .levels(levels))
    }
}

/// Logonun canlı hâli. Bütün hareket Core Animation'a devredilir ve pencere sunucusunda
/// oynar; müzik saatlerce çalsa da uygulama kare başına iş yapmaz.
struct MascotView: NSViewRepresentable {
    var mood: MascotMood = .calm
    /// Adada kullanıcının vurgu rengini, uygulama pencerelerinde logonun kırmızısını izler.
    var tint = Brand.red
    var headOnly = false
    /// Gözler imleci izlesin mi (yalnız açık panelde anlamlı).
    var followsPointer = false
    /// Değer her değiştiğinde karakter bir kez zıplar.
    var hop = 0
    /// Ekrana gelince parçalarından bir kez kurulsun (karşılama).
    var assembles = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MascotLayerView {
        let view = MascotLayerView(headOnly: headOnly)
        view.assemblesOnAppear = assembles
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: MascotLayerView, context: Context) {
        view.reduceMotion = reduceMotion
        view.followsPointer = followsPointer
        view.setTint(NSColor(tint).cgColor)
        view.apply(mood)
        view.hop(token: hop)
    }

    static func dismantleNSView(_ view: MascotLayerView, coordinator: ()) {
        view.followsPointer = false
    }
}

final class MascotLayerView: NSView {
    private let headOnly: Bool
    private let figure = CALayer()
    private let faces = (0..<3).map { _ in CAShapeLayer() }
    private let eyes = (0..<2).map { _ in CAShapeLayer() }
    private let tentacles = (0..<4).map { _ in CAShapeLayer() }

    private var mood = MascotMood.calm
    private var scale: CGFloat = 0
    private var gaze = CGPoint.zero
    private var lastHop: Int?
    private var pointerToken: PointerFeed.Token?

    /// Yol bu kadar uzun kurulur; görünen boy `strokeEnd` ile ayarlanır.
    private static let maxStretch: CGFloat = 1.22

    var reduceMotion = false {
        didSet { if reduceMotion != oldValue { refreshAnimations() } }
    }

    /// Bitmeyen döngüler Düşük Güç Modu'nda durur; tek seferlik tepkiler sürer.
    private var allowsLoops: Bool { !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }
    private nonisolated(unsafe) var powerObserver: NSObjectProtocol?

    var followsPointer = false {
        didSet {
            guard followsPointer != oldValue else { return }
            pointerToken = followsPointer
                ? PointerFeed.shared.subscribe { [weak self] in self?.look(at: $0) }
                : nil
            if !followsPointer { setGaze(.zero) }
        }
    }

    init(headOnly: Bool) {
        self.headOnly = headOnly
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(figure)
        for face in faces {
            face.fillColor = Brand.redCG
            figure.addSublayer(face)
        }
        for eye in eyes {
            eye.lineCap = .round
            figure.addSublayer(eye)
        }
        for tentacle in tentacles where !headOnly {
            tentacle.strokeColor = Brand.redCG
            tentacle.fillColor = nil
            tentacle.lineCap = .round
            figure.addSublayer(tentacle)
        }
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshAnimations() } }
    }

    deinit { if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) } }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override var isFlipped: Bool { true }
    /// Süs öğesi: tıklamalar altındaki SwiftUI denetimine geçer.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - Geometri

    var assemblesOnAppear = false

    override func layout() {
        super.layout()
        rebuild()
        if assemblesOnAppear, scale > 0, window != nil {
            assemblesOnAppear = false
            assemble()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuild()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Pencereden ayrılan katmanın animasyonları düşer; geri gelince yeniden kur.
        if window != nil { refreshAnimations() }
    }

    private func rebuild() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let source = headOnly ? LogoGeometry.headBounds : LogoGeometry.bounds
        var transform = LogoGeometry.transform(from: source, to: bounds)
        let resized = transform.a != scale
        scale = transform.a
        let pixels = window?.backingScaleFactor ?? 2

        withoutActions {
            figure.frame = bounds
            for (layer, corners) in zip(faces, [LogoGeometry.topFace, LogoGeometry.leftFace, LogoGeometry.rightFace]) {
                layer.contentsScale = pixels
                layer.path = LogoGeometry.facePath(corners).copy(using: &transform)
            }
            for (index, layer) in eyes.enumerated() {
                layer.contentsScale = pixels
                layer.bounds = CGRect(
                    origin: .zero,
                    size: CGSize(width: LogoGeometry.eyes[index].width * scale, height: LogoGeometry.eyes[index].height * scale)
                )
                layer.position = eyePosition(index)
                styleEye(layer)
            }
            for (layer, tentacle) in zip(tentacles, LogoGeometry.tentacles) {
                layer.contentsScale = pixels
                layer.lineWidth = LogoGeometry.tentacleWidth * scale
                layer.path = LogoGeometry.tentaclePath(tentacle, stretch: Self.maxStretch).copy(using: &transform)
            }
        }
        // Yol tabanlı animasyonlar ölçeğe bağlı; boyut değişince tazelenmeli.
        if resized { refreshAnimations() }
    }

    private func eyePosition(_ index: Int) -> CGPoint {
        let source = headOnly ? LogoGeometry.headBounds : LogoGeometry.bounds
        let eye = LogoGeometry.eyes[index]
        return CGPoint(x: eye.midX + gaze.x * 11, y: eye.midY + gaze.y * 9)
            .applying(LogoGeometry.transform(from: source, to: bounds))
    }

    private func styleEye(_ layer: CAShapeLayer) {
        let box = layer.bounds
        if mood.eyes == .smile {
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: -box.width * 0.18, y: box.height * 0.62))
            arc.addQuadCurve(
                to: CGPoint(x: box.width * 1.18, y: box.height * 0.62),
                control: CGPoint(x: box.midX, y: -box.height * 0.12)
            )
            layer.path = arc
            layer.fillColor = nil
            layer.strokeColor = Self.pupil
            layer.lineWidth = box.width * 0.42
        } else {
            layer.path = CGPath(ellipseIn: box, transform: nil)
            layer.fillColor = Self.pupil
            layer.strokeColor = nil
        }
    }

    private static let pupil = CGColor(gray: 0.02, alpha: 1)

    // MARK: - Durum

    func setTint(_ color: CGColor) {
        guard faces[0].fillColor != color else { return }
        withoutActions {
            faces.forEach { $0.fillColor = color }
            tentacles.forEach { $0.strokeColor = color }
        }
    }

    func apply(_ newMood: MascotMood) {
        guard newMood != mood else { return }
        let onlyLevels = newMood.eyes == mood.eyes
            && newMood.tentacles.isLevels && mood.tentacles.isLevels
        mood = newMood
        guard scale > 0 else { return }
        if onlyLevels {
            // Zamanlayıcı ilerlerken göz kırpma döngüsünü baştan başlatma.
            settleTentacles()
        } else {
            withoutActions { eyes.forEach(styleEye) }
            refreshAnimations()
        }
    }

    private var openness: CGFloat {
        switch mood.eyes {
        case .open, .smile: return 1
        case .narrow: return 0.52
        case .wide: return 1.22
        case .closed: return 0.1
        }
    }

    private func refreshAnimations() {
        guard scale > 0, window != nil else { return }
        animateEyes()
        settleTentacles()
        tentacles.forEach { $0.removeAnimation(forKey: Key.loop) }
        guard allowsLoops, !headOnly else { return }
        switch mood.tentacles {
        case .equalizer: startEqualizer()
        case .drift: startSway(reach: 9, period: 5.2, stretch: 1)
        case .reach: startSway(reach: 26, period: 1.1, stretch: 1.14)
        case .rest, .levels: break
        }
    }

    private enum Key {
        static let loop = "mascot.loop"
        static let blink = "mascot.blink"
    }

    // MARK: - Gözler

    private func animateEyes() {
        let open = openness
        for eye in eyes {
            eye.removeAnimation(forKey: Key.blink)
            let from = eye.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat ?? 1
            withoutActions { eye.transform = CATransform3DMakeScale(mood.eyes == .wide ? 1.12 : 1, open, 1) }
            if !reduceMotion, from != open {
                let settle = CABasicAnimation(keyPath: "transform.scale.y")
                settle.fromValue = from
                settle.toValue = open
                settle.duration = 0.18
                settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                eye.add(settle, forKey: "mascot.settle")
            }
            guard allowsLoops, mood.eyes != .closed, mood.eyes != .smile else { continue }
            // Tek uzun döngüde bir tekli, bir çiftli kırpma: düzenli görünmesin.
            let period = 11.0
            let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
            let shut: CGFloat = 0.08
            blink.values = [open, open, shut, open, open, shut, open, shut, open, open]
            blink.keyTimes = [0, 3.1, 3.18, 3.28, 7.4, 7.48, 7.58, 7.68, 7.8, period].map { NSNumber(value: $0 / period) }
            blink.duration = period
            blink.repeatCount = .infinity
            blink.isRemovedOnCompletion = false
            eye.add(blink, forKey: Key.blink)
        }
    }

    private func look(at screenPoint: CGPoint) {
        guard let window, scale > 0 else { return }
        let center = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        let dx = screenPoint.x - center.x
        let dy = center.y - screenPoint.y          // ekran y'si yukarı, görünüm y'si aşağı artar
        let distance = max((dx * dx + dy * dy).squareRoot(), 1)
        let strength = min(distance / 90, 1)
        setGaze(CGPoint(x: dx / distance * strength, y: dy / distance * strength))
    }

    private func setGaze(_ target: CGPoint) {
        guard abs(target.x - gaze.x) + abs(target.y - gaze.y) > 0.06 else { return }
        gaze = target
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? 0 : 0.16)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (index, eye) in eyes.enumerated() { eye.position = eyePosition(index) }
        CATransaction.commit()
    }

    // MARK: - Dokunaçlar

    /// Görünen boyu (özgün boyun katı) yolun çizilecek oranına çevirir.
    private func strokeEnd(_ index: Int, level: CGFloat) -> CGFloat {
        let length = LogoGeometry.tentacles[index].length, width = LogoGeometry.tentacleWidth
        return min(max((level * length - width) / (Self.maxStretch * length - width), 0.001), 1)
    }

    private func restLevel(_ index: Int) -> CGFloat {
        switch mood.tentacles {
        case .levels(let levels):
            // Boş dokunaç tamamen kaybolmaz; yuvarlak bir nokta kalır.
            return 0.2 + 0.8 * (levels.indices.contains(index) ? levels[index] : 1)
        case .equalizer where !allowsLoops: return [0.8, 1, 0.7, 0.9][index]
        case .reach: return 1.14
        default: return 1
        }
    }

    private func settleTentacles() {
        for (index, layer) in tentacles.enumerated() {
            let target = strokeEnd(index, level: restLevel(index))
            let from = layer.presentation()?.strokeEnd ?? layer.strokeEnd
            withoutActions { layer.strokeEnd = target }
            guard !reduceMotion, abs(from - target) > 0.001 else { continue }
            let move = CABasicAnimation(keyPath: "strokeEnd")
            move.fromValue = from
            move.toValue = target
            move.duration = 0.35
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(move, forKey: "mascot.settle")
        }
    }

    /// Sesi dinlemeyen, dürüst bir süs: sistem sesi okumak kayıt izni isterdi.
    /// Dört farklı periyot, desenin tekrar ettiğini gizler.
    private func startEqualizer() {
        let patterns: [[CGFloat]] = [
            [0.55, 1.10, 0.70, 1.02, 0.46, 0.96, 0.62, 0.55],
            [0.88, 0.48, 1.04, 0.60, 0.92, 0.42, 1.00, 0.88],
            [0.52, 1.16, 0.66, 1.20, 0.78, 1.06, 0.56, 0.52],
            [1.08, 0.60, 0.94, 0.50, 1.16, 0.72, 0.98, 1.08],
        ]
        let periods = [2.45, 2.75, 2.25, 2.95]
        for (index, layer) in tentacles.enumerated() {
            let bounce = CAKeyframeAnimation(keyPath: "strokeEnd")
            bounce.values = patterns[index].map { strokeEnd(index, level: $0) }
            bounce.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: patterns[index].count - 1)
            bounce.duration = periods[index]
            bounce.repeatCount = .infinity
            bounce.isRemovedOnCompletion = false
            layer.add(bounce, forKey: Key.loop)
        }
    }

    private func startSway(reach: CGFloat, period: Double, stretch: CGFloat) {
        let source = headOnly ? LogoGeometry.headBounds : LogoGeometry.bounds
        for (index, layer) in tentacles.enumerated() {
            var transform = LogoGeometry.transform(from: source, to: bounds)
            let bends = [0, reach, 0, -reach, 0]
            let sway = CAKeyframeAnimation(keyPath: "path")
            sway.values = bends.compactMap {
                LogoGeometry.tentaclePath(LogoGeometry.tentacles[index], stretch: Self.maxStretch, bend: $0).copy(using: &transform)
            }
            sway.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: bends.count - 1)
            sway.duration = period
            sway.timeOffset = period * Double(index) * 0.17
            sway.repeatCount = .infinity
            sway.isRemovedOnCompletion = false
            layer.add(sway, forKey: Key.loop)
        }
    }

    // MARK: - Tek seferlik hareketler

    func hop(token: Int) {
        defer { lastHop = token }
        guard let lastHop, lastHop != token, !reduceMotion, scale > 0 else { return }
        let height = bounds.height * 0.16
        let jump = CAKeyframeAnimation(keyPath: "transform.translation.y")
        jump.values = [0, height * 0.22, -height, 0, -height * 0.24, 0]
        jump.keyTimes = [0, 0.16, 0.44, 0.7, 0.85, 1]
        jump.timingFunctions = [.easeOut, .easeOut, .easeIn, .easeOut, .easeIn].map { CAMediaTimingFunction(name: $0) }
        jump.duration = 0.62
        figure.add(jump, forKey: "mascot.hop")
    }

    /// Karşılama ekranı: yüzler dışarıdan gelip küpü kurar, sonra dokunaçlar iner.
    func assemble() {
        guard !reduceMotion, scale > 0 else { return }
        let start = CACurrentMediaTime()
        let distance = bounds.height * 0.3
        let origins = [CGPoint(x: 0, y: -distance), CGPoint(x: -distance, y: distance * 0.5), CGPoint(x: distance, y: distance * 0.5)]
        for (index, face) in faces.enumerated() {
            for (key, value) in [("transform.translation.x", origins[index].x), ("transform.translation.y", origins[index].y)] {
                let fly = CASpringAnimation(keyPath: key)
                fly.fromValue = value
                fly.toValue = 0
                fly.damping = 15
                fly.stiffness = 130
                fly.duration = fly.settlingDuration
                fly.beginTime = start + Double(index) * 0.09
                fly.fillMode = .backwards
                face.add(fly, forKey: "mascot.fly.\(key)")
            }
            face.add(fade(at: start + Double(index) * 0.09, duration: 0.25), forKey: "mascot.fade")
        }
        for eye in eyes { eye.add(fade(at: start + 0.6, duration: 0.15), forKey: "mascot.fade") }
        for (index, tentacle) in tentacles.enumerated() {
            let begin = start + 0.68 + Double(index) * 0.07
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            grow.fromValue = 0.001
            grow.duration = 0.5
            grow.beginTime = begin
            grow.fillMode = .backwards
            grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.2, 0.3, 1)
            tentacle.add(grow, forKey: "mascot.settle")
            tentacle.add(fade(at: begin, duration: 0.12), forKey: "mascot.fade")
        }
    }

    private func fade(at begin: CFTimeInterval, duration: Double) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.beginTime = begin
        fade.duration = duration
        fade.fillMode = .backwards
        return fade
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

private extension MascotMood.Tentacles {
    var isLevels: Bool { if case .levels = self { return true } else { return false } }
}

/// İmleç konumunu dinleyicilere dağıtır. Tek kaynak NotchWindowController'daki
/// mouseMoved monitörüdür; burası yeni bir olay kaynağı açmaz.
@MainActor
final class PointerFeed {
    static let shared = PointerFeed()

    final class Token {
        fileprivate let cancel: () -> Void
        fileprivate init(cancel: @escaping () -> Void) { self.cancel = cancel }
        deinit { cancel() }
    }

    private var listeners: [UUID: (CGPoint) -> Void] = [:]

    func subscribe(_ listener: @escaping (CGPoint) -> Void) -> Token {
        let id = UUID()
        listeners[id] = listener
        return Token { Task { @MainActor in PointerFeed.shared.listeners[id] = nil } }
    }

    func send(_ location: CGPoint) {
        guard !listeners.isEmpty else { return }
        listeners.values.forEach { $0(location) }
    }
}
