import AppKit
import Combine

struct QuickNote: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var date: Date
}

struct Bookmark: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var urlString: String

    var url: URL? { URL(string: urlString) }

    /// Elle ad verilmemiş bağlantıda tam adres yerine site adı görünür.
    var displayTitle: String {
        guard title == urlString, let host = url?.host else { return title }
        return host.replacingOccurrences(of: "www.", with: "")
    }

    var displayPath: String? {
        guard let url else { return nil }
        let path = title == urlString ? url.path : (url.host ?? "") + url.path
        return path.isEmpty || path == "/" ? nil : path
    }
}

/// Quick notes and saved links, both living in the notch.
@MainActor
final class NotesStore: ObservableObject {
    @Published var notes: [QuickNote] = [] { didSet { persistNotes() } }
    @Published var bookmarks: [Bookmark] = [] { didSet { persistBookmarks() } }

    /// Yarım kalmış yazılar. Ada kapanınca ya da sekme değişince görünüm yok olur;
    /// taslaklar burada yaşar ki kullanıcı kaldığı yerden sürsün.
    @Published var draftNote = ""
    @Published private(set) var editingID: UUID?
    @Published var editingText = ""

    private var loading = true

    init() {
        notes = Persistence.load([QuickNote].self, from: "notes.json") ?? []
        bookmarks = Persistence.load([Bookmark].self, from: "bookmarks.json") ?? []
        loading = false
    }

    var canCapture: Bool { !draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Yakalama alanındakini kaydeder: yalnız bir adresse bağlantı, değilse not.
    func capture() {
        let text = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let link = ClipContent.link(in: text) {
            bookmarks.removeAll { $0.urlString == link.absoluteString }
            bookmarks.insert(Bookmark(id: UUID(), title: link.absoluteString, urlString: link.absoluteString), at: 0)
        } else {
            notes.insert(QuickNote(id: UUID(), text: text, date: Date()), at: 0)
        }
        draftNote = ""
    }

    func removeNote(_ note: QuickNote) {
        guard let index = notes.firstIndex(of: note) else { return }
        notes.remove(at: index)
        UndoCenter.shared.offer("Not silindi", undo: { [weak self] in self?.notes.restore(note, at: index) })
    }

    func updateNote(_ note: QuickNote, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Boşaltıp vazgeçen kişi notunu kaybetmesin; silmenin kendi düğmesi ve geri alması var.
        guard !trimmed.isEmpty else { return }
        notes[index].text = trimmed
    }

    /// Açık düzenlemeyi kaydedip yenisine geçer; önceki değişiklik kaybolmaz.
    func beginEditing(_ note: QuickNote) {
        commitEditing()
        editingID = note.id
        editingText = note.text
    }

    func commitEditing() {
        defer {
            editingID = nil
            editingText = ""
        }
        guard let editingID, let note = notes.first(where: { $0.id == editingID }) else { return }
        updateNote(note, text: editingText)
    }

    func removeBookmark(_ bookmark: Bookmark) {
        guard let index = bookmarks.firstIndex(of: bookmark) else { return }
        bookmarks.remove(at: index)
        UndoCenter.shared.offer("Bağlantı silindi", undo: { [weak self] in self?.bookmarks.restore(bookmark, at: index) })
    }

    func open(_ bookmark: Bookmark) {
        guard let url = bookmark.url else { return }
        NSWorkspace.shared.open(url)
    }

    private func persistNotes() {
        guard !loading else { return }
        Persistence.save(notes, to: "notes.json")
    }

    private func persistBookmarks() {
        guard !loading else { return }
        Persistence.save(bookmarks, to: "bookmarks.json")
    }
}
