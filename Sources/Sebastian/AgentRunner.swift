import Foundation
import AppKit

/// Agent mode: given a goal, autonomously drives the Mac in a loop —
/// screenshot → ask Claude for the single next action → execute → repeat —
/// until Claude reports done, a step cap is hit, or the user aborts. This is
/// HeyClicky's "agent" capability, powered by Claude Pro via the CLI.
final class AgentRunner {

    struct Step: Decodable {
        let done: Bool
        let say: String
        let action: Action?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            done = (try? c.decode(Bool.self, forKey: .done)) ?? false
            say = (try? c.decode(String.self, forKey: .say)) ?? ""
            action = try? c.decode(Action.self, forKey: .action)
        }
        enum CodingKeys: String, CodingKey { case done, say, action }
    }

    private let executor: ActionExecutor
    private let maxSteps = 12
    private var cancelled = false
    private(set) var isRunning = false

    /// UI + speech callbacks (invoked on main).
    var onProgress: ((String) -> Void)?
    var onSpeak: ((String) -> Void)?
    var onFinish: (() -> Void)?

    init(executor: ActionExecutor) {
        self.executor = executor
    }

    func cancel() { cancelled = true }

    func run(task: String) {
        guard !isRunning else { return }
        guard ScreenCapture.hasPermission() else {
            main { self.onSpeak?("I need Screen Recording permission to run agent tasks.") ; self.onFinish?() }
            return
        }
        isRunning = true
        cancelled = false
        ClaudeBridge.log("AGENT start: \(task)")
        main { self.onSpeak?("On it. Working on: \(task)") }
        DispatchQueue.global(qos: .userInitiated).async { self.loop(task: task, history: [], step: 0) }
    }

    private func loop(task: String, history: [String], step: Int) {
        if cancelled { finish("Stopped.") ; return }
        if step >= maxSteps { finish("I've hit my step limit for this task.") ; return }

        ScreenCapture.captureMainDisplay { [weak self] maybeShot in
            guard let self = self else { return }
            guard let shot = maybeShot else {
                self.finish("I couldn't capture the screen — grant Screen Recording permission.") ; return
            }
            let prompt = Self.stepPrompt(task: task, history: history, step: step, shot: shot)
            self.runStep(prompt: prompt, shot: shot, task: task, history: history, step: step)
        }
    }

    private func runStep(prompt: String, shot: ScreenshotResult, task: String, history: [String], step: Int) {
        ClaudeBridge.shared.ask(prompt, usesScreenshot: true) { [weak self] result in
            guard let self = self else { return }
            try? FileManager.default.removeItem(atPath: shot.path)
            if self.cancelled { self.finish("Stopped.") ; return }

            switch result {
            case .failure(let err):
                self.finish("Agent error: \(err.localizedDescription)")
            case .success(let raw):
                guard let jsonStr = ClaudePlanner.extractJSONObject(from: raw),
                      let data = jsonStr.data(using: .utf8),
                      let stepResult = try? JSONDecoder().decode(Step.self, from: data) else {
                    self.finish("I got confused and stopped.")
                    return
                }

                if !stepResult.say.isEmpty {
                    self.main { self.onProgress?(stepResult.say) }
                }
                ClaudeBridge.log("AGENT step \(step): done=\(stepResult.done) act=\(stepResult.action?.type ?? "nil") say=\(stepResult.say.prefix(80))")

                if stepResult.done || stepResult.action == nil || stepResult.action?.type == "none" {
                    self.finish(stepResult.say.isEmpty ? "Done." : stepResult.say)
                    return
                }

                // Execute the action on the main thread, let the UI settle, loop.
                self.main { self.executor.execute([stepResult.action!], screenshot: shot) }
                let note = stepResult.action.map { Self.describe($0) } ?? "acted"
                var newHistory = history
                newHistory.append("step \(step): \(note)")
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.3) {
                    self.loop(task: task, history: newHistory, step: step + 1)
                }
            }
        }
    }

    private func finish(_ message: String) {
        isRunning = false
        main {
            if !message.isEmpty { self.onSpeak?(message) }
            self.onFinish?()
        }
        ClaudeBridge.log("AGENT finish: \(message)")
    }

    private func main(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }

    private static func describe(_ a: Action) -> String {
        switch a.type {
        case "click":    return "clicked \(a.label ?? "element")"
        case "type":     return "typed \"\(a.text ?? "")\""
        case "key":      return "pressed \(a.keys ?? "")"
        case "scroll":   return "scrolled"
        case "open_app": return "opened \(a.name ?? "")"
        case "open_url": return "opened \(a.url ?? "")"
        default:         return a.type
        }
    }

    private static func stepPrompt(task: String, history: [String], step: Int, shot: ScreenshotResult) -> String {
        let historyBlock = history.isEmpty ? "(none yet)" : history.joined(separator: "\n")
        return """
        You are an autonomous agent controlling a Mac to accomplish this goal:
        GOAL: \(task)

        A screenshot of the CURRENT screen (\(shot.pixelWidth)x\(shot.pixelHeight) px) is at \(shot.path). \
        Use the Read tool to look at it, then decide the SINGLE next action to move toward the goal.

        Actions so far:
        \(historyBlock)

        Output ONLY one minified JSON object: {"done": bool, "say": "<short progress note, spoken>", "action": Action}
        Action is one of:
        - {"type":"click","x":<num>,"y":<num>,"label":"<what>"}   // x,y in the screenshot's pixels
        - {"type":"type","text":"..."}
        - {"type":"key","keys":"cmd+t"}                            // or "return", "cmd+l", etc.
        - {"type":"scroll","x":0,"y":-300}                         // negative y scrolls down
        - {"type":"open_app","name":"Safari"}
        - {"type":"open_url","url":"https://..."}
        - {"type":"none"}                                          // when finished

        Rules:
        - Do exactly ONE action per turn. Prefer keyboard (cmd+l for address bar, return to submit) when reliable.
        - When the GOAL is fully achieved, set "done": true with action {"type":"none"}.
        - Keep "say" to one short sentence describing this step.
        - This is step \(step) of at most \(12).
        """
    }
}
