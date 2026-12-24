import AppKit

/// İmleç çentiğe gelmek mi istiyor, yoksa üzerinden mi geçiyor? Menü çubuğunda soldan
/// sağa giden hızlı bir imleç paneli açmamalı; duran ya da yavaşlayan açmalı.
struct HoverIntent {
    /// Bunun üstündeki hız "geçiyorum" demektir (pt/sn).
    static let passingSpeed: CGFloat = 650

    private var last: (point: CGPoint, time: TimeInterval)?

    /// `true` dönerse bekleme süresi baştan başlatılır.
    mutating func isPassing(at point: CGPoint, time: TimeInterval) -> Bool {
        defer { last = (point, time) }
        guard let last, time > last.time else { return false }
        let distance = hypot(point.x - last.point.x, point.y - last.point.y)
        return distance / CGFloat(time - last.time) > Self.passingSpeed
    }

    mutating func reset() { last = nil }
}

/// İzleme dörtgeninde iki parmak kaydırma. Hareket başına en fazla bir kez karar verir.
struct SwipeRecognizer {
    enum Direction: Equatable { case up, down, left, right }

    static let threshold: CGFloat = 36

    private var travel = CGSize.zero
    private var fired = false

    /// `dx`/`dy` parmağın yönüdür (doğal kaydırma ayarından bağımsız): dy > 0 aşağı.
    mutating func add(dx: CGFloat, dy: CGFloat, began: Bool) -> Direction? {
        if began {
            travel = .zero
            fired = false
        }
        guard !fired else { return nil }
        travel.width += dx
        travel.height += dy
        let direction: Direction
        if abs(travel.height) >= Self.threshold, abs(travel.height) > abs(travel.width) * 1.4 {
            direction = travel.height > 0 ? .down : .up
        } else if abs(travel.width) >= Self.threshold, abs(travel.width) > abs(travel.height) * 1.4 {
            direction = travel.width > 0 ? .right : .left
        } else {
            return nil
        }
        fired = true
        return direction
    }
}

/// Mac'in herhangi bir yerinde başlayan dosya sürüklemesini fark eder. Sürükleme
/// başlayınca sistemin sürükleme panosu değişir; sıradan pencere taşıma ya da metin seçme
/// değiştirmez. Böylece ada, dosya daha yoldayken bırakma alanını hazırlar.
@MainActor
final class FileDragWatcher {
    /// Dosya sürüklenirken imlecin ekrandaki yeri; `nil` sürükleme bitti demektir.
    var onMove: ((CGPoint?) -> Void)?

    private let pasteboard = NSPasteboard(name: .drag)
    private var countAtPress: Int
    private var isDraggingFile = false
    private var ruledOut = false
    private nonisolated(unsafe) var monitor: Any?

    private static let accepted: Set<NSPasteboard.PasteboardType> = [
        .fileURL, .png, .tiff, NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"),
        NSPasteboard.PasteboardType("com.apple.NSFilePromiseItemMetaData"),
    ]

    init() {
        countAtPress = pasteboard.changeCount
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            countAtPress = pasteboard.changeCount
            ruledOut = false
        case .leftMouseDragged:
            if !isDraggingFile, !ruledOut, pasteboard.changeCount != countAtPress {
                isDraggingFile = !Self.accepted.isDisjoint(with: pasteboard.types ?? [])
                ruledOut = !isDraggingFile
            }
            if isDraggingFile { onMove?(NSEvent.mouseLocation) }
        default:
            guard isDraggingFile else { return }
            isDraggingFile = false
            onMove?(nil)
        }
    }
}
