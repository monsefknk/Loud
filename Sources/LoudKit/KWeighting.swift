import Foundation

/// One second-order IIR section: y = b0·x + b1·x[-1] + b2·x[-2] − a1·y[-1] − a2·y[-2].
public struct Biquad: Sendable, Equatable {
    public var b0, b1, b2, a1, a2: Double

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }
}

/// The K-weighting filter of ITU-R BS.1770: a high shelf (+4 dB above about 1.5 kHz, for the head)
/// followed by a high-pass at about 38 Hz (the "RLB" curve).
///
/// BS.1770 lists the coefficients for 48 kHz only. These are designed for any sample rate from the
/// analog prototypes that reproduce them, as derived by Brecht De Man and used by libebur128:
/// at 48 kHz they match the published values to better than 1e-8.
public enum KWeighting {
    public static func shelf(sampleRate: Double) -> Biquad {
        let f0 = 1681.974450955533
        let gain = 3.999843853973347
        let q = 0.7071752369554196
        let k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10.0, gain / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let kk = k * k
        let a0 = 1.0 + k / q + kk
        let b0 = (vh + vb * k / q + kk) / a0
        let b1 = 2.0 * (kk - vh) / a0
        let b2 = (vh - vb * k / q + kk) / a0
        let a1 = 2.0 * (kk - 1.0) / a0
        let a2 = (1.0 - k / q + kk) / a0
        return Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    public static func highPass(sampleRate: Double) -> Biquad {
        let f0 = 38.13547087602444
        let q = 0.5003270373238773
        let k = tan(Double.pi * f0 / sampleRate)
        let kk = k * k
        let norm = 1.0 + k / q + kk
        let a1 = 2.0 * (kk - 1.0) / norm
        let a2 = (1.0 - k / q + kk) / norm
        return Biquad(b0: 1, b1: -2, b2: 1, a1: a1, a2: a2)
    }

    /// Mean square → loudness. The −0.691 makes a 997 Hz sine at 0 dBFS in one channel read −3.01 LUFS.
    @inlinable public static func loudness(_ meanSquare: Double) -> Double {
        -0.691 + 10.0 * log10(meanSquare)
    }

    /// Loudness → mean square.
    @inlinable public static func meanSquare(_ loudness: Double) -> Double {
        pow(10.0, (loudness + 0.691) / 10.0)
    }

    /// BS.1770 channel weights, by channel count: surrounds count 1.41 (+1.5 dB) and the LFE channel
    /// is left out. Mono, stereo, 3.0 (L R C), quad (L R Ls Rs), 5.0, 5.1 and 7.1 are recognised;
    /// any other layout weighs every channel equally.
    public static func weights(channels: Int) -> [Double] {
        switch channels {
        case 1: return [1]
        case 2: return [1, 1]
        case 3: return [1, 1, 1]
        case 4: return [1, 1, 1.41, 1.41]
        case 5: return [1, 1, 1, 1.41, 1.41]
        case 6: return [1, 1, 1, 0, 1.41, 1.41]
        case 8: return [1, 1, 1, 0, 1.41, 1.41, 1.41, 1.41]
        default: return Array(repeating: 1, count: max(channels, 0))
        }
    }
}
