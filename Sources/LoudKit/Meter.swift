import Foundation

/// The readings of one measurement. Loudness is in LUFS, ranges in LU, peaks in dBTP / dBFS.
/// A value is nil when there's nothing to measure: silence, or audio too short for the window.
public struct Report: Codable, Sendable, Equatable {
    /// Integrated (programme) loudness over the whole file, gated as in BS.1770.
    public var integrated: Double?
    /// Loudness range (EBU Tech 3342): how much the loudness varies, from the 10th to the 95th percentile.
    public var range: Double?
    /// The highest true (inter-sample) peak of any channel.
    public var truePeak: Double?
    /// The highest sample value of any channel.
    public var samplePeak: Double?
    /// The loudest 400 ms.
    public var maxMomentary: Double?
    /// The loudest 3 s.
    public var maxShortTerm: Double?
    public var duration: Double
    public var sampleRate: Double
    public var channels: Int
}

/// Measures loudness as ITU-R BS.1770-4 and EBU Tech 3341 / 3342 define it.
///
/// Audio goes through the K-weighting filter, then each channel's square is weighted and summed.
/// That energy is kept in 10 ms steps, which is enough to place every window: 400 ms gating blocks
/// every 100 ms for integrated loudness, 3 s windows every 100 ms for loudness range, and 400 ms /
/// 3 s windows every 10 ms for the maximum momentary and short-term loudness.
public final class Meter {
    public let sampleRate: Double
    public let channels: Int
    let weights: [Double]
    private var shelf: [Biquad]
    private var highPass: [Biquad]
    /// Filter state per channel: x1, x2, y1, y2 for each of the two sections.
    private var state: [Double]
    private var peaks: [TruePeak]
    private var samplePeak: Float = 0

    /// Frames in one 10 ms step.
    let stepFrames: Int
    /// Weighted energy (sum of weight × filtered sample²) per complete step.
    private(set) var steps: [Double] = []
    private var pendingEnergy = 0.0
    private var pendingFrames = 0
    private(set) var frames = 0

    // Scratch buffers, reused between calls.
    private var channelBuffer: [Float] = []
    private var energyBuffer: [Double] = []

    public init(sampleRate: Double, channels: Int, weights: [Double]? = nil) {
        precondition(sampleRate > 0 && channels > 0)
        self.sampleRate = sampleRate
        self.channels = channels
        self.weights = weights ?? KWeighting.weights(channels: channels)
        shelf = Array(repeating: KWeighting.shelf(sampleRate: sampleRate), count: channels)
        highPass = Array(repeating: KWeighting.highPass(sampleRate: sampleRate), count: channels)
        state = Array(repeating: 0, count: channels * 8)
        peaks = Array(repeating: TruePeak(sampleRate: sampleRate), count: channels)
        stepFrames = max(1, Int((sampleRate / 100).rounded()))
    }

    /// Adds interleaved 32-bit float samples (frame by frame, channel by channel).
    public func add(interleaved samples: UnsafePointer<Float>, frames count: Int) {
        guard count > 0 else { return }
        if channelBuffer.count < count {
            channelBuffer = Array(repeating: 0, count: count)
            energyBuffer = Array(repeating: 0, count: count)
        }
        for i in 0..<count { energyBuffer[i] = 0 }
        for c in 0..<channels {
            for i in 0..<count { channelBuffer[i] = samples[i * channels + c] }
            channelBuffer.withUnsafeBufferPointer { buffer in
                let block = UnsafeBufferPointer(rebasing: buffer[0..<count])
                peaks[c].process(block)
            }
            filter(channel: c, count: count)
        }
        accumulate(count)
    }

    /// Adds audio given as one array per channel (all the same length).
    public func add(planar: [[Float]]) {
        precondition(planar.count == channels)
        let count = planar.first?.count ?? 0
        var interleaved = [Float](repeating: 0, count: count * channels)
        for c in 0..<channels {
            for i in 0..<count { interleaved[i * channels + c] = planar[c][i] }
        }
        interleaved.withUnsafeBufferPointer { add(interleaved: $0.baseAddress!, frames: count) }
    }

    /// Runs one channel of `channelBuffer` through both filter sections and adds its weighted
    /// energy to `energyBuffer`.
    private func filter(channel c: Int, count: Int) {
        let weight = weights[c]
        let s = shelf[c], h = highPass[c]
        var sx1 = state[c * 8], sx2 = state[c * 8 + 1], sy1 = state[c * 8 + 2], sy2 = state[c * 8 + 3]
        var hx1 = state[c * 8 + 4], hx2 = state[c * 8 + 5], hy1 = state[c * 8 + 6], hy2 = state[c * 8 + 7]
        var peak = samplePeak
        channelBuffer.withUnsafeBufferPointer { input in
            energyBuffer.withUnsafeMutableBufferPointer { energy in
                for i in 0..<count {
                    let sample = input[i]
                    peak = max(peak, abs(sample))
                    let x = Double(sample)
                    var y = s.b0 * x + s.b1 * sx1 + s.b2 * sx2
                    y -= s.a1 * sy1 + s.a2 * sy2
                    sx2 = sx1
                    sx1 = x
                    sy2 = sy1
                    sy1 = y
                    var z = h.b0 * y + h.b1 * hx1 + h.b2 * hx2
                    z -= h.a1 * hy1 + h.a2 * hy2
                    hx2 = hx1
                    hx1 = y
                    hy2 = hy1
                    hy1 = z
                    energy[i] += weight * z * z
                }
            }
        }
        samplePeak = peak
        state.replaceSubrange(c * 8..<(c * 8 + 8), with: [sx1, sx2, sy1, sy2, hx1, hx2, hy1, hy2])
    }

    /// Folds per-frame energy into 10 ms steps.
    private func accumulate(_ count: Int) {
        for i in 0..<count {
            pendingEnergy += energyBuffer[i]
            pendingFrames += 1
            if pendingFrames == stepFrames {
                steps.append(pendingEnergy)
                pendingEnergy = 0
                pendingFrames = 0
            }
        }
        frames += count
    }

    public func finish() -> Report {
        // prefix[i] = energy of the first i steps
        var prefix = [Double](repeating: 0, count: steps.count + 1)
        for (i, e) in steps.enumerated() { prefix[i + 1] = prefix[i] + e }
        let n = steps.count

        /// Mean square of `length` steps starting at `start`; steps past the end count as silence.
        func meanSquare(_ start: Int, _ length: Int) -> Double {
            let end = min(start + length, n)
            let energy = end > start ? prefix[end] - prefix[start] : 0
            return energy / Double(length * stepFrames)
        }

        var result = Report(duration: Double(frames) / sampleRate, sampleRate: sampleRate, channels: channels)
        result.integrated = Meter.integrated(blocks: stride(from: 0, through: n - 40, by: 10).map { meanSquare($0, 40) })

        // Loudness range: 3 s windows every 100 ms, with 1.5 s of silence after the end (EBU Tech 3342).
        var shortTerm: [Double] = []
        var start = 0
        while start + 300 <= n + 150 {
            shortTerm.append(KWeighting.loudness(meanSquare(start, 300)))
            start += 10
        }
        result.range = Meter.range(shortTerm: shortTerm)

        // The loudest 400 ms and 3 s, in 10 ms steps.
        var momentary = -Double.infinity, short = -Double.infinity
        for start in stride(from: 0, through: n - 40, by: 1) { momentary = max(momentary, meanSquare(start, 40)) }
        for start in stride(from: 0, through: n - 300, by: 1) { short = max(short, meanSquare(start, 300)) }
        if momentary > 0 { result.maxMomentary = KWeighting.loudness(momentary) }
        if short > 0 { result.maxShortTerm = KWeighting.loudness(short) }

        let truePeak = peaks.map(\.peak).max() ?? 0
        if truePeak > 0 { result.truePeak = 20 * log10(Double(max(truePeak, samplePeak))) }
        if samplePeak > 0 { result.samplePeak = 20 * log10(Double(samplePeak)) }
        return result
    }

    /// Loudness of every window of `window` steps that fits inside the audio, `hop` steps apart.
    func series(window: Int, hop: Int) -> [Double] {
        var values: [Double] = []
        var energy = 0.0
        var start = 0
        while start + window <= steps.count {
            energy = 0
            for i in start..<(start + window) { energy += steps[i] }
            values.append(KWeighting.loudness(energy / Double(window * stepFrames)))
            start += hop
        }
        return values
    }

    /// BS.1770 gated loudness of 400 ms blocks (given as mean squares): first an absolute gate at
    /// −70 LUFS, then a relative gate 10 LU below the loudness of the blocks that passed.
    static func integrated(blocks: [Double]) -> Double? {
        let absolute = KWeighting.meanSquare(-70)
        let loud = blocks.filter { $0 > absolute }
        guard !loud.isEmpty else { return nil }
        let relative = loud.reduce(0, +) / Double(loud.count) * pow(10.0, -10.0 / 10.0)
        let gated = loud.filter { $0 > relative }
        guard !gated.isEmpty else { return nil }
        return KWeighting.loudness(gated.reduce(0, +) / Double(gated.count))
    }

    /// EBU Tech 3342 loudness range of short-term loudness values: an absolute gate at −70 LUFS,
    /// a relative gate 20 LU below their power mean, then the 95th minus the 10th percentile,
    /// with the percentiles picked as in the EBU's reference implementation.
    static func range(shortTerm: [Double]) -> Double? {
        let loud = shortTerm.filter { $0 >= -70 }
        guard !loud.isEmpty else { return nil }
        var power = 0.0
        for l in loud { power += pow(10.0, l / 10.0) }
        let threshold = 10 * log10(power / Double(loud.count)) - 20
        let gated = loud.filter { $0 >= threshold }.sorted()
        guard !gated.isEmpty else { return nil }
        let last = Double(gated.count - 1)
        let low = gated[Int((last * 0.10).rounded())]
        let high = gated[Int((last * 0.95).rounded())]
        return high - low
    }
}
