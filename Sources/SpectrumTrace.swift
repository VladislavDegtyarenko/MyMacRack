import SwiftUI

/** Keep the graph's gradients in Core Animation and update only their masks. */
struct SpectrumTrace: NSViewRepresentable {
    let rack: Rack
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> PlotView {
        let view = PlotView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: PlotView, context: Context) {
        view.scheme = scheme
        view.rack = rack
    }

    final class PlotView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        var scheme = ColorScheme.dark {
            didSet { if oldValue != scheme { rebuild() } }
        }
        weak var rack: Rack? {
            didSet {
                guard oldValue !== rack else { return }
                // Read the first frame outside SwiftUI's observation scope.
                DispatchQueue.main.async { [weak self] in self?.observeFrame() }
            }
        }

        private typealias Curve = (stroke: CAShapeLayer, fill: CAShapeLayer)
        private var curves = [Curve]()
        private var bands = [Float]()
        private var history = [[Float]]()
        private var plot = CGRect.zero
        private var points = [CGPoint]()

        /** Observe both values together after the rack finishes publishing a frame. */
        private func observeFrame() {
            guard let rack else { return }
            (bands, history) = withObservationTracking {
                let current = rack.session == nil && rack.spectrum.isEmpty ? SpectrumTrace.sample : rack.spectrum
                return (current, rack.spectrumLayers)
            } onChange: { [weak self, weak rack] in
                DispatchQueue.main.async {
                    guard let self, self.rack === rack else { return }
                    self.observeFrame()
                }
            }
            render()
        }

        override func layout() {
            super.layout()
            let next = OutputSpectrum.plot(in: bounds.size)
            if plot != next {
                plot = next
                rebuild()
            }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            rebuild()
        }

        /** Recreate the gradients only when their layout, screen scale or colors change. */
        private func rebuild() {
            layer?.sublayers = nil
            curves.removeAll()
            render()
        }

        /** Insert older traces underneath the live curve, with the fill over its own stroke. */
        private func makeCurve(depth: Int) -> Curve {
            let colors = scheme == .dark ? [
                Color(red: 0.455, green: 0.902, blue: 1),
                Color(red: 0.259, green: 0.949, blue: 0.741),
                Color(red: 0.710, green: 0.965, blue: 0.58)
            ] : [Color.teal, .accent(scheme), Color(red: 0.22, green: 0.52, blue: 0.18)]
            let glow = scheme == .dark ? Color(red: 0.192, green: 0.984, blue: 0.706) : Color.accent(scheme)

            /** Use the panel's backing scale for antialiased mask edges. */
            func gradient(_ colors: [Color], horizontal: Bool) -> CAShapeLayer {
                let gradient = CAGradientLayer()
                gradient.frame = bounds
                gradient.contentsScale = window?.backingScaleFactor ?? 1
                gradient.colors = colors.map { NSColor($0).cgColor }
                gradient.startPoint = CGPoint(x: plot.minX / bounds.width, y: plot.minY / bounds.height)
                gradient.endPoint = CGPoint(x: (horizontal ? plot.maxX : plot.minX) / bounds.width,
                                            y: (horizontal ? plot.minY : plot.maxY) / bounds.height)
                gradient.opacity = depth == 0 ? 1 : 0.41 - Float(depth) * 0.045
                let mask = CAShapeLayer()
                mask.frame = bounds
                mask.contentsScale = gradient.contentsScale
                gradient.mask = mask
                layer?.insertSublayer(gradient, at: 0)
                return mask
            }

            let fill = gradient([glow.opacity(0.54), glow.opacity(0.02)], horizontal: false)
            let stroke = gradient(colors, horizontal: true)
            stroke.fillColor = nil
            stroke.strokeColor = CGColor(gray: 1, alpha: 1)
            stroke.lineWidth = depth == 0 ? 1.65 : 0.85
            return (stroke, fill)
        }

        /** Submit all paths in one transaction without interpolating between measurements. */
        private func render() {
            guard !plot.isEmpty, !bounds.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            let hasSignal = bands.count > 1 && bands.contains { $0 > SpectrumAnalyzer.FLOOR_DB }
            let count = hasSignal ? history.count + 1 : 0
            if count < curves.count {
                layer?.sublayers = nil
                curves.removeAll()
            }

            let step = plot.width / CGFloat(SpectrumAnalyzer.BAND_COUNT)
            for depth in 0..<count {
                if depth == curves.count { curves.append(makeCurve(depth: depth)) }
                let frame = depth == 0 ? bands : history[depth - 1]
                if points.count != frame.count {
                    points = [CGPoint](repeating: .zero, count: frame.count)
                }
                let height = 1 - CGFloat(depth) * 6 / 88
                for index in frame.indices {
                    let y = OutputSpectrum.pointY(frame[index], plot: plot)
                    points[index] = CGPoint(x: plot.minX + (CGFloat(index) + 0.5) * step,
                                            y: plot.maxY - (plot.maxY - y) * height)
                }
                let path = CGMutablePath()
                path.addLines(between: points)
                curves[depth].stroke.path = path.copy()
                path.addLine(to: CGPoint(x: plot.minX + (CGFloat(frame.count) - 0.5) * step, y: plot.maxY))
                path.addLine(to: CGPoint(x: plot.minX + step * 0.5, y: plot.maxY))
                path.closeSubpath()
                curves[depth].fill.path = path
            }
        }
    }

    private static let sample = demo(phase: 0)

    /** Reproduce the Contour preview without audio capture. */
    static func demo(phase t: Double) -> [Float] {
        (0..<SpectrumAnalyzer.BAND_COUNT).map { band in
            let x = Double(band) / Double(SpectrumAnalyzer.BAND_COUNT - 1)
            let bass = 0.29 * exp(-pow(x - 0.19, 2) / 0.009)
            let ridge = 0.38 + bass + 0.13 * sin(x * 27 + t) + 0.075 * sin(52 * x - t * 2)
            let detail = 0.04 * sin(170 * x + 3 * t) + 0.028 * cos(311 * x - t * 4) + 0.019 * cos(610 * x + t * 2)
            let energy = (ridge + detail + 0.07 * sin(t * 4 + x * 12)) * (1 - 0.5 * x) * min(1, x * 15, (1 - x) * 12)
            return SpectrumAnalyzer.FLOOR_DB * Float(1 - min(1, max(0.02, energy) * 88 / 74))
        }
    }
}
