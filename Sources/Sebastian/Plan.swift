import Foundation
import CoreGraphics

/// A plan is what Claude decides to do for one spoken turn: something to say
/// aloud, plus zero or more concrete actions the app executes. Claude emits it
/// as a single JSON object; this is the decoded form.
struct Plan: Decodable {
    let say: String
    let actions: [Action]

    enum CodingKeys: String, CodingKey { case say, actions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        say = (try? c.decode(String.self, forKey: .say)) ?? ""
        actions = (try? c.decode([Action].self, forKey: .actions)) ?? []
    }

    init(say: String, actions: [Action]) {
        self.say = say
        self.actions = actions
    }
}

/// One executable action. Fields are all optional because each type uses a
/// different subset; the executor reads what it needs per `type`.
struct Action: Decodable {
    let type: String
    let name: String?      // open_app
    let url: String?       // open_url
    let query: String?     // web_search
    let site: String?      // web_search (youtube/google/amazon/…)
    let command: String?   // spotify (play/pause/next/previous)
    let keys: String?      // key (e.g. "cmd+t")
    let text: String?      // type
    let seconds: Double?   // timer
    let label: String?     // timer / point / click / annotate
    let x: Double?         // point / click / annotate (screenshot pixel coords)
    let y: Double?
    let width: Double?     // annotate (box/circle region)
    let height: Double?    // annotate
    let shape: String?     // annotate: point|arrow|box|circle

    enum CodingKeys: String, CodingKey {
        case type, name, url, query, site, command, keys, text, seconds, label, x, y, width, height, shape
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "none"
        name = Action.string(c, .name)
        url = Action.string(c, .url)
        query = Action.string(c, .query)
        site = Action.string(c, .site)
        command = Action.string(c, .command)
        keys = Action.string(c, .keys)
        text = Action.string(c, .text)
        label = Action.string(c, .label)
        shape = Action.string(c, .shape)
        seconds = Action.number(c, .seconds)
        x = Action.number(c, .x)
        y = Action.number(c, .y)
        width = Action.number(c, .width)
        height = Action.number(c, .height)
    }

    /// Decodes a string, treating the literal "null"/"none"/"" as absent —
    /// Claude sometimes fills optional fields with the string "null".
    private static func string(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        guard let s = try? c.decode(String.self, forKey: key) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.lowercased() == "null" || trimmed.lowercased() == "none" {
            return nil
        }
        return trimmed
    }

    /// Decodes a number that may arrive as a JSON number or a numeric string.
    private static func number(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let d = try? c.decode(Double.self, forKey: key) { return d }
        if let s = try? c.decode(String.self, forKey: key) { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    var point: CGPoint? {
        guard let x = x, let y = y else { return nil }
        return CGPoint(x: x, y: y)
    }
}
