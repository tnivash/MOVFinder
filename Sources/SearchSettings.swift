import SwiftUI

/// One of the user's websites to look on.
struct SearchSite: Codable, Identifiable, Equatable {
    let url: URL
    var isOn = true
    var id: URL { url }

    var name: String {
        let host = url.host ?? url.absoluteString
        let path = url.path == "/" ? "" : url.path
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + path
    }
}

/// Where to search when only a video name is typed.
enum SearchScope: String, CaseIterable, Identifiable {
    case sitesFirst, sitesOnly, everywhere
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sitesFirst: return "My websites, then everywhere"
        case .sitesOnly: return "My websites only"
        case .everywhere: return "Everywhere"
        }
    }
}

/// The website list and scope, kept on this device.
@MainActor
final class SearchSettings: ObservableObject {
    @Published private(set) var sites: [SearchSite] {
        didSet { defaults.set(try? JSONEncoder().encode(sites), forKey: "searchSites") }
    }
    @Published var scope: SearchScope {
        didSet { defaults.set(scope.rawValue, forKey: "searchScope") }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: "searchSites")
        sites = saved.flatMap { try? JSONDecoder().decode([SearchSite].self, from: $0) } ?? []
        scope = defaults.string(forKey: "searchScope").flatMap(SearchScope.init) ?? .sitesFirst
    }

    /// The websites to search, in list order.
    var activeSites: [URL] { scope == .everywhere ? [] : sites.filter(\.isOn).map(\.url) }
    var searchesWholeWeb: Bool { scope != .sitesOnly }

    var summary: String {
        let count = activeSites.count
        if scope == .everywhere || (count == 0 && searchesWholeWeb) { return "Searching everywhere" }
        let list = count == 1 ? "1 website" : "\(count) websites"
        return searchesWholeWeb ? "Searching \(list), then everywhere" : "Searching \(list) only"
    }

    /// False when the text is not a website address.
    func add(_ text: String) -> Bool {
        guard let url = Browser.website(from: text) else { return false }
        if let index = sites.firstIndex(where: { $0.url == url }) {
            sites[index].isOn = true
        } else {
            sites.append(SearchSite(url: url))
        }
        return true
    }

    func setOn(_ isOn: Bool, for site: SearchSite) {
        if let index = sites.firstIndex(where: { $0.id == site.id }) { sites[index].isOn = isOn }
    }

    func remove(at offsets: IndexSet) { sites.remove(atOffsets: offsets) }
    func move(from offsets: IndexSet, to index: Int) { sites.move(fromOffsets: offsets, toOffset: index) }
}

struct SearchSettingsView: View {
    @ObservedObject var settings: SearchSettings
    @Environment(\.dismiss) private var dismiss
    @State private var newSite = ""
    @State private var rejected = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Search in", selection: $settings.scope) {
                        ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Search in")
                }

                Section {
                    HStack {
                        TextField("Add a website", text: $newSite)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { add() }
                        Button("Add") { add() }
                            .disabled(newSite.trimmingCharacters(in: .whitespaces).isEmpty)
                            .buttonStyle(.borderless)
                        PasteButton(payloadType: String.self) { strings in
                            guard let first = strings.first else { return }
                            Task { @MainActor in
                                newSite = first
                                add()
                            }
                        }
                        .labelStyle(.iconOnly)
                    }
                    ForEach(settings.sites) { site in
                        Toggle(site.name, isOn: Binding(
                            get: { site.isOn },
                            set: { settings.setOn($0, for: site) }))
                    }
                    .onDelete { settings.remove(at: $0) }
                    .onMove { settings.move(from: $0, to: $1) }
                } header: {
                    Text("My websites")
                } footer: {
                    if rejected {
                        Text("That is not a website address. Try something like example.com.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Searched from top to bottom. Swipe to delete, or tap Edit to reorder.")
                    }
                }
                .disabled(settings.scope == .everywhere)
            }
            .navigationTitle("Search settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }

    private func add() {
        guard !newSite.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        rejected = !settings.add(newSite)
        if !rejected { newSite = "" }
    }
}
