import Foundation

/// Turns a spoken transcript (+ optional screenshot) into a Plan by asking
/// Claude to act as the intent planner. This is the "brain": instead of
/// hand-coded rules for every phrasing, Claude understands the request and
/// emits a structured action list the app executes.
final class ClaudePlanner {

    struct PlanResult {
        let plan: Plan
        let screenshot: ScreenshotResult?
    }

    func plan(transcript: String, screenshot: ScreenshotResult?, completion: @escaping (Result<PlanResult, Error>) -> Void) {
        let prompt = Self.buildPrompt(transcript: transcript, screenshot: screenshot)
        ClaudeBridge.shared.ask(prompt, usesScreenshot: screenshot != nil) { result in
            switch result {
            case .success(let raw):
                if let plan = Self.parsePlan(from: raw) {
                    completion(.success(PlanResult(plan: plan, screenshot: screenshot)))
                } else {
                    // No valid JSON came back — treat the whole reply as speech.
                    let fallback = Plan(say: raw.isEmpty ? "Sorry, I didn't get that." : raw,
                                        actions: [Action.none])
                    completion(.success(PlanResult(plan: fallback, screenshot: screenshot)))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    // MARK: - Prompt

    static func buildPrompt(transcript: String, screenshot: ScreenshotResult?) -> String {
        var screenBlock = ""
        if let s = screenshot {
            screenBlock = """

            A screenshot of the user's screen (just captured, \(s.pixelWidth)x\(s.pixelHeight) pixels) \
            is at \(s.path). Use the Read tool to view it ONLY if the request refers to what's on screen \
            (e.g. "click the…", "where is…", "what's this", "summarize this"). For point/click actions, \
            give x,y in that image's pixel coordinates.
            """
        }

        return """
        You are the planner for a macOS voice assistant. The user just spoke a command. \
        Decide what to SAY back (one short sentence, spoken aloud) and what ACTIONS to perform. \
        Output ONLY a single minified JSON object — no markdown fences, no commentary.

        Schema: {"say": string, "actions": [Action, ...]}
        Action types:
        - {"type":"open_app","name":"<app display name, e.g. Spotify, Google Chrome>"}
        - {"type":"close_app","name":"<app display name>"}
        - {"type":"open_url","url":"https://..."}
        - {"type":"web_search","query":"...","site":"youtube|google|amazon|spotify|netflix|wikipedia|reddit|maps|null"}
        - {"type":"spotify","command":"play|pause|next|previous"}
        - {"type":"point","x":<num>,"y":<num>,"label":"<what it is>"}   // fly a cursor to a screen element
        - {"type":"annotate","shape":"arrow|box|circle|point","x":<num>,"y":<num>,"width":<num>,"height":<num>,"label":"<caption>"}  // draw guidance on screen
        - {"type":"click","x":<num>,"y":<num>,"label":"<what it is>"}   // move mouse there and click
        - {"type":"key","keys":"cmd+t"}                                  // press a keyboard shortcut
        - {"type":"type","text":"..."}                                   // type text
        - {"type":"timer","seconds":<num>,"label":"<e.g. 5 minutes>"}    // countdown timer
        - {"type":"none"}                                                // no action; just speak

        Rules:
        - "open/play X on <website>" means web_search with that site (e.g. "scout on youtube" -> web_search site youtube query scout).
        - "open/launch <app>" with no website means open_app.
        - Plain questions (facts, math, chat) -> actions:[{"type":"none"}] and put the full answer in "say". \
        You may rely on your own knowledge; keep "say" concise and speakable.
        - Only use point/click/key/type when the user is clearly asking to interact with the screen.
        - To TEACH or GUIDE ("how do I…", "show me where…", "walk me through…"), use one or more \
        annotate actions to draw on screen: a "box" or "circle" around the region (give width/height), \
        or an "arrow" pointing at it, each with a short label caption. You may combine several annotate \
        actions in one plan for a multi-part walkthrough. Put the spoken guidance in "say".
        - "set a timer for N minutes/seconds" -> timer action with seconds = the total in seconds.\(screenBlock)

        User said: "\(transcript)"
        """
    }

    // MARK: - JSON extraction

    static func parsePlan(from raw: String) -> Plan? {
        guard let jsonString = extractJSONObject(from: raw),
              let data = jsonString.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Plan.self, from: data)
    }

    /// Pulls the first balanced top-level {...} object out of arbitrary text,
    /// tolerating markdown fences or stray prose around it.
    static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }
}

extension Action {
    static var none: Action {
        // Build a "none" action by decoding a minimal JSON object.
        let data = "{\"type\":\"none\"}".data(using: .utf8)!
        return try! JSONDecoder().decode(Action.self, from: data)
    }

    /// A "type" action carrying literal text (used by dictation).
    static func typing(_ text: String) -> Action {
        let obj: [String: String] = ["type": "type", "text": text]
        let data = try! JSONSerialization.data(withJSONObject: obj)
        return try! JSONDecoder().decode(Action.self, from: data)
    }
}
