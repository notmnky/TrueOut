import Foundation

struct Filter {
    enum Kind: Int { case peak = 0, lowShelf = 1, highShelf = 2 }
    let kind: Kind
    let freq: Double
    let gain: Double
    let q: Double
}

/// One measured correction, as bundled from AutoEq. Short keys keep the bundle small.
struct Profile: Codable, Identifiable, Hashable {
    let id: String
    let n: String      // model name
    let s: String      // measurement source
    let c: String      // category / rig
    let p: Double      // preamp, dB
    let f: [[Double]]  // [kind, freq, gain, q]

    var name: String { n }
    var source: String { s }
    var category: String { c }
    var preampDB: Double { p }
    var filters: [Filter] {
        f.compactMap { v in
            guard v.count == 4, let k = Filter.Kind(rawValue: Int(v[0])) else { return nil }
            return Filter(kind: k, freq: v[1], gain: v[2], q: v[3])
        }
    }
}

private struct Bundle_: Codable { let profiles: [Profile] }

/// The full database is loaded only while the picker is open; the profiles in use
/// are stored with the device bindings, so a normal launch never touches it.
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var loaded = false
    private var keys: [String] = []

    func loadIfNeeded() {
        guard !loaded else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var list: [Profile] = []
            if let url = Bundle.main.url(forResource: "profiles", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode(Bundle_.self, from: data) {
                list = decoded.profiles
            }
            let keys = list.map { ($0.n + " " + $0.s).lowercased() }
            DispatchQueue.main.async {
                self.profiles = list
                self.keys = keys
                self.loaded = true
            }
        }
    }

    func unload() {
        profiles = []
        keys = []
        loaded = false
    }

    func search(_ query: String, limit: Int = 250) -> [Profile] {
        let tokens = query.lowercased().split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return Array(profiles.prefix(limit)) }
        var starts: [Profile] = [], contains: [Profile] = []
        for (i, key) in keys.enumerated() where tokens.allSatisfy({ key.contains($0) }) {
            if key.hasPrefix(tokens[0]) || key.contains(" " + tokens[0]) {
                starts.append(profiles[i])
            } else {
                contains.append(profiles[i])
            }
            if starts.count >= limit { break }
        }
        return Array((starts + contains).prefix(limit))
    }
}
