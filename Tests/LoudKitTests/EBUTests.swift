import XCTest
@testable import LoudKit

/// A test signal built from 1 kHz tones and silence, as in EBU Tech 3341 and 3342.
struct Signal {
    var rate: Double = 48_000
    var samples: [Float] = []

    /// A tone `dbfs` below full scale (peak level), continuing the phase of the one before.
    mutating func tone(_ seconds: Double, _ dbfs: Double, frequency: Double = 1000) {
        let count = Int((seconds * rate).rounded())
        let amplitude = pow(10.0, dbfs / 20.0)
        let start = samples.count
        samples.reserveCapacity(start + count)
        for i in 0..<count {
            let t = Double(start + i) / rate
            samples.append(Float(amplitude * sin(2 * Double.pi * frequency * t)))
        }
    }

    mutating func silence(_ seconds: Double) {
        samples += Array(repeating: 0, count: Int((seconds * rate).rounded()))
    }
}

func meter(_ channels: [[Float]], rate: Double = 48_000) -> Meter {
    let m = Meter(sampleRate: rate, channels: channels.count)
    m.add(planar: channels)
    return m
}

func stereo(_ signal: Signal) -> Report {
    meter([signal.samples, signal.samples], rate: signal.rate).finish()
}

/// The minimum-requirements tests of EBU Tech 3341 (Table 1), synthesized at 48 kHz.
final class Tech3341Tests: XCTestCase {
    func testCase1And2SteadyTones() throws {
        for level in [-23.0, -33.0] {
            var s = Signal()
            s.tone(20, level)
            let m = stereo(s)
            XCTAssertEqual(try XCTUnwrap(m.integrated), level, accuracy: 0.1)
            XCTAssertEqual(try XCTUnwrap(m.maxMomentary), level, accuracy: 0.1)
            XCTAssertEqual(try XCTUnwrap(m.maxShortTerm), level, accuracy: 0.1)
        }
    }

    func testCase3RelativeGate() throws {
        var s = Signal()
        s.tone(10, -36)
        s.tone(60, -23)
        s.tone(10, -36)
        XCTAssertEqual(try XCTUnwrap(stereo(s).integrated), -23, accuracy: 0.1)
    }

    func testCase4AbsoluteGate() throws {
        var s = Signal()
        s.tone(10, -72)
        s.tone(10, -36)
        s.tone(60, -23)
        s.tone(10, -36)
        s.tone(10, -72)
        XCTAssertEqual(try XCTUnwrap(stereo(s).integrated), -23, accuracy: 0.1)
    }

    func testCase5() throws {
        var s = Signal()
        s.tone(20, -26)
        s.tone(20.1, -20)
        s.tone(20, -26)
        XCTAssertEqual(try XCTUnwrap(stereo(s).integrated), -23, accuracy: 0.1)
    }

    func testCase6FiveChannels() throws {
        var front = Signal(), centre = Signal(), surround = Signal()
        front.tone(20, -28)
        centre.tone(20, -24)
        surround.tone(20, -30)
        // L R C Ls Rs
        let m = meter([front.samples, front.samples, centre.samples, surround.samples, surround.samples]).finish()
        XCTAssertEqual(try XCTUnwrap(m.integrated), -23, accuracy: 0.1)
    }

    func testCase9ShortTermIsConstant() {
        var s = Signal()
        for _ in 0..<5 {
            s.tone(1.34, -20)
            s.tone(1.66, -30)
        }
        // Every 3 s window that fits inside the signal, 10 ms apart.
        let values = meter([s.samples, s.samples]).series(window: 300, hop: 1)
        XCTAssertGreaterThan(values.count, 1000)
        for v in values { XCTAssertEqual(v, -23, accuracy: 0.1) }
    }

    func testCase10MaxShortTerm() throws {
        for i in [0, 1, 7, 13, 19] {
            var s = Signal()
            s.silence(Double(i) * 0.15)
            s.tone(3, -23)
            s.silence(1)
            XCTAssertEqual(try XCTUnwrap(stereo(s).maxShortTerm), -23, accuracy: 0.1, "segment \(i)")
        }
    }

    func testCase12MomentaryIsConstant() {
        var s = Signal()
        for _ in 0..<25 {
            s.tone(0.18, -20)
            s.tone(0.22, -30)
        }
        let values = meter([s.samples, s.samples]).series(window: 40, hop: 1)
        XCTAssertGreaterThan(values.count, 900)
        for v in values.dropFirst(60) { XCTAssertEqual(v, -23, accuracy: 0.1) }
    }

    func testCase13MaxMomentary() throws {
        for i in [0, 1, 5, 12, 19] {
            var s = Signal()
            s.silence(Double(i) * 0.02)
            s.tone(0.4, -23)
            s.silence(1)
            XCTAssertEqual(try XCTUnwrap(stereo(s).maxMomentary), -23, accuracy: 0.1, "segment \(i)")
        }
    }

    /// Cases 15 to 19: sines whose peaks fall between samples.
    func testTruePeak() throws {
        let cases: [(divisor: Double, amplitude: Double, phase: Double, expected: Double)] = [
            (4, 0.5, 0, -6), (4, 0.5, 45, -6), (6, 0.5, 60, -6), (8, 0.5, 67.5, -6), (4, 1.41, 45, 3),
        ]
        for c in cases {
            let rate = 48_000.0
            let count = Int(rate)
            let fade = Int(rate * 0.01)
            var samples: [Float] = []
            for i in 0..<count {
                var gain = 1.0
                if i < fade { gain = Double(i) / Double(fade) }
                if i >= count - fade { gain = Double(count - 1 - i) / Double(fade) }
                let angle = 2 * Double.pi * Double(i) / c.divisor + c.phase * Double.pi / 180
                samples.append(Float(gain * c.amplitude * sin(angle)))
            }
            let peak = try XCTUnwrap(meter([samples, samples]).finish().truePeak)
            XCTAssertLessThanOrEqual(peak, c.expected + 0.2, "fs/\(c.divisor) at \(c.phase)°")
            XCTAssertGreaterThanOrEqual(peak, c.expected - 0.4, "fs/\(c.divisor) at \(c.phase)°")
        }
    }
}

/// The minimum-requirements tests of EBU Tech 3342 (Table 1).
final class Tech3342Tests: XCTestCase {
    func testLoudnessRange() throws {
        let cases: [(levels: [Double], expected: Double)] = [
            ([-20, -30], 10), ([-20, -15], 5), ([-40, -20], 20), ([-50, -35, -20, -35, -50], 15),
        ]
        for c in cases {
            var s = Signal()
            for level in c.levels { s.tone(20, level) }
            XCTAssertEqual(try XCTUnwrap(stereo(s).range), c.expected, accuracy: 1, "\(c.levels)")
        }
    }
}

final class FilterTests: XCTestCase {
    /// The coefficients BS.1770 publishes for 48 kHz.
    func testCoefficientsMatchBS1770() {
        let shelf = KWeighting.shelf(sampleRate: 48_000)
        XCTAssertEqual(shelf.b0, 1.53512485958697, accuracy: 1e-8)
        XCTAssertEqual(shelf.b1, -2.69169618940638, accuracy: 1e-8)
        XCTAssertEqual(shelf.b2, 1.19839281085285, accuracy: 1e-8)
        XCTAssertEqual(shelf.a1, -1.69065929318241, accuracy: 1e-8)
        XCTAssertEqual(shelf.a2, 0.73248077421585, accuracy: 1e-8)
        let highPass = KWeighting.highPass(sampleRate: 48_000)
        XCTAssertEqual(highPass.a1, -1.99004745483398, accuracy: 1e-8)
        XCTAssertEqual(highPass.a2, 0.99007225036621, accuracy: 1e-8)
    }

    /// "A 0 dB FS 1 kHz sine wave in one channel reads −3.01 LUFS."
    func testFullScaleSineInOneChannel() throws {
        var s = Signal()
        s.tone(10, 0, frequency: 997)
        XCTAssertEqual(try XCTUnwrap(meter([s.samples]).finish().integrated), -3.01, accuracy: 0.02)
    }

    func testOtherSampleRates() throws {
        for rate in [44_100.0, 96_000, 32_000] {
            var s = Signal(rate: rate)
            s.tone(20, -23)
            let m = stereo(s)
            XCTAssertEqual(try XCTUnwrap(m.integrated), -23, accuracy: 0.1, "\(rate) Hz")
            XCTAssertEqual(try XCTUnwrap(m.truePeak), -23, accuracy: 0.1, "\(rate) Hz")
            XCTAssertEqual(m.duration, 20, accuracy: 0.001)
        }
    }

    func testSilenceAndShortAudio() throws {
        var silence = Signal()
        silence.silence(5)
        let quiet = stereo(silence)
        XCTAssertNil(quiet.integrated)
        XCTAssertNil(quiet.range)
        XCTAssertNil(quiet.truePeak)
        XCTAssertNil(quiet.maxMomentary)

        var blip = Signal()
        blip.tone(0.2, -6)
        let short = stereo(blip)
        XCTAssertNil(short.integrated, "shorter than one 400 ms block")
        XCTAssertEqual(try XCTUnwrap(short.truePeak), -6, accuracy: 0.1)
    }
}
