import SwiftUI

/** Keep the scale and labels still while the three opacity ranges move. */
struct MeterBar: NSViewRepresentable {
    let rack: Rack
    let channel: Int
    let demo: MeterReading?

    static func fraction(_ db: Double) -> Double {
        db < -24 ? (db + 60) / 72 : 0.5 + (db + 24) / 48
    }

    func makeNSView(context: Context) -> Bar {
        Bar()
    }

    func updateNSView(_ view: Bar, context: Context) {
        view.configure(self, environment: context.environment)
    }

    final class Bar: NSView {
        private let bars = CALayer()
        private let gradient = CAGradientLayer()
        private let segments = CAShapeLayer()
        private let ranges = [CALayer(), CALayer(), CALayer()]
        private let marker = CALayer()
        private var source: MeterBar?
        private var reading = MeterReading()
        private var hold = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityValue() -> Any? {
            guard reading.maximum.isFinite else { return "Silent" }
            return String(format: "Maximum peak %.1f, RMS %.1f dBFS", reading.maximum, reading.rms)
        }

        func configure(_ source: MeterBar, environment: EnvironmentValues) {
            if self.source == nil {
                wantsLayer = true
                setAccessibilityElement(true)
                setAccessibilityRole(.levelIndicator)
                gradient.startPoint = CGPoint(x: 0, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 0.5)
                gradient.locations = [-9, -9, -3, -3, 0].map { NSNumber(value: fraction($0)) }
                let mask = CALayer()
                bars.mask = segments
                for (range, opacity) in zip(ranges, [1.0, 0.72]) {
                    range.backgroundColor = NSColor.black.cgColor
                    range.opacity = Float(opacity)
                    mask.addSublayer(range)
                }
                gradient.mask = mask
                bars.addSublayer(gradient)
                bars.addSublayer(ranges[2])
                ranges[2].opacity = 0.18
                layer?.addSublayer(bars)
                layer?.addSublayer(marker)
            }
            setAccessibilityLabel(source.channel == 0 ? "Left channel" : "Right channel")
            let scheme = environment.colorScheme
            let normal = scheme == .dark ? Color(red: 0.286, green: 0.894, blue: 0.73) : .accent(scheme)
            let high = scheme == .dark ? Color(red: 0.765, green: 0.933, blue: 0.537) : .orange
            gradient.colors = [normal, high, high, .orange, .red].map {
                $0.resolve(in: environment).cgColor
            }
            marker.backgroundColor = Color.primary.resolve(in: environment).cgColor
            ranges[2].backgroundColor = marker.backgroundColor
            let changed = self.source?.rack !== source.rack || self.source?.channel != source.channel
            self.source = source
            hold = source.rack.holdEnabled
            if changed {
                observeLevels()
            } else {
                updateRanges()
            }
        }

        private func observeLevels() {
            guard let source else { return }
            withObservationTracking {
                if source.rack.isPanelVisible {
                    reading = source.rack.levels[source.channel]
                }
            } onChange: { [weak self] in
                DispatchQueue.main.async { self?.observeLevels() }
            }
            if !source.rack.isPanelVisible { reading = source.rack.levels[source.channel] }
            updateRanges()
        }

        override func layout() {
            super.layout()
            bars.frame = bounds
            gradient.frame = bounds
            gradient.mask?.frame = bounds
            segments.frame = bounds
            let step = bounds.width / 68
            guard step > 1.0, bounds.height > 2 else { return }
            let path = CGMutablePath()
            for index in 0..<68 {
                path.addRect(CGRect(x: CGFloat(index) * step, y: 1, width: step - 1.0, height: bounds.height - 2))
            }
            segments.path = path
            updateRanges()
        }

        private func updateRanges() {
            if let demo = source?.demo { reading = demo }
            let step = bounds.width / 68
            let rms = ceil(max(0, min(1, fraction(reading.rms))) * 68)
            let peak = min(68, max(rms, floor(fraction(reading.peak) * 68) + 1))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let ends = [0, rms, peak, 68]
            for (index, range) in ranges.enumerated() {
                range.frame = CGRect(x: ends[index] * step, y: 0, width: (ends[index + 1] - ends[index]) * step, height: bounds.height)
            }
            marker.isHidden = !hold || reading.held < -60
            if !marker.isHidden {
                let x = min(bounds.width - 1.5, fraction(reading.held) * bounds.width)
                marker.frame = CGRect(x: x, y: 0, width: 1.5, height: bounds.height)
            }
            CATransaction.commit()
        }
    }
}
