import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bir ya da daha çok öğeyi tek hareketle dışarı sürükleyen alan. SwiftUI `.onDrag` tek
/// öğe taşıyabildiği ve ne zaman bittiğini bildirmediği için AppKit kaynağı kullanılır.
struct DragArea: NSViewRepresentable {
    /// Sürükleme başlarken sorulur; seçimin tamamı gelir.
    let items: () -> [NSPasteboardWriting]
    /// Finder aynı diskte taşıyabilsin mi, yoksa hep kopyalasın mı.
    var allowsMove = true
    var onClick: (NSEvent.ModifierFlags) -> Void = { _ in }
    var onDoubleClick: () -> Void = {}
    let vm: NotchViewModel
    /// Hedef kabul ettiyse `true`.
    var onEnd: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.area = self }

    final class DragView: NSView {
        var area: DragArea?
        private var press: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) { press = event }

        override func mouseDragged(with event: NSEvent) {
            guard let press, let area else { return }
            let distance = hypot(event.locationInWindow.x - press.locationInWindow.x, event.locationInWindow.y - press.locationInWindow.y)
            guard distance > 4 else { return }
            self.press = nil
            let writers = area.items()
            guard !writers.isEmpty else { return }
            let point = convert(press.locationInWindow, from: nil)
            let items = writers.enumerated().map { index, writer in
                let item = NSDraggingItem(pasteboardWriter: writer)
                let image = (writer as? NSURL).flatMap { $0.isFileURL ? $0.path : nil }.map(NSWorkspace.shared.icon(forFile:))
                    ?? NSWorkspace.shared.icon(for: writer is NSURL ? .url : .plainText)
                let offset = CGFloat(min(index, 4)) * 5
                item.setDraggingFrame(CGRect(x: point.x - 24 + offset, y: point.y - 24 + offset, width: 48, height: 48), contents: image)
                return item
            }
            let session = beginDraggingSession(with: items, event: press, source: DragSource(area))
            session.animatesToStartingPositionsOnCancelOrFail = true
            area.vm.isDraggingOut = true
        }

        override func mouseUp(with event: NSEvent) {
            guard press != nil else { return }
            press = nil
            event.clickCount == 2 ? area?.onDoubleClick() : area?.onClick(event.modifierFlags)
        }
    }

    /// Ada sürükleme sırasında kapanınca görünüm sökülür; kaynak ondan bağımsız yaşar.
    private final class DragSource: NSObject, NSDraggingSource {
        private static var active: DragSource?
        private let area: DragArea

        init(_ area: DragArea) {
            self.area = area
            super.init()
            Self.active = self
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            guard context == .outsideApplication else { return [] }
            return area.allowsMove ? [.copy, .move, .link, .generic] : [.copy, .generic]
        }

        /// Öğe adadan çıkınca ada yoldan çekilir.
        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            if area.vm.isOpen, !area.vm.contains(screenPoint) { area.vm.collapseNow() }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            area.vm.isDraggingOut = false
            area.onEnd(!operation.isEmpty)
            Self.active = nil
        }
    }
}
