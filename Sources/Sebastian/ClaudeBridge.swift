import Foundation

/// Bridges to the `claude` CLI in headless mode (`claude -p`), reusing whatever
/// login (Claude Pro/Max subscription or API key) Claude Code is already
/// configured with on this machine. No separate API key is entered here.
final class ClaudeBridge {
    static let shared = ClaudeBridge()

    private var resolvedPath: String?
    private let queue = DispatchQueue(label: "com.local.sebastian.claudebridge")

    /// Log file so failures are visible without a terminal.
    private static let logURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Logs/Sebastian.log")

    static func log(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        if let data = line.data(using: .utf8) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: logURL)
            }
        }
    }

    /// A complete-enough environment for `claude` to find its keychain
    /// credentials. A GUI app launched from Finder inherits only launchd's
    /// minimal environment, which can be missing USER/LOGNAME/HOME/TMPDIR —
    /// without those, claude reports "Not logged in" even though you're logged
    /// in. We set them explicitly so headless auth always works.
    private func claudeEnvironment(claudePath: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let user = NSUserName()
        env["HOME"] = NSHomeDirectory()
        env["USER"] = user
        env["LOGNAME"] = user
        env["TMPDIR"] = NSTemporaryDirectory()
        let claudeDir = (claudePath as NSString).deletingLastPathComponent
        let localBin = NSHomeDirectory() + "/.local/bin"
        var pathParts = [claudeDir, localBin, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        if let existing = env["PATH"], !existing.isEmpty { pathParts.append(existing) }
        env["PATH"] = pathParts.joined(separator: ":")
        return env
    }

    private func resolveClaudePath(completion: @escaping (String?) -> Void) {
        queue.async {
            if let p = self.resolvedPath {
                completion(p)
                return
            }
            // Try known locations directly first (a GUI app's PATH is minimal).
            let candidates = [
                NSHomeDirectory() + "/.local/bin/claude",
                "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude",
            ]
            for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
                self.resolvedPath = candidate
                ClaudeBridge.log("Resolved claude at \(candidate)")
                completion(candidate)
                return
            }
            // Fall back to a login shell lookup.
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", "command -v claude"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do { try proc.run() } catch { completion(nil); return }
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let path = path, !path.isEmpty {
                self.resolvedPath = path
                ClaudeBridge.log("Resolved claude via shell at \(path)")
            } else {
                ClaudeBridge.log("Could NOT resolve claude path")
            }
            completion(self.resolvedPath)
        }
    }

    /// Build/create tasks: runs claude in `workspace` with file-writing tools
    /// enabled so it can produce a deliverable (website, script, etc.).
    func build(prompt: String, workspace: URL, usesScreenshot: Bool, completion: @escaping (Result<String, Error>) -> Void) {
        resolveClaudePath { path in
            guard let path = path else {
                completion(.failure(NSError(domain: "ClaudeBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "claude CLI not found."])))
                return
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.environment = self.claudeEnvironment(claudePath: path)
            proc.currentDirectoryURL = workspace
            var tools = ["Write", "Edit", "Read"]
            if usesScreenshot { tools.append("Read") }
            proc.arguments = ["-p", prompt,
                              "--allowedTools", tools.joined(separator: ","),
                              "--add-dir", workspace.path]
            let outPipe = Pipe(); let errPipe = Pipe()
            proc.standardOutput = outPipe; proc.standardError = errPipe
            proc.terminationHandler = { p in
                let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if p.terminationStatus == 0 {
                    ClaudeBridge.log("BUILD OK: \(out.prefix(200))")
                    completion(.success(out.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    let detail = err.isEmpty ? out : err
                    ClaudeBridge.log("BUILD EXIT \(p.terminationStatus): \(detail.prefix(300))")
                    completion(.failure(NSError(domain: "ClaudeBridge", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(detail.prefix(120))])))
                }
            }
            do {
                ClaudeBridge.log("BUILD RUN in \(workspace.path)")
                try proc.run()
            } catch {
                completion(.failure(error))
            }
        }
    }

    /// - Parameter usesScreenshot: pass true when the prompt references an
    ///   on-disk screenshot path, so Claude is allowed to use the Read tool.
    func ask(_ prompt: String, usesScreenshot: Bool = false, completion: @escaping (Result<String, Error>) -> Void) {
        resolveClaudePath { path in
            guard let path = path else {
                let msg = "claude CLI not found. Install Claude Code and log in."
                ClaudeBridge.log("ERROR: \(msg)")
                completion(.failure(NSError(domain: "ClaudeBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])))
                return
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.environment = self.claudeEnvironment(claudePath: path)
            var tools = ["WebSearch", "WebFetch"]
            if usesScreenshot { tools.append("Read") }
            proc.arguments = ["-p", prompt, "--allowedTools", tools.joined(separator: ",")]

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            proc.terminationHandler = { p in
                let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if p.terminationStatus == 0 {
                    ClaudeBridge.log("OK (\(out.count) chars): \(out.prefix(200))")
                    completion(.success(out.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    let detail = err.isEmpty ? out : err
                    ClaudeBridge.log("EXIT \(p.terminationStatus): \(detail.prefix(300))")
                    completion(.failure(NSError(domain: "ClaudeBridge", code: Int(p.terminationStatus), userInfo: [
                        NSLocalizedDescriptionKey: detail.isEmpty ? "claude exited with status \(p.terminationStatus)" : String(detail.prefix(120))
                    ])))
                }
            }

            do {
                ClaudeBridge.log("RUN: \(path) -p <\(prompt.count) chars> tools=\(tools.joined(separator: ","))")
                try proc.run()
            } catch {
                ClaudeBridge.log("SPAWN FAIL: \(error.localizedDescription)")
                completion(.failure(error))
            }
        }
    }
}
