import Accelerate
import Foundation

/// Estimates the true (inter-sample) peak by oversampling, as in ITU-R BS.1770 Annex 2:
/// 4× below 96 kHz, 2× below 192 kHz, and the sample peak at higher rates.
///
/// The interpolation filter is a Hann-windowed sinc, 49 taps at the oversampled rate, split into
/// one 13-tap filter per output phase. Phase 0 passes the original samples through unchanged.
struct TruePeak {
    let factor: Int
    /// One filter per phase, reversed for `vDSP_conv` (which correlates).
    private let phases: [[Float]]
    private let taps: Int
    /// The last `taps - 1` samples of the previous block.
    private var history: [Float]
    private(set) var peak: Float = 0

    init(sampleRate: Double) {
        factor = sampleRate < 96_000 ? 4 : (sampleRate < 192_000 ? 2 : 1)
        let length = 49
        let centre = Double(length - 1) / 2
        var kernel: [Double] = []
        for j in 0..<length {
            let m = Double(j) - centre
            let x = m / Double(factor)
            var sinc = 1.0
            if abs(x) > 1e-9 { sinc = sin(Double.pi * x) / (Double.pi * x) }
            let window = 0.5 * (1 - cos(2 * Double.pi * Double(j) / Double(length - 1)))
            kernel.append(sinc * window)
        }
        let perPhase = (length + factor - 1) / factor
        var phases: [[Float]] = []
        for phase in 0..<factor {
            var filter: [Float] = []
            for m in 0..<perPhase {
                let j = m * factor + phase
                filter.append(j < length ? Float(kernel[j]) : 0)
            }
            phases.append(filter.reversed())
        }
        self.phases = phases
        taps = perPhase
        history = Array(repeating: 0, count: perPhase - 1)
    }

    mutating func process(_ samples: UnsafeBufferPointer<Float>) {
        let count = samples.count
        guard count > 0, let base = samples.baseAddress else { return }
        if factor == 1 {
            var block: Float = 0
            vDSP_maxmgv(base, 1, &block, vDSP_Length(count))
            peak = max(peak, block)
            return
        }
        let input = history + Array(samples)
        var output = [Float](repeating: 0, count: count)
        input.withUnsafeBufferPointer { inp in
            output.withUnsafeMutableBufferPointer { out in
                for filter in phases {
                    filter.withUnsafeBufferPointer { f in
                        vDSP_conv(inp.baseAddress!, 1, f.baseAddress!, 1, out.baseAddress!, 1, vDSP_Length(count), vDSP_Length(taps))
                    }
                    var block: Float = 0
                    vDSP_maxmgv(out.baseAddress!, 1, &block, vDSP_Length(count))
                    peak = max(peak, block)
                }
            }
        }
        history = Array(input.suffix(taps - 1))
    }
}
