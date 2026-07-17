import Foundation

/// Shared lookup of installed .app names, used both to bias speech recognition
/// and to fuzzy-resolve spoken app names ("chrome") to their real bundle name
/// ("Google Chrome") for `open -a`.
enum InstalledApps {
    static let allNames: [String] = {
        let fm = FileManager.default
        var names: [String] = []
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
            if let items = try? fm.contentsOfDirectory(atPath: dir) {
                names += items.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
            }
        }
        return names
    }()

    /// Finds the installed app whose name shares the most whole words with
    /// `query` (e.g. "chrome" -> "Google Chrome", "code" -> "Visual Studio Code").
    static func bestMatch(for query: String) -> String? {
        let queryWords = Set(query.lowercased().split(separator: " ").map(String.init))
        guard !queryWords.isEmpty else { return nil }

        var best: (name: String, score: Int)?
        for name in allNames {
            let nameWords = Set(name.lowercased().split(separator: " ").map(String.init))
            let overlap = queryWords.intersection(nameWords).count
            guard overlap > 0 else { continue }
            if best == nil || overlap > best!.score || (overlap == best!.score && name.count < best!.name.count) {
                best = (name, overlap)
            }
        }
        return best?.name
    }
}
