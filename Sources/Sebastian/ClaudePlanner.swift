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

    func plan(transcript: String, screenshot: ScreenshotResult?, history: [(user: String, assistant: String)] = [], completion: @escaping (Result<PlanResult, Error>) -> Void) {
        let prompt = Self.buildPrompt(transcript: transcript, screenshot: screenshot, history: history)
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

    static func buildPrompt(transcript: String, screenshot: ScreenshotResult?, history: [(user: String, assistant: String)] = []) -> String {
        var screenBlock = ""
        if let s = screenshot {
            screenBlock = """

            A screenshot of the user's screen (just captured, \(s.pixelWidth)x\(s.pixelHeight) pixels) \
            is at \(s.path). Use the Read tool to view it ONLY if the request refers to what's on screen \
            (e.g. "click the…", "where is…", "what's this", "summarize this"). For point/click actions, \
            give x,y in that image's pixel coordinates.
            """
        }

        var historyBlock = ""
        if !history.isEmpty {
            let lines = history.suffix(5).map { "User: \($0.user)\nYou: \($0.assistant)" }.joined(separator: "\n")
            historyBlock = "\n\nRecent conversation (for context / follow-ups like \"and that one too\"):\n\(lines)"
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
        - {"type":"run_terminal","text":"<shell command>"}               // open Terminal and run a command (visible)
        - {"type":"shell_query","text":"<shell command>"}                // run a command, read its output, SPEAK the answer
        - {"type":"show_desktop"}                                        // minimize/hide ALL windows (show desktop)
        - {"type":"mission_control"}                                     // open Mission Control
        - {"type":"timer","seconds":<num>,"label":"<e.g. 5 minutes>"}    // countdown timer
        - {"type":"none"}                                                // no action; just speak

        You are a proactive computer assistant (like Jarvis). DO the thing — do not ask for confirmation. \
        Decompose compound requests into an ORDERED list of actions that runs end to end. The app inserts \
        the right pauses between steps (app launches settle before the next step), so just list them in order.

        Rules:
        - Compound commands: emit every step in order. E.g. "open terminal and run nmap on example.com" -> \
        [{"type":"run_terminal","text":"nmap example.com"}]. "open chrome then go to gmail" -> \
        [{"type":"open_app","name":"Google Chrome"},{"type":"open_url","url":"https://mail.google.com"}].
        - If the user wants an ANSWER that a command can produce ("what ports are open on localhost", \
        "what's my IP", "how much disk space is left", "is X running", "what's my battery") -> use \
        shell_query with the command (e.g. "lsof -nP -iTCP -sTCP:LISTEN"); Sebastian runs it, reads the \
        output, and speaks the answer. Put a brief "Checking…" style line in "say".
        - If the user just wants to RUN something in a visible terminal ("open terminal and run nmap…", \
        "start claude in the terminal") -> run_terminal with the exact command. To launch the Claude CLI, \
        run_terminal "claude".
        - "open/play X on <website>" -> web_search with that site.
        - "open/launch <app>" with no website -> open_app.
        - Plain questions (facts, math, chat) -> actions:[{"type":"none"}] with the full answer in "say".
        - Use point/click/key/type when interacting with the screen; annotate (box/circle/arrow + label) to \
        TEACH or GUIDE ("how do I…", "show me where…"). Combine several annotate actions for a walkthrough.
        - "minimize everything" / "show desktop" / "hide all windows" / "clear my screen" -> show_desktop \
        (one action; never emit raw key combos for this). "open mission control" / "show all windows" -> mission_control.
        - For a keyboard shortcut, emit ONE valid combo like "cmd+m" or "cmd+alt+m" — never chain multiple \
        letters like "cmd+alt+h+m".
        - "set a timer for N minutes/seconds" -> timer action with seconds = total in seconds.\(screenBlock)\(historyBlock)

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
