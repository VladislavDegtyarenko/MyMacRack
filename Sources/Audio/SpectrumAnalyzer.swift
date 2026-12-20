import Accelerate
import Foundation

/** Measures stereo peak level by frequency on the audio control queue. */
final class SpectrumAnalyzer {
    static let FRAME_RATES = [5, 10, 20, 30, 60, 120]
    static let FFT_SIZES = [1024, 2048, 4096, 8192]
    static let DEFAULT_SIZE = Int(SPECTRUM_FRAMES)
    static let DEFAULT_FPS = 20
    static let BAND_COUNT = 144
    static let MIN_HZ = 20.0
    static let MAX_HZ = 20_000.0
    static let FLOOR_DB: Float = -96

    let frameCount: Int
    private let fftOrder: vDSP_Length
    private let fft: FFTSetup
    private let window: [Float]
    private lazy var scale: Float = 1 / pow(vDSP.sum(window), 2)
    private let edges = (0...BAND_COUNT).map { band in
        MIN_HZ * pow(MAX_HZ / MIN_HZ, Double(band) / Double(BAND_COUNT))
    }
    private var samples: [Float]
    private var left: [Float]
    private var right: [Float]
    private var power: [Float]
    private var bands = [Float]()
    private var lastFrameAt = -Double.infinity

    init?(frameCount: Int = SpectrumAnalyzer.DEFAULT_SIZE) {
        guard Self.FFT_SIZES.contains(frameCount) else { return nil }
        self.frameCount = frameCount
        fftOrder = vDSP_Length(frameCount.trailingZeroBitCount)
        guard let fft = vDSP_create_fftsetup(fftOrder, FFTRadix(kFFTRadix2)) else { return nil }
        self.fft = fft
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                             count: frameCount, isHalfWindow: false)
        samples = [Float](repeating: 0, count: frameCount * 2)
        left = [Float](repeating: 0, count: frameCount)
        right = [Float](repeating: 0, count: frameCount)
        power = [Float](repeating: 0, count: frameCount / 2 + 1)
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func reset() {
        bands = []
        lastFrameAt = -.infinity
    }

    /** Retain the last frame briefly when a hardware buffer spans several UI ticks. */
    func read(from bridge: OpaquePointer, rate: Double, now: TimeInterval) -> [Float] {
        guard bridgeReadSpectrum(bridge, &samples, UInt32(frameCount)) else {
            if now - lastFrameAt > max(0.3, 2 * Double(frameCount) / rate) {
                reset()
            }

            return bands
        }

        let release = Float(exp(-(now - lastFrameAt) / 0.18))
        guard vDSP.maximumMagnitude(samples) > 0 else {
            // Let the last visible peaks fall away without running another FFT.
            guard !bands.isEmpty else { return [] }
            bands = bands.map { Self.FLOOR_DB + ($0 - Self.FLOOR_DB) * release }
            lastFrameAt = now
            if (bands.max() ?? Self.FLOOR_DB) < Self.FLOOR_DB + 0.1 {
                reset()
            }

            return bands
        }

        transform()
        let binHz = rate / Double(frameCount)
        var next = [Float]()
        next.reserveCapacity(Self.BAND_COUNT)
        for band in 0..<Self.BAND_COUNT {
            let center = sqrt(edges[band] * edges[band + 1]) / binHz
            guard center <= Double(power.count - 1) else { break }
            let first = min(power.count - 1, max(1, Int(ceil(edges[band] / binHz))))
            let last = min(power.count - 1, Int(floor(edges[band + 1] / binHz)))
            let peak = first <= last ? power[first...last].max()! : interpolatedPower(at: center)
            let level = max(Self.FLOOR_DB, min(0, 10 * log10(peak)))
            let previous = band < bands.count ? bands[band] : level
            next.append(level + max(0, previous - level) * release)
        }

        bands = next
        lastFrameAt = now
        return next
    }

    /** One complex FFT carries both real channels. Mirrored bins give their mean power without phase cancellation. */
    private func transform() {
        let count = vDSP_Length(frameCount)
        samples.withUnsafeBufferPointer { input in
            let stereo = input.baseAddress!
            vDSP_vmul(stereo, 2, window, 1, &left, 1, count)
            vDSP_vmul(stereo + 1, 2, window, 1, &right, 1, count)
        }

        left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in
                var split = DSPSplitComplex(realp: left.baseAddress!, imagp: right.baseAddress!)
                vDSP_fft_zip(fft, &split, 1, fftOrder, FFTDirection(FFT_FORWARD))
            }
        }

        let scale = self.scale
        for bin in 1..<power.count {
            let mirror = frameCount - bin
            let a = left[bin] * left[bin] + right[bin] * right[bin]
            let b = left[mirror] * left[mirror] + right[mirror] * right[mirror]
            // A full-scale sine on both channels reads 0 dBFS, including the unpaired Nyquist bin.
            power[bin] = (a + b) * scale * (bin == mirror ? 0.25 : 1)
        }
    }

    /** Interpolate between bins where the logarithmic bands are narrower than the FFT resolution. */
    private func interpolatedPower(at bin: Double) -> Float {
        let lower = max(1, Int(bin))
        let upper = min(lower + 1, power.count - 1)
        let fraction = Float(max(0, bin - Double(lower)))
        return power[lower] + (power[upper] - power[lower]) * fraction
    }
}
