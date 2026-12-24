import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI

/// Dosya küçük resimleri. Beş ekran görüntüsü beş aynı simge gibi görünmesin.
@MainActor
enum Thumbnails {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 40_000_000
        return cache
    }()

    /// Yol ve değiştirilme tarihi: dosya düzenlenince eski resim gösterilmez.
    private static func key(_ url: URL, _ side: CGFloat) -> NSString {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return "\(url.path)|\(Int(side))|\(modified?.timeIntervalSince1970 ?? 0)" as NSString
    }

    static func image(for url: URL, side: CGFloat) async -> NSImage {
        let key = key(url, side)
        if let known = cache.object(forKey: key) { return known }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail
        )
        if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            let image = made.nsImage
            cache.setObject(image, forKey: key, cost: Int(side * side * 16))
            return image
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Raf öğesinin görüntüsü: içeriğin küçük resmi, yoksa dosya simgesi.
struct FileThumbnail: View {
    @EnvironmentObject private var shelf: ShelfManager
    let item: ShelfItem
    let size: CGFloat
    @ViewState private var image: NSImage?
    @ViewState private var isMissing = false

    var body: some View {
        Group {
            if item.isLink {
                RoundedRectangle(cornerRadius: size * 0.18, style: .continuous).fill(Theme.Surface.raised)
                    .overlay(Image(systemName: "link").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Theme.Ink.secondary))
            } else if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.08, style: .continuous))
            } else {
                Image(systemName: isMissing ? "questionmark.folder" : "doc")
                    .font(.system(size: size * 0.45)).foregroundStyle(Theme.Ink.glyph)
            }
        }
        .frame(width: size, height: size)
        .opacity(isMissing ? 0.5 : 1)
        .task(id: item.storedPath) {
            guard !item.isLink else { return }
            guard let url = shelf.resolve(item) else {
                isMissing = true
                return
            }
            image = await Thumbnails.image(for: url, side: size)
        }
        .accessibilityHidden(true)
    }
}

/// Boşluk tuşuyla ya da menüden hızlı bakış.
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var urls: [URL] = []

    func show(_ urls: [URL]) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        panel.dataSource = self
        panel.reloadData()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls.indices.contains(index) ? urls[index] as NSURL : nil }
    }
}
