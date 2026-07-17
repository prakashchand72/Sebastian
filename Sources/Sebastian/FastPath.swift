import Foundation

/// Instant, no-LLM handling for a few dead-simple, unambiguous commands so the
/// most common actions ("open spotify", "pause") don't wait ~3s on the planner.
/// Anything with extra words, "on", a question, or a screen reference returns
/// nil and is handed to ClaudePlanner (the real brain).
enum FastPath {
    static func plan(for transcript: String) -> Plan? {
        let text = transcript.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let words = text.split(separator: " ").map(String.init)

        // Spotify transport: exactly "pause", "play", "next", "previous" (+ optional "spotify"/"the music").
        if let cmd = spotifyTransport(words) {
            return Plan(say: "\(cmd.capitalized).", actions: [action(["type": "spotify", "command": cmd])])
        }

        // "open/launch <app>" — no "on", no extra clauses. Keep it literal and fast.
        let openVerbs = ["open", "launch", "start"]
        if words.count >= 2, openVerbs.contains(words[0]), !words.contains("on") {
            let name = words.dropFirst().joined(separator: " ")
            // Bail if it looks like a URL or a website search — let the planner decide.
            if name.contains(".") { return nil }
            return Plan(say: "Opening \(name).", actions: [action(["type": "open_app", "name": name])])
        }

        // "quit/close <app>".
        if words.count >= 2, ["quit", "close"].contains(words[0]), !words.contains("on") {
            let name = words.dropFirst().joined(separator: " ")
            return Plan(say: "Closing \(name).",
                        actions: [action(["type": "close_app", "name": name])])
        }

        return nil
    }

    private static func spotifyTransport(_ words: [String]) -> String? {
        let filtered = words.filter { !["spotify", "the", "music", "song", "track", "please"].contains($0) }
        guard filtered.count == 1 else { return nil }
        switch filtered[0] {
        case "pause", "stop":     return "pause"
        case "play", "resume":    return "play"
        case "next", "skip":      return "next"
        case "previous", "back":  return "previous"
        default:                  return nil
        }
    }

    /// Builds an Action from a small dictionary by round-tripping through JSON,
    /// reusing Action's tolerant decoder.
    private static func action(_ dict: [String: String]) -> Action {
        let data = try! JSONSerialization.data(withJSONObject: dict)
        return try! JSONDecoder().decode(Action.self, from: data)
    }
}
