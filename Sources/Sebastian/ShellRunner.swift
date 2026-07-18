import Foundation

/// Runs a shell command (login shell, so PATH resolves tools like nmap/lsof)
/// and captures its output, with a timeout. Used by "shell_query" so Sebastian
/// can actually RUN a command and then speak the answer back.
enum ShellRunner {
    static func run(_ command: String, timeout: TimeInterval = 25, completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", command]
            var env = ProcessInfo.processInfo.environment
            let user = NSUserName()
            env["HOME"] = NSHomeDirectory(); env["USER"] = user; env["LOGNAME"] = user
            env["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
            proc.environment = env

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            do { try proc.run() } catch {
                completion("Failed to run command: \(error.localizedDescription)")
                return
            }

            // Enforce a timeout so a hung command can't wedge the assistant.
            let deadline = DispatchTime.now() + timeout
            DispatchQueue.global().asyncAfter(deadline: deadline) {
                if proc.isRunning { proc.terminate() }
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            var output = String(data: data, encoding: .utf8) ?? ""
            if output.count > 4000 { output = String(output.prefix(4000)) + "\n…(truncated)" }
            completion(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
