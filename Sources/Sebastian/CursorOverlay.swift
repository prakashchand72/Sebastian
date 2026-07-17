import AppKit

/// A full-screen, transparent, click-through overlay that draws guidance
/// annotations — pulsing points, arrows, boxes, circles, and text labels —
/// mimicking HeyClicky's "draws on your screen to guide you". Coordinates are
/// in screen points with a TOP-LEFT origin (the content view is flipped), so
/// callers can map screenshot pixels straight through by dividing by scale.
final class CursorOverlay {

    struct Annotation {
        enum Shape { case point, arrow, box, circle }
        let shape: Shape
        /// Target rect in screen top-left points. For point/arrow only origin
        /// (the tip) matters; width/height may be 0.
        let rect: CGRect
        let label: String?
    }

    private var window: NSWindow?
    private var clearWork: DispatchWorkItem?

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    /// Convenience for a single pulsing point (kept for existing callers). The
    /// point is in AppKit bottom-left screen coordinates.
    func point(at screenPointBottomLeft: NSPoint) {
        guard let screen = NSScreen.main else { return }
        let topLeftY = screen.frame.height - screenPointBottomLeft.y
        let ann = Annotation(shape: .point,
                             rect: CGRect(x: screenPointBottomLeft.x, y: topLeftY, width: 0, height: 0),
                             label: nil)
        show([ann])
    }

    /// Draws all annotations (top-left screen points), auto-clearing after a few
    /// seconds. Replaces any currently-shown set.
    func show(_ annotations: [Annotation]) {
        DispatchQueue.main.async { self.render(annotations) }
    }

    func clear() {
        DispatchQueue.main.async {
            self.window?.orderOut(nil)
            self.window = nil
        }
    }

    private func render(_ annotations: [Annotation]) {
        guard let screen = NSScreen.main else { return }
        clearWork?.cancel()

        let win: NSWindow
        if let existing = window {
            win = existing
        } else {
            win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            win.isOpaque = false
            win.backgroundColor = .clear
            win.level = .screenSaver
            win.ignoresMouseEvents = true
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            win.hasShadow = false
            let view = FlippedView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            win.contentView = view
            window = win
        }

        // Reset layers.
        win.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        win.setFrame(screen.frame, display: true)

        for ann in annotations {
            drawAnnotation(ann, in: win.contentView!)
        }
        win.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in self?.clear() }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func drawAnnotation(_ ann: CursorOverlay.Annotation, in view: NSView) {
        guard let host = view.layer else { return }
        let blue = NSColor.systemBlue

        switch ann.shape {
        case .point:
            let size: CGFloat = 56
            let ring = CAShapeLayer()
            let frame = CGRect(x: ann.rect.minX - size/2, y: ann.rect.minY - size/2, width: size, height: size)
            ring.frame = frame
            ring.path = CGPath(ellipseIn: CGRect(x: 4, y: 4, width: size-8, height: size-8), transform: nil)
            ring.fillColor = blue.withAlphaComponent(0.30).cgColor
            ring.strokeColor = blue.cgColor
            ring.lineWidth = 3
            ring.shadowColor = blue.cgColor
            ring.shadowRadius = 8
            ring.shadowOpacity = 0.9
            ring.shadowOffset = .zero
            host.addSublayer(ring)
            addPulse(to: ring)

        case .circle:
            let r = ann.rect
            let layer = CAShapeLayer()
            layer.frame = r
            layer.path = CGPath(ellipseIn: CGRect(origin: .zero, size: r.size), transform: nil)
            layer.fillColor = blue.withAlphaComponent(0.12).cgColor
            layer.strokeColor = blue.cgColor
            layer.lineWidth = 3.5
            layer.shadowColor = blue.cgColor
            layer.shadowRadius = 8; layer.shadowOpacity = 0.8; layer.shadowOffset = .zero
            host.addSublayer(layer)
            addPulse(to: layer)

        case .box:
            let r = ann.rect
            let layer = CAShapeLayer()
            layer.frame = r
            layer.path = CGPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerWidth: 8, cornerHeight: 8, transform: nil)
            layer.fillColor = blue.withAlphaComponent(0.10).cgColor
            layer.strokeColor = blue.cgColor
            layer.lineWidth = 3.5
            layer.shadowColor = blue.cgColor
            layer.shadowRadius = 8; layer.shadowOpacity = 0.8; layer.shadowOffset = .zero
            host.addSublayer(layer)
            addPulse(to: layer)

        case .arrow:
            // Arrow flying in from up-left toward the tip at rect origin.
            let tip = CGPoint(x: ann.rect.minX, y: ann.rect.minY)
            let tail = CGPoint(x: tip.x - 90, y: tip.y - 90)
            let path = CGMutablePath()
            path.move(to: tail)
            path.addLine(to: tip)
            // Arrowhead
            let angle = atan2(tip.y - tail.y, tip.x - tail.x)
            let headLen: CGFloat = 18
            let a1 = CGPoint(x: tip.x - headLen * cos(angle - .pi/7), y: tip.y - headLen * sin(angle - .pi/7))
            let a2 = CGPoint(x: tip.x - headLen * cos(angle + .pi/7), y: tip.y - headLen * sin(angle + .pi/7))
            path.move(to: tip); path.addLine(to: a1)
            path.move(to: tip); path.addLine(to: a2)
            let layer = CAShapeLayer()
            layer.frame = view.bounds
            layer.path = path
            layer.strokeColor = blue.cgColor
            layer.fillColor = NSColor.clear.cgColor
            layer.lineWidth = 5
            layer.lineCap = .round
            layer.shadowColor = blue.cgColor
            layer.shadowRadius = 6; layer.shadowOpacity = 0.9; layer.shadowOffset = .zero
            host.addSublayer(layer)
        }

        if let label = ann.label, !label.isEmpty {
            drawLabel(label, near: ann.rect, in: host, view: view)
        }
    }

    private func drawLabel(_ text: String, near rect: CGRect, in host: CALayer, view: NSView) {
        let font = NSFont.boldSystemFont(ofSize: 13)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let pad: CGFloat = 8
        let w = size.width + pad*2, h = size.height + pad
        var x = rect.minX
        var y = max(0, rect.minY - h - 8) // above the target
        x = min(max(0, x), view.bounds.width - w)
        y = min(max(0, y), view.bounds.height - h)

        let bg = CALayer()
        bg.frame = CGRect(x: x, y: y, width: w, height: h)
        bg.backgroundColor = NSColor.systemBlue.cgColor
        bg.cornerRadius = 7

        let tl = CATextLayer()
        tl.string = text
        tl.font = font
        tl.fontSize = 13
        tl.foregroundColor = NSColor.white.cgColor
        tl.alignmentMode = .center
        tl.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        tl.frame = CGRect(x: 0, y: (h - size.height)/2, width: w, height: size.height)
        bg.addSublayer(tl)
        host.addSublayer(bg)
    }

    private func addPulse(to layer: CALayer) {
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 0.85
        pulse.toValue = 1.12
        pulse.duration = 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        layer.add(pulse, forKey: "pulse")
    }
}
