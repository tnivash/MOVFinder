import SwiftUI

/// Recent Tamil movies offered as one-tap searches on the start screen, newest first.
enum TamilSuggestions {
    static let all = [
        "Coolie", "Madharaasi", "Dude", "Kuberaa", "Thug Life", "Retro", "Tourist Family",
        "Good Bad Ugly", "Veera Dheera Sooran", "Dragon", "Vidaamuyarchi",
        "Viduthalai Part 2", "Kanguva", "Amaran", "Vettaiyan", "Meiyazhagan", "Lubber Pandhu",
        "The Greatest of All Time", "Vaazhai", "Raayan", "Indian 2", "Maharaja", "Garudan",
        "Aranmanai 4", "Star", "Demonte Colony 2",
    ]

    /// Everything when nothing is typed; otherwise the names containing the typed text.
    static func matching(_ typed: String) -> [String] {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(text) && $0.lowercased() != text.lowercased() }
    }
}

/// Finds a poster for a movie name from its Wikipedia page, and remembers it on this device.
@MainActor
final class PosterStore: ObservableObject {
    @Published private var posters: [String: URL]
    private var asked = Set<String>()
    private let defaults = UserDefaults.standard

    init() {
        let saved = defaults.dictionary(forKey: "posters") as? [String: String] ?? [:]
        posters = saved.compactMapValues(URL.init(string:))
    }

    func poster(for name: String) -> URL? { posters[name] }

    private func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue("MOVFinder/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    func load(_ name: String) async {
        guard posters[name] == nil, asked.insert(name).inserted else { return }
        // 1. The film's page: the best search hit that looks like a film.
        var search = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        search.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: "\(name) Tamil film"),
            URLQueryItem(name: "srlimit", value: "5"), URLQueryItem(name: "format", value: "json"),
        ]
        struct Found: Decodable {
            struct Query: Decodable { struct Hit: Decodable { let title: String }; let search: [Hit] }
            let query: Query
        }
        guard let url = search.url, let data = await get(url),
              let found = try? JSONDecoder().decode(Found.self, from: data) else {
            asked.remove(name)
            return
        }
        let wanted = name.lowercased()
        let title = found.query.search.map(\.title).first {
            $0.lowercased().hasPrefix(wanted) && !$0.lowercased().contains("soundtrack")
                && ($0.contains("film") || $0.lowercased() == wanted)
        }
        // Falls back to the plain name as a page title.
        guard let page = (title ?? name).replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                  .flatMap({ URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\($0)") }) else { return }
        // 2. Its poster.
        struct Summary: Decodable {
            struct Image: Decodable { let source: String }
            let thumbnail: Image?
        }
        guard let summaryData = await get(page),
              let summary = try? JSONDecoder().decode(Summary.self, from: summaryData),
              let poster = summary.thumbnail.flatMap({ URL(string: $0.source) }) else { return }
        posters[name] = poster
        defaults.set(posters.mapValues(\.absoluteString), forKey: "posters")
    }
}

struct PosterCard: View {
    let name: String
    @ObservedObject var store: PosterStore

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08))
                if let url = store.poster(for: name) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                } else {
                    Image(systemName: "film").font(.title).foregroundStyle(.secondary)
                }
            }
            .frame(width: 110, height: 165)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
            Text(name)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 110, height: 32, alignment: .top)
        }
        .task { await store.load(name) }
    }
}
