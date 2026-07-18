import AppKit
import CoreGraphics
import Carbon.HIToolbox

/// Executes the actions in a Plan. Anything that touches the real screen
/// (click/point) maps from screenshot pixel coordinates to global display
/// coordinates using the captured screenshot's dimensions.
final class ActionExecutor {

    private let cursorOverlay: CursorOverlay
    /// Speaks a short confirmation (e.g. when a timer finishes).
    var speak: ((String) -> Void)?
    /// The assistant's last spoken answer, for the "copy that" action.
    var lastSpokenAnswer: String = ""

    private var timers: [Timer] = []

    init(cursorOverlay: CursorOverlay) {
        self.cursorOverlay = cursorOverlay
    }

    func execute(_ actions: [Action], screenshot: ScreenshotResult?) {
        // Batch all annotate actions so they render together (arrow + box +
        // label as one guidance layer).
        var annotations: [CursorOverlay.Annotation] = []
        var sequence: [Action] = []
        for action in actions {
            if action.type == "annotate", let s = screenshot,
               let ann = annotation(from: action, in: s) {
                annotations.append(ann)
            } else {
                sequence.append(action)
            }
        }
        if !annotations.isEmpty { cursorOverlay.show(annotations) }
        // Run the remaining actions in order, pausing after ones that need the
        // target app/window to become ready before the next step lands.
        runSequence(sequence, index: 0, screenshot: screenshot)
    }

    /// Executes actions one at a time, waiting an appropriate beat after each so
    /// that e.g. "open Terminal" finishes launching before the next "type"
    /// action is delivered to it.
    private func runSequence(_ actions: [Action], index: Int, screenshot: ScreenshotResult?) {
        guard index < actions.count else { return }
        let action = actions[index]
        execute(action, screenshot: screenshot)
        let delay = Self.postDelay(for: action.type)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.runSequence(actions, index: index + 1, screenshot: screenshot)
        }
    }

    private static func postDelay(for type: String) -> Double {
        switch type {
        case "open_app", "open_url": return 1.6   // wait for launch + focus
        case "run_terminal":         return 0.9
        case "close_app":            return 0.4
        case "click":                return 0.6
        case "key":                  return 0.35
        case "type":                 return 0.3
        default:                     return 0.1
        }
    }

    private func execute(_ action: Action, screenshot: ScreenshotResult?) {
        switch action.type {
        case "open_app":       if let n = action.name { openApp(n) }
        case "close_app":      if let n = action.name { closeApp(n) }
        case "open_url":       if let u = action.url { openURL(u) }
        case "web_search":     webSearch(query: action.query ?? "", site: action.site)
        case "spotify":        spotify(action.command ?? "play")
        case "point":          if let p = action.point, let s = screenshot { pointCursor(at: p, in: s) }
        case "click":          if let p = action.point, let s = screenshot { clickOnScreen(at: p, in: s) }
        case "key":            if let k = action.keys { pressKeys(k) }
        case "type":           if let t = action.text { typeText(t) }
        case "scroll":         scroll(dx: action.x ?? 0, dy: action.y ?? 0)
        case "run_terminal":   if let cmd = action.text { runInTerminal(cmd) }
        case "show_desktop":   hideAllApps()
        case "mission_control": missionControl()
        case "timer":          if let secs = action.seconds { startTimer(secs, label: action.label) }
        case "copy":           copyLastAnswer()
        case "none":           break
        default:               break
        }
    }

    // MARK: - Apps / URLs

    private func openApp(_ name: String) {
        if launch(appName: name) { return }
        if let resolved = InstalledApps.bestMatch(for: name) { _ = launch(appName: resolved) }
    }

    @discardableResult
    private func launch(appName: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", appName]
        do { try proc.run(); proc.waitUntilExit(); return proc.terminationStatus == 0 }
        catch { return false }
    }

    /// "Minimize everything" / "show desktop" — hides every visible app so the
    /// desktop is cleared. Uses System Events (needs Accessibility), which is
    /// reliable, unlike cmd+opt+m (which only minimizes the front app).
    private func hideAllApps() {
        let script = """
        tell application "System Events"
            set procs to (every process whose visible is true and background only is false)
            repeat with p in procs
                try
                    set visible of p to false
                end try
            end repeat
        end tell
        """
        runAppleScript(script)
    }

    private func missionControl() {
        // Mission Control key (F3 / key code 160) via System Events.
        runAppleScript("tell application \"System Events\" to key code 160")
    }

    /// Opens Terminal (if needed) and runs a command in it — visible to the
    /// user, so they always see what's being executed.
    private func runInTerminal(_ command: String) {
        let safe = command.replacingOccurrences(of: "\\", with: "\\\\")
                          .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(safe)"
        end tell
        """
        runAppleScript(script)
    }

    private func closeApp(_ name: String) {
        let target = (InstalledApps.bestMatch(for: name) ?? name).replacingOccurrences(of: "\"", with: "")
        runAppleScript("tell application \"\(target)\" to quit")
    }

    private func openURL(_ urlString: String) {
        var s = urlString
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }

    private static let siteTemplates: [String: (String) -> String] = [
        "youtube":   { "https://www.youtube.com/results?search_query=\($0)" },
        "google":    { "https://www.google.com/search?q=\($0)" },
        "amazon":    { "https://www.amazon.com/s?k=\($0)" },
        "spotify":   { "https://open.spotify.com/search/\($0)" },
        "netflix":   { "https://www.netflix.com/search?q=\($0)" },
        "wikipedia": { "https://en.wikipedia.org/w/index.php?search=\($0)" },
        "reddit":    { "https://www.reddit.com/search/?q=\($0)" },
        "maps":      { "https://www.google.com/maps/search/\($0)" },
    ]

    private func webSearch(query: String, site: String?) {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let builder = Self.siteTemplates[(site ?? "google").lowercased()] ?? Self.siteTemplates["google"]!
        if let url = URL(string: builder(encoded)) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Spotify

    private func spotify(_ command: String) {
        let verb: String
        switch command.lowercased() {
        case "pause":            verb = "pause"
        case "next":             verb = "next track"
        case "previous", "prev": verb = "previous track"
        default:                 verb = "play"
        }
        runAppleScript("tell application \"Spotify\" to \(verb)")
    }

    // MARK: - Screen pointing / clicking

    /// Converts an annotate action (screenshot-pixel coords) into a screen
    /// top-left-point annotation the overlay can draw.
    private func annotation(from action: Action, in shot: ScreenshotResult) -> CursorOverlay.Annotation? {
        guard let screen = NSScreen.main else { return nil }
        let scaleX = CGFloat(shot.pixelWidth) / screen.frame.width
        let scaleY = CGFloat(shot.pixelHeight) / screen.frame.height
        guard scaleX > 0, scaleY > 0 else { return nil }
        guard let x = action.x, let y = action.y else { return nil }

        let originX = CGFloat(x) / scaleX
        let originY = CGFloat(y) / scaleY   // top-left points (overlay view is flipped)
        let w = CGFloat(action.width ?? 0) / scaleX
        let h = CGFloat(action.height ?? 0) / scaleY

        let shape: CursorOverlay.Annotation.Shape
        switch (action.shape ?? "point").lowercased() {
        case "arrow":  shape = .arrow
        case "box":    shape = .box
        case "circle": shape = .circle
        default:       shape = .point
        }
        return CursorOverlay.Annotation(shape: shape,
                                        rect: CGRect(x: originX, y: originY, width: w, height: h),
                                        label: action.label)
    }

    private func pointCursor(at pixel: CGPoint, in shot: ScreenshotResult) {
        guard let screen = NSScreen.main else { return }
        let scaleX = CGFloat(shot.pixelWidth) / screen.frame.width
        let scaleY = CGFloat(shot.pixelHeight) / screen.frame.height
        guard scaleX > 0, scaleY > 0 else { return }
        // Cursor overlay uses bottom-left origin; screenshot is top-left origin.
        let p = NSPoint(x: pixel.x / scaleX, y: screen.frame.height - pixel.y / scaleY)
        cursorOverlay.point(at: p)
    }

    private func clickOnScreen(at pixel: CGPoint, in shot: ScreenshotResult) {
        guard let screen = NSScreen.main else { return }
        let scaleX = CGFloat(shot.pixelWidth) / screen.frame.width
        let scaleY = CGFloat(shot.pixelHeight) / screen.frame.height
        guard scaleX > 0, scaleY > 0 else { return }
        // CGEvent global coordinates use top-left origin in points.
        let global = CGPoint(x: pixel.x / scaleX, y: pixel.y / scaleY)

        // Show the cursor there first, then click shortly after so the user sees it.
        pointCursor(at: pixel, in: shot)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global, mouseButton: .left)
            move?.post(tap: .cghidEventTap)
            let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: global, mouseButton: .left)
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: global, mouseButton: .left)
            up?.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Keyboard

    private func pressKeys(_ combo: String) {
        let parts = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        var flags: CGEventFlags = []
        var keyCode: CGKeyCode?
        for part in parts {
            switch part {
            case "cmd", "command", "⌘":  flags.insert(.maskCommand)
            case "shift", "⇧":           flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control":      flags.insert(.maskControl)
            default:                     keyCode = Self.keyCode(for: part)
            }
        }
        guard let code = keyCode else { return }
        let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
        down?.flags = flags
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        up?.flags = flags
        up?.post(tap: .cghidEventTap)
    }

    /// Scrolls the view under the cursor. Positive dy scrolls up, negative down
    /// (line units). dx scrolls horizontally.
    private func scroll(dx: Double, dy: Double) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                            wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)
        event?.post(tap: .cghidEventTap)
    }

    private func typeText(_ text: String) {
        for scalar in text.unicodeScalars {
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
            var ch = UniChar(scalar.value & 0xFFFF)
            down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
            up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
            up?.post(tap: .cghidEventTap)
        }
    }

    private static func keyCode(for key: String) -> CGKeyCode? {
        let map: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
            "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return,
            "tab": kVK_Tab, "escape": kVK_Escape, "esc": kVK_Escape,
            "delete": kVK_Delete, "backspace": kVK_Delete,
            "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "up": kVK_UpArrow, "down": kVK_DownArrow,
        ]
        if let code = map[key] { return CGKeyCode(code) }
        return nil
    }

    // MARK: - Timer

    private func startTimer(_ seconds: Double, label: String?) {
        guard seconds > 0 else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            let what = label.map { " for \($0)" } ?? ""
            self?.speak?("Your timer\(what) is done.")
            NSSound(named: "Glass")?.play()
        }
        timers.append(timer)
    }

    // MARK: - Clipboard

    private func copyLastAnswer() {
        guard !lastSpokenAnswer.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastSpokenAnswer, forType: .string)
    }

    // MARK: - Helpers

    private func runAppleScript(_ script: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }
}
