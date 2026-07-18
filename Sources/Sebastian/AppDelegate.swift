import AppKit
import ApplicationServices
import AVFoundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let hotkey = HotkeyMonitor()
    private let speech = SpeechRecognizer()
    private let notch = NotchOverlay()
    private let synthesizer = AVSpeechSynthesizer()
    private let planner = ClaudePlanner()
    private let cursorOverlay = CursorOverlay()
    private lazy var executor = ActionExecutor(cursorOverlay: cursorOverlay)
    private lazy var agent = AgentRunner(executor: executor)
    private let builder = BuildRunner()
    private var isBusy = false
    private var currentMode: HotkeyMonitor.Mode = .command
    /// Rolling short-term memory of recent exchanges for follow-up context.
    private var history: [(user: String, assistant: String)] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        requestAccessibilityIfNeeded()
        nudgeScreenRecordingIfNeeded()
        startupSelfTest()
        synthesizer.delegate = self
        executor.speak = { [weak self] text in self?.speak(text) }
        agent.onProgress = { [weak self] text in self?.notch.setState(.message(text)) }
        agent.onSpeak = { [weak self] text in self?.speak(text) }
        agent.onFinish = { [weak self] in self?.isBusy = false }
        builder.onProgress = { [weak self] text in self?.notch.setState(.message(text)) }
        builder.onSpeak = { [weak self] text in self?.speak(text) }
        builder.onFinish = { [weak self] in self?.isBusy = false }

        speech.requestPermissions { granted in
            if !granted {
                self.notch.setState(.message("Mic / Speech permission not granted — enable Sebastian in System Settings > Privacy & Security, then restart."))
            }
        }

        hotkey.onPressStart = { [weak self] mode in self?.beginListening(mode: mode) }
        hotkey.onPressEnd = { [weak self] mode in self?.endListening(mode: mode) }
        hotkey.start()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.title = "S"
            button.toolTip = "Sebastian — hold Control+Option to talk"
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Sebastian", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Hold ⌃⌥ to talk · +⇧ to dictate", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Say “agent <task>” for autonomous tasks", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// On launch, fire a throwaway ScreenCaptureKit capture to trigger the
    /// modern "allow screen recording" prompt. If permission is still missing a
    /// moment later, open the settings pane and tell the user in the notch.
    /// At launch, log whether screen capture actually works end-to-end, so the
    /// permission state can be verified from the log without a voice command.
    private func startupSelfTest() {
        let ax = AXIsProcessTrusted()
        ClaudeBridge.log("STARTUP: hasScreenPermission=\(ScreenCapture.hasPermission()) hasAccessibility=\(ax)")
        if !ax {
            // Accessibility is required for clicks/keystrokes/typing/full-screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.notch.setState(.message("Enable Accessibility for Sebastian so it can click and type, then Quit & Reopen."))
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
        ScreenCapture.captureMainDisplay { shot in
            if let shot = shot {
                try? FileManager.default.removeItem(atPath: shot.path)
                ClaudeBridge.log("STARTUP CAPTURE: OK \(shot.pixelWidth)x\(shot.pixelHeight)")
            } else {
                ClaudeBridge.log("STARTUP CAPTURE: FAILED")
            }
        }
    }

    private func nudgeScreenRecordingIfNeeded() {
        guard !ScreenCapture.hasPermission() else { return }
        // Prompt exactly once at launch (not on every command).
        ScreenCapture.requestPermission()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, !ScreenCapture.hasPermission() else { return }
            self.notch.setState(.message("Enable Screen Recording for Sebastian in Settings, then Quit & Reopen."))
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private func requestAccessibilityIfNeeded() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func beginListening(mode: HotkeyMonitor.Mode) {
        // Holding the hotkey again always interrupts whatever it's saying.
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        // Pressing the hotkey while an agent task runs aborts it.
        if agent.isRunning {
            agent.cancel()
            notch.setState(.message("Stopping…"))
            return
        }
        guard !isBusy else { return }
        isBusy = true
        currentMode = mode
        notch.setState(.listening)
        speech.start()
    }

    private func endListening(mode: HotkeyMonitor.Mode) {
        guard isBusy else { return }
        notch.setState(.thinking)
        speech.stop { [weak self] transcript in
            guard let self = self else { return }
            guard let transcript = transcript, !transcript.isEmpty else {
                DispatchQueue.main.async {
                    self.notch.setState(.message("Didn't catch that — try again"))
                    self.isBusy = false
                }
                return
            }
            DispatchQueue.main.async {
                switch self.currentMode {
                case .dictation: self.dictate(transcript)
                case .command:   self.handle(transcript: transcript)
                }
            }
        }
    }

    /// Extracts the task from an agent trigger phrase, or nil if not an agent
    /// command. Accepts "agent …", "clicky agent …", "hey clicky agent …",
    /// "agent mode …".
    private func agentTask(from transcript: String) -> String? {
        var t = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        let triggers = ["clicky agent", "hey clicky agent", "agent mode", "agent"]
        for trig in triggers where lower.hasPrefix(trig) {
            t = String(t.dropFirst(trig.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,:"))
            return t.isEmpty ? nil : t
        }
        return nil
    }

    /// Dictation: type exactly what was said into the focused field. No LLM.
    private func dictate(_ transcript: String) {
        notch.setState(.idle)
        executor.execute([Action.typing(transcript)], screenshot: nil)
        isBusy = false
    }

    private func handle(transcript: String) {
        // 0) Agent mode: "agent <task>", "clicky agent <task>", "agent mode <task>".
        if let task = agentTask(from: transcript) {
            notch.setState(.thinking)
            agent.run(task: task)
            return
        }

        // 0b) Build mode: "make/build/create a website/app/…".
        if let task = BuildRunner.buildTask(from: transcript) {
            notch.setState(.thinking)
            builder.run(task: task)
            return
        }

        // 1) Instant fast-path for the dead-obvious commands (no LLM wait).
        if let plan = FastPath.plan(for: transcript) {
            DispatchQueue.main.async { self.run(plan: plan, screenshot: nil, transcript: transcript) }
            return
        }

        // 2) Everything else: let Claude think. Capture the screen so screen-
        //    grounded requests work — but only if permission is granted, so we
        //    never trigger the macOS prompt on a normal command.
        ScreenCapture.captureMainDisplay { [weak self] screenshot in
            guard let self = self else { return }
            self.planner.plan(transcript: transcript, screenshot: screenshot, history: self.history) { result in
                if let path = screenshot?.path {
                    try? FileManager.default.removeItem(atPath: path)
                }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let planResult):
                        self.run(plan: planResult.plan, screenshot: planResult.screenshot, transcript: transcript)
                    case .failure(let error):
                        self.notch.setState(.message("Error: \(error.localizedDescription)"))
                        self.isBusy = false
                    }
                }
            }
        }
    }

    private func run(plan: Plan, screenshot: ScreenshotResult?, transcript: String) {
        // shell_query: run the command, read its output, and SPEAK the answer.
        if let q = plan.actions.first(where: { $0.type == "shell_query" }), let cmd = q.text {
            if !plan.say.isEmpty { speak(plan.say) }
            ShellRunner.run(cmd) { [weak self] output in
                self?.summarizeAndSpeak(command: cmd, output: output, transcript: transcript)
            }
            return
        }

        executor.lastSpokenAnswer = plan.say
        executor.execute(plan.actions, screenshot: screenshot)
        if plan.say.isEmpty {
            notch.setState(.idle)
        } else {
            speak(plan.say)
            record(user: transcript, assistant: plan.say)
        }
        isBusy = false
    }

    /// Turns raw command output into one spoken sentence answering the request.
    private func summarizeAndSpeak(command: String, output: String, transcript: String) {
        DispatchQueue.main.async { self.notch.setState(.thinking) }
        let prompt = """
        The user asked: "\(transcript)"
        I ran this command: \(command)
        Its output was:
        \(output.isEmpty ? "(no output)" : output)

        Answer the user's request in ONE short, natural sentence suitable for being read aloud. \
        Do not mention the command or output format — just give the answer.
        """
        ClaudeBridge.shared.ask(prompt) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                let answer: String
                switch result {
                case .success(let a): answer = a.isEmpty ? "Done." : a
                case .failure:        answer = "I ran it, but couldn't read the result."
                }
                self.executor.lastSpokenAnswer = answer
                self.speak(answer)
                self.record(user: transcript, assistant: answer)
                self.isBusy = false
            }
        }
    }

    private func record(user: String, assistant: String) {
        history.append((user: user, assistant: assistant))
        if history.count > 6 { history.removeFirst(history.count - 6) }
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = VoicePicker.best
        // Slightly faster + natural pitch reads less robotic than the defaults.
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.0
        synthesizer.speak(utterance)
    }
}

extension AppDelegate: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        notch.setState(.speaking)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        notch.setState(.idle)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        notch.setState(.idle)
    }
}
