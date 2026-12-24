import SwiftUI

/// Notlar: tek bir yakalama alanı. Bağlantı yapıştırılırsa yer imi, gerisi not olur.
struct NotesTabView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var notes: NotesStore
    @FocusState private var isCapturing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            capture
            if notes.notes.isEmpty && notes.bookmarks.isEmpty {
                EmptyState(title: "Aklınızdakini bırakın", detail: "Yazıp ↩ tuşuna basın. Yarım kalan yazı siz dönene dek burada durur.")
                    .background { Watermark() }
            } else {
                HStack(alignment: .top, spacing: 20) {
                    NotesColumn()
                    if !notes.bookmarks.isEmpty {
                        Theme.Surface.hairline.frame(width: 1)
                        LinksColumn().frame(width: 212)
                    }
                }
            }
        }
        .onAppear { if vm.openReason == .keyboard { isCapturing = true } }
        .onDisappear(perform: notes.commitEditing)
    }

    private var capture: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(
                "Not", text: $notes.draftNote,
                prompt: Text("Not yazın ya da bağlantı yapıştırın").foregroundColor(Theme.Ink.tertiary), axis: .vertical
            )
            .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
            .lineLimit(1...3)
            .focused($isCapturing)
            .onSubmit(notes.capture)
            .padding(.vertical, 6)
            IconButton(symbol: "arrow.up", label: "Kaydet", target: 24, isOn: notes.canCapture, action: notes.capture)
                .disabled(!notes.canCapture)
                .padding(.bottom, 2)
        }
        .padding(.leading, 12).padding(.trailing, 4)
        .well(10)
    }
}

private struct NotesColumn: View {
    @EnvironmentObject private var notes: NotesStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(notes.notes) { NoteRow(note: $0).transition(.opacity) }
            }
            .padding(.bottom, 8)
            .animation(Motion.standard, value: notes.notes.map(\.id))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct NoteRow: View {
    @EnvironmentObject private var notes: NotesStore
    let note: QuickNote
    @ViewState private var isHovering = false
    @ViewState private var copied = false
    @FocusState private var isFocused: Bool

    private var isEditing: Bool { notes.editingID == note.id }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            if isEditing {
                TextField("Not", text: $notes.editingText, axis: .vertical)
                    .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                    .focused($isFocused)
                    .onSubmit(notes.commitEditing)
                    .onAppear { isFocused = true }
                    .padding(.vertical, 5)
                IconButton(symbol: "checkmark", label: "Kaydet", target: 26, isOn: true, action: notes.commitEditing)
            } else {
                Text(note.text).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    // Düzenlemek, kalemi aramaktan kolay olmalı.
                    .onTapGesture { notes.beginEditing(note) }
                if isHovering {
                    IconButton(symbol: copied ? "checkmark" : "doc.on.doc", label: "Kopyala", size: 11, target: 26) { copy() }
                    IconButton(symbol: "xmark", label: "Notu sil", size: 10, target: 26) { notes.removeNote(note) }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .frame(minHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isEditing ? Theme.Surface.pressed : isHovering ? Theme.Surface.raised : Theme.Surface.well)
        )
        .islandHover { isHovering = $0 }
        .contextMenu {
            Button("Kopyala") { copy() }
            Button("Düzenle") { notes.beginEditing(note) }
            Divider()
            Button("Sil") { notes.removeNote(note) }
        }
        .accessibilityElement(children: isEditing ? .contain : .ignore)
        .accessibilityLabel(note.text)
        .accessibilityAction(named: "Düzenle") { notes.beginEditing(note) }
        .accessibilityAction(named: "Kopyala") { copy() }
        .accessibilityAction(named: "Sil") { notes.removeNote(note) }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(note.text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}

private struct LinksColumn: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var notes: NotesStore
    @EnvironmentObject private var browser: BrowserModel
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(notes.bookmarks) { bookmark in
                    LinkRow(bookmark: bookmark) {
                        vm.collapseNow()
                        notes.open(bookmark)
                    }
                    .contextMenu {
                        Button("Aç") {
                            vm.collapseNow()
                            notes.open(bookmark)
                        }
                        if prefs.isTabEnabled(.browser) {
                            Button("Adada Aç") {
                                browser.load(bookmark.urlString)
                                vm.select(.browser)
                            }
                        }
                        Divider()
                        Button("Sil") { notes.removeBookmark(bookmark) }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.bottom, 8)
            .animation(Motion.standard, value: notes.bookmarks.map(\.id))
        }
    }
}

private struct LinkRow: View {
    @EnvironmentObject private var notes: NotesStore
    let bookmark: Bookmark
    let open: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.displayTitle).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                    if let path = bookmark.displayPath {
                        Text(path).font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if isHovering { IconButton(symbol: "xmark", label: "Bağlantıyı sil", size: 10, target: 24) { notes.removeBookmark(bookmark) } }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Surface.raised).opacity(isHovering ? 1 : 0))
        .islandHover { isHovering = $0 }
    }
}
