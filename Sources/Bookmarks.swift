import SwiftUI

/// A saved video. The page is kept instead of the video file's address,
/// because those addresses often expire; playing it again fetches a fresh one.
struct Bookmark: Codable, Identifiable, Equatable {
    var name: String
    let page: URL
    var id: URL { page }
}

/// Bookmarks stay on this device.
@MainActor
final class BookmarkStore: ObservableObject {
    @Published private(set) var items: [Bookmark] {
        didSet { defaults.set(try? JSONEncoder().encode(items), forKey: "bookmarks") }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: "bookmarks")
        items = saved.flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
    }

    func contains(_ page: URL) -> Bool { items.contains { $0.page == page } }

    /// Adds the bookmark (newest first), or removes it if already saved.
    func toggle(_ bookmark: Bookmark) {
        if contains(bookmark.page) {
            items.removeAll { $0.page == bookmark.page }
        } else {
            items.insert(bookmark, at: 0)
        }
    }

    func remove(at offsets: IndexSet) { items.remove(atOffsets: offsets) }
}

struct BookmarkListView: View {
    @ObservedObject var bookmarks: BookmarkStore
    let play: (Bookmark) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(bookmarks.items) { bookmark in
                    Button {
                        dismiss()
                        play(bookmark)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bookmark.name).font(.headline).foregroundStyle(.primary).lineLimit(2)
                            Text(bookmark.page.host ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { bookmarks.remove(at: $0) }
            }
            .overlay {
                if bookmarks.items.isEmpty {
                    ContentUnavailableView(
                        "No bookmarks", systemImage: "bookmark",
                        description: Text("Tap the bookmark icon while a video plays."))
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}
