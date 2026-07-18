import AppKit

/// Visual contents of the notch overlay. In waveform modes the bars are split
/// into two clusters that flank the central notch gap (left wing + right wing),
/// so the animation appears to grow out of both sides of the physical notch.
final class NotchView: NSView {
    enum Mode: Equatable {
        case idleBlend
        case listening
        case speaking
        case thinking
        case message(String)
    }

    var mode: Mode = .idleBlend { didSet { updateContents() } }
    /// Width of the physical notch, so we leave a matching gap in the middle.
    var notchGapWidth: CGFloat = 180

    private let background = NSView()
    private var barLayers: [CAShapeLayer] = []
    private let barsContainer = NSView()
    private var dotViews: [NSView] = []
    private let dotsContainer = NSView()
    private let textField = NSTextField(labelWithString: "")

    private var waveformTimer: Timer?
    private var phase: CGFloat = 0
    private let barsPerWing = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setupBackground()
        setupBars()
        setupDots()
        setupText()
        updateContents()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setupBackground() {
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.cgColor
        // Premium: a hairline top highlight + soft outer shadow so the pill
        // reads as a polished piece of glass extending the notch.
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        background.layer?.shadowColor = NSColor.black.cgColor
        background.layer?.shadowOpacity = 0.5
        background.layer?.shadowRadius = 10
        background.layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(background)
    }

    private func setupBars() {
        barsContainer.wantsLayer = true
        barsContainer.layer?.masksToBounds = false
        for _ in 0..<(barsPerWing * 2) {
            let bar = CAShapeLayer()
            barsContainer.layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        addSubview(barsContainer)
    }

    private func setupDots() {
        dotsContainer.wantsLayer = true
        for _ in 0..<3 {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            dot.layer?.cornerRadius = 4
            dotsContainer.addSubview(dot)
            dotViews.append(dot)
        }
        addSubview(dotsContainer)
    }

    private func setupText() {
        textField.textColor = .white
        textField.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        textField.lineBreakMode = .byWordWrapping
        textField.maximumNumberOfLines = 5
        textField.isEditable = false
        textField.isBezeled = false
        textField.isSelectable = false
        textField.drawsBackground = false
        textField.alignment = .center
        addSubview(textField)
    }

    override func layout() {
        super.layout()
        background.frame = bounds

        switch mode {
        case .idleBlend:
            background.layer?.cornerRadius = min(10, bounds.height / 2)
            background.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        default:
            background.layer?.cornerRadius = bounds.height > 60 ? 22 : bounds.height / 2
            background.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }

        switch mode {
        case .listening, .speaking: layoutWingBars()
        case .thinking: layoutDots()
        case .message: layoutText()
        case .idleBlend: break
        }
    }

    private let barWidth: CGFloat = 3
    private let barSpacing: CGFloat = 4

    /// Lays bars into the left wing [0, wingEnd] and right wing [gapEnd, width],
    /// leaving the physical-notch gap empty in the middle.
    private func layoutWingBars() {
        barsContainer.frame = bounds
        let gap = notchGapWidth
        let leftWingEnd = (bounds.width - gap) / 2
        let rightWingStart = leftWingEnd + gap
        let clusterWidth = CGFloat(barsPerWing) * barWidth + CGFloat(barsPerWing - 1) * barSpacing

        var x = max(6, (leftWingEnd - clusterWidth) / 2)
        for i in 0..<barsPerWing {
            barLayers[i].frame = CGRect(x: x, y: bounds.height/2 - 6, width: barWidth, height: 12)
            x += barWidth + barSpacing
        }
        x = rightWingStart + max(6, (bounds.width - rightWingStart - clusterWidth) / 2)
        for i in barsPerWing..<(barsPerWing*2) {
            barLayers[i].frame = CGRect(x: x, y: bounds.height/2 - 6, width: barWidth, height: 12)
            x += barWidth + barSpacing
        }
    }

    private func layoutDots() {
        let dotSize: CGFloat = 8, spacing: CGFloat = 8
        let gap = notchGapWidth
        let rightWingStart = (bounds.width - gap) / 2 + gap
        let total = CGFloat(dotViews.count) * dotSize + CGFloat(dotViews.count - 1) * spacing
        var x = rightWingStart + max(6, (bounds.width - rightWingStart - total) / 2)
        for dot in dotViews {
            dot.frame = NSRect(x: x, y: bounds.height/2 - dotSize/2, width: dotSize, height: dotSize)
            x += dotSize + spacing
        }
        dotsContainer.frame = bounds
    }

    private func layoutText() {
        textField.frame = bounds.insetBy(dx: 18, dy: 12)
    }

    private func updateContents() {
        barsContainer.isHidden = true
        dotsContainer.isHidden = true
        textField.isHidden = true
        dotViews.forEach { $0.layer?.removeAllAnimations() }
        stopWaveform()

        switch mode {
        case .idleBlend:
            break
        case .listening:
            barsContainer.isHidden = false
            startWaveform(low: NSColor(calibratedRed: 0.25, green: 0.55, blue: 1.0, alpha: 1),
                          high: NSColor(calibratedRed: 0.35, green: 0.95, blue: 1.0, alpha: 1))
        case .speaking:
            barsContainer.isHidden = false
            startWaveform(low: NSColor(calibratedRed: 0.65, green: 0.3, blue: 1.0, alpha: 1),
                          high: NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.75, alpha: 1))
        case .thinking:
            dotsContainer.isHidden = false
            animateDots()
        case .message(let text):
            textField.isHidden = false
            textField.stringValue = text
        }
        needsLayout = true
    }

    private func animateDots() {
        for (i, dot) in dotViews.enumerated() {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 0.2; anim.toValue = 1.0
            anim.duration = 0.5; anim.autoreverses = true; anim.repeatCount = .infinity
            anim.beginTime = CACurrentMediaTime() + Double(i) * 0.15
            dot.layer?.add(anim, forKey: "pulse")
        }
    }

    // MARK: - Waveform (mirrored across the notch gap)

    private func startWaveform(low: NSColor, high: NSColor) {
        phase = 0
        for (i, bar) in barLayers.enumerated() {
            let wing = i / barsPerWing
            let idxInWing = i % barsPerWing
            let t = CGFloat(idxInWing) / CGFloat(max(barsPerWing - 1, 1))
            let tt = wing == 0 ? t : (1 - t)   // brighten toward the notch on both sides
            let color = lerp(low, high, tt)
            bar.fillColor = color.cgColor
            bar.shadowColor = color.cgColor
            bar.shadowRadius = 6; bar.shadowOpacity = 0.85; bar.shadowOffset = .zero
        }
        waveformTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0/60.0, repeats: true) { [weak self] _ in self?.tickWaveform() }
        RunLoop.main.add(timer, forMode: .common)
        waveformTimer = timer
    }

    private func stopWaveform() {
        waveformTimer?.invalidate(); waveformTimer = nil
    }

    private func tickWaveform() {
        guard bounds.height > 0 else { return }
        phase += 0.16
        let mid = bounds.height / 2
        let maxHalf = max(mid - 7, 4)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in barLayers.enumerated() {
            let idxInWing = CGFloat(i % barsPerWing)
            let wave = sin(phase + idxInWing * 0.9) * 0.5 + sin(phase * 1.7 + idxInWing * 0.5) * 0.3
            let noise = CGFloat.random(in: -0.08...0.08)
            let level = max(0.08, min(1.0, 0.55 + wave * 0.5 + noise))
            let half = 3 + level * maxHalf
            var f = bar.frame
            f.origin.y = mid - half; f.size.height = half * 2
            bar.frame = f
            bar.path = CGPath(roundedRect: CGRect(origin: .zero, size: f.size),
                              cornerWidth: barWidth/2, cornerHeight: barWidth/2, transform: nil)
        }
        CATransaction.commit()
    }

    private func lerp(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        NSColor(calibratedRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t, alpha: 1)
    }
}
