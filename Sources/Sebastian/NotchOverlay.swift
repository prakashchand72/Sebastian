import AppKit

/// A borderless overlay centered on the physical notch. Idle, it blends flush
/// with the notch. Active (listening/speaking) it grows WINGS to the left and
/// right of the notch — with live waveforms flanking both sides — and drops
/// slightly below, Dynamic-Island style.
final class NotchOverlay {
    enum State: Equatable {
        case idle
        case listening
        case thinking
        case speaking
        case message(String)
    }

    private let window: NSWindow
    private let view: NotchView
    private var hideWorkItem: DispatchWorkItem?

    /// Physical notch bounds; falls back to a slim virtual notch on Macs without one.
    private static func notchRect(on screen: NSScreen) -> NSRect {
        if #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let x = left.maxX
            let width = right.minX - left.maxX
            let height = screen.safeAreaInsets.top
            return NSRect(x: x, y: screen.frame.maxY - height, width: width, height: height)
        }
        let width: CGFloat = 180, height: CGFloat = 32
        return NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
    }

    private static let wingWidth: CGFloat = 150

    init() {
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let rect = Self.notchRect(on: screen)

        let win = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .statusBar
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let v = NotchView(frame: NSRect(origin: .zero, size: rect.size))
        v.notchGapWidth = rect.width
        win.contentView = v

        window = win
        view = v
        view.mode = .idleBlend
    }

    func setState(_ state: State) {
        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()
            self.window.orderFrontRegardless()
            guard let screen = NSScreen.main else { return }
            let notch = Self.notchRect(on: screen)
            self.view.notchGapWidth = notch.width

            switch state {
            case .idle:
                self.view.mode = .idleBlend
                self.resize(to: notch, on: screen)
            case .listening:
                self.view.mode = .listening
                self.resizeWinged(notch: notch, height: notch.height, on: screen)
            case .thinking:
                self.view.mode = .thinking
                self.resizeWinged(notch: notch, height: notch.height, on: screen)
            case .speaking:
                self.view.mode = .speaking
                self.resizeWinged(notch: notch, height: notch.height, on: screen)
            case .message(let text):
                self.view.mode = .message(text)
                let width = min(max(CGFloat(text.count) * 6.2 + 40, max(notch.width + 120, 280)), 620)
                let approxLines = ceil(CGFloat(text.count) * 6.2 / (width - 40))
                let height = max(64, min(170, 40 + approxLines * 20))
                self.resize(width: width, height: height, on: screen)
                self.scheduleAutoIdle()
            }
        }
    }

    private func scheduleAutoIdle() {
        let work = DispatchWorkItem { [weak self] in self?.setState(.idle) }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    /// Grows symmetrically: notch width + a wing on each side, dropping `height`
    /// below the top edge. Centered on the notch's horizontal center.
    private func resizeWinged(notch: NSRect, height: CGFloat, on screen: NSScreen) {
        let width = notch.width + Self.wingWidth * 2
        resize(width: width, height: height, on: screen, centerX: notch.midX)
    }

    private func resize(width: CGFloat, height: CGFloat, on screen: NSScreen, centerX: CGFloat? = nil) {
        let cx = centerX ?? Self.notchRect(on: screen).midX
        let rect = NSRect(x: cx - width / 2, y: screen.frame.maxY - height, width: width, height: height)
        resize(to: rect, on: screen)
    }

    private func resize(to rect: NSRect, on screen: NSScreen) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.42
            // Gentle spring-like overshoot for a premium feel.
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 1.35, 0.5, 1.0)
            window.animator().setFrame(rect, display: true)
        }
        view.frame = NSRect(origin: .zero, size: rect.size)
        view.needsLayout = true
    }
}
