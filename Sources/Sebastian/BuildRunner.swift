import Foundation
import AppKit

/// Build mode: creative "make/build/create" tasks (a website, a script, a
/// document). Runs `claude` with file-writing tools in a fresh workspace under
/// ~/SebastianProjects, optionally referencing a screenshot of the current
/// screen ("make a website like THIS"), then opens the result.
final class BuildRunner {
    private(set) var isRunning = false
    var onProgress: ((String) -> Void)?
    var onSpeak: ((String) -> Void)?
    var onFinish: (() -> Void)?

    /// Detects a build/create request and returns the task, else nil.
    static func buildTask(from transcript: String) -> String? {
        let t = transcript.lowercased()
        let makeVerb = ["make", "build", "create", "generate", "design", "clone", "recreate", "replicate"]
            .contains { t.contains($0) }
        let artifact = ["website", "web site", "web page", "webpage", "landing page", "site ",
                        "app ", "web app", "html", "page for", "portfolio", "clone", "script",
                        "program", "game", "dashboard", "resume", "cv "]
            .contains { t.contains($0) }
        guard makeVerb && artifact else { return nil }
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func run(task: String) {
        guard !isRunning else { return }
        isRunning = true

        // Reference the current screen if the request says "this/similar/like".
        let wantsReference = ["this", "similar", "like that", "same as", "clone", "recreate", "replicate"]
            .contains { task.lowercased().contains($0) }
        if wantsReference {
            ScreenCapture.captureMainDisplay { [weak self] shot in
                DispatchQueue.main.async { self?.startBuild(task: task, screenshot: shot) }
            }
        } else {
            startBuild(task: task, screenshot: nil)
        }
    }

    private func startBuild(task: String, screenshot: ScreenshotResult?) {
        let workspace = makeWorkspace(for: task)
        onProgress?("Building…")
        onSpeak?("On it — building that now. This may take a minute.")
        ClaudeBridge.log("BUILD start: \(task) -> \(workspace.path) ref=\(screenshot != nil)")

        let prompt = Self.buildPrompt(task: task, screenshot: screenshot, workspace: workspace)
        ClaudeBridge.shared.build(prompt: prompt,
                                  workspace: workspace,
                                  usesScreenshot: screenshot != nil) { [weak self] result in
            if let path = screenshot?.path { try? FileManager.default.removeItem(atPath: path) }
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.isRunning = false
                switch result {
                case .failure(let err):
                    self.onSpeak?("Build failed: \(err.localizedDescription)")
                case .success:
                    self.openResult(in: workspace)
                    self.onSpeak?("Done. I've opened it for you.")
                }
                self.onFinish?()
            }
        }
    }

    private func makeWorkspace(for task: String) -> URL {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("SebastianProjects")
        let slug = task.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.prefix(4).joined(separator: "-")
        let stamp = Int(Date().timeIntervalSince1970)
        let dir = base.appendingPathComponent("\(slug.isEmpty ? "project" : slug)-\(stamp)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Opens the built result: index.html if present, otherwise the folder.
    private func openResult(in workspace: URL) {
        let index = workspace.appendingPathComponent("index.html")
        if FileManager.default.fileExists(atPath: index.path) {
            NSWorkspace.shared.open(index)
        } else {
            NSWorkspace.shared.open(workspace)
        }
    }

    private static func buildPrompt(task: String, screenshot: ScreenshotResult?, workspace: URL) -> String {
        var ref = ""
        if let s = screenshot {
            ref = """

            The user wants it to resemble what's on their screen right now. A screenshot \
            (\(s.pixelWidth)x\(s.pixelHeight) px) is at \(s.path) — use the Read tool to view it and \
            match its layout, colors, and style closely (do not copy any trademarked logos/text verbatim; \
            recreate the design).
            """
        }
        return """
        You are building a deliverable in the current working directory (\(workspace.path)).
        TASK: \(task)\(ref)

        Build it end to end using the Write/Edit tools, in ONE pass. For a website, produce a \
        self-contained index.html (inline CSS/JS) that opens directly in a browser with no build step. \
        Make it polished and complete — real content, responsive layout, no TODO placeholders. \
        Create any additional files you need in this directory.

        CRITICAL: Never ask for confirmation or offer follow-up edits. Make every decision yourself and \
        finish the whole thing now. Actually WRITE the file(s) — do not just describe them. When fully \
        done, reply with one short sentence naming what you built.
        """
    }
}
