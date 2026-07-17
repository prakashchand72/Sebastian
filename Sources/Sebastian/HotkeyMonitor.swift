import AppKit

/// Push-to-talk gesture monitor. Control+Option = command mode;
/// Control+Option+Shift = dictation mode. The mode is decided at press time and
/// reported on both edges so the app can route the transcript correctly.
final class HotkeyMonitor {
    enum Mode { case command, dictation }

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isDown = false
    private var activeMode: Mode = .command

    var onPressStart: ((Mode) -> Void)?
    var onPressEnd: ((Mode) -> Void)?

    private let baseFlags: NSEvent.ModifierFlags = [.control, .option]

    func start() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let active = flags.isSuperset(of: baseFlags)
        if active && !isDown {
            isDown = true
            activeMode = flags.contains(.shift) ? .dictation : .command
            onPressStart?(activeMode)
        } else if !active && isDown {
            isDown = false
            onPressEnd?(activeMode)
        }
    }
}
