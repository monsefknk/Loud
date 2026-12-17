import AVFoundation
import XCTest
@testable import LoudKit

final class ReaderTests: XCTestCase {
    /// Writes EBU Tech 3341 case 1 (stereo 1 kHz at −23 dBFS, 20 s) with the given file settings.
    func writeTone(_ name: String, _ settings: [String: Any]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let rate = 48_000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let frames = AVAudioFrameCount(rate * 20)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let amplitude = pow(10.0, -23.0 / 20.0)
        for i in 0..<Int(frames) {
            let v = Float(amplitude * sin(2 * Double.pi * 1000 * Double(i) / rate))
            buffer.floatChannelData![0][i] = v
            buffer.floatChannelData![1][i] = v
        }
        let url = folder.appendingPathComponent(name)
        var all = settings
        all[AVSampleRateKey] = rate
        all[AVNumberOfChannelsKey] = 2
        // The file is finished when it's released, at the end of this scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: all)
            try file.write(from: buffer)
        }
        return url
    }

    func testWAV() async throws {
        let url = try writeTone("tone.wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false])
        let r = try await Reader.measure(url)
        XCTAssertEqual(try XCTUnwrap(r.integrated), -23, accuracy: 0.1)
        XCTAssertEqual(r.channels, 2)
        XCTAssertEqual(r.sampleRate, 48_000)
        XCTAssertEqual(r.duration, 20, accuracy: 0.01)
    }

    func testAAC() async throws {
        let url = try writeTone("tone.m4a", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 192_000])
        let r = try await Reader.measure(url)
        XCTAssertEqual(try XCTUnwrap(r.integrated), -23, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(r.truePeak), -23, accuracy: 0.3)
    }

    func testErrors() async throws {
        do {
            _ = try await Reader.measure(URL(fileURLWithPath: "/no/such/file.wav"))
            XCTFail("expected an error")
        } catch let error as LoudError {
            XCTAssertEqual(error, .missing("/no/such/file.wav"))
        }
        let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("not audio".utf8).write(to: text)
        addTeardownBlock { try? FileManager.default.removeItem(at: text) }
        do {
            _ = try await Reader.measure(text)
            XCTFail("expected an error")
        } catch {}
    }
}

final class TargetTests: XCTestCase {
    func report(_ integrated: Double, peak: Double) -> Report {
        Report(integrated: integrated, range: 5, truePeak: peak, samplePeak: peak, maxMomentary: integrated + 3,
               maxShortTerm: integrated + 1, duration: 60, sampleRate: 48_000, channels: 2)
    }

    func testNames() {
        XCTAssertEqual(Target.named("Spotify"), .spotify)
        XCTAssertEqual(Target.named("podcasts"), .podcasts)
        XCTAssertEqual(Target.named("-18")?.loudness, -18)
        XCTAssertEqual(Target.named("-16.5 LUFS")?.loudness, -16.5)
        XCTAssertNil(Target.named("loud"))
        XCTAssertNil(Target.named("14"), "a positive number isn't a loudness target")
    }

    func testPlatformsThatNormalizeOnlyCareAboutPeaks() throws {
        let quiet = try XCTUnwrap(Verdict(report(-20, peak: -6), .spotify))
        XCTAssertTrue(quiet.passes)
        XCTAssertEqual(quiet.gain, 6, accuracy: 1e-9)
        // Spotify asks for -2 dBTP from masters louder than -14 LUFS.
        XCTAssertFalse(try XCTUnwrap(Verdict(report(-9, peak: -1.5), .spotify)).passes)
        XCTAssertTrue(try XCTUnwrap(Verdict(report(-9, peak: -1.5), .youtube)).passes)
        XCTAssertTrue(try XCTUnwrap(Verdict(report(-15, peak: -1.5), .spotify)).passes)
    }

    func testDeliverySpecs() throws {
        XCTAssertTrue(try XCTUnwrap(Verdict(report(-16.8, peak: -2), .podcasts)).passes)
        XCTAssertFalse(try XCTUnwrap(Verdict(report(-17.5, peak: -2), .podcasts)).passes)
        XCTAssertFalse(try XCTUnwrap(Verdict(report(-16, peak: -0.5), .podcasts)).passes)
        XCTAssertTrue(try XCTUnwrap(Verdict(report(-23.1, peak: -3), .ebu)).passes)
        XCTAssertFalse(try XCTUnwrap(Verdict(report(-23.5, peak: -3), .ebu)).passes, "R 128 allows ±0.2 LU")
        let raise = try XCTUnwrap(Verdict(report(-20, peak: -2), .podcasts))
        XCTAssertEqual(try XCTUnwrap(raise.peakAfterGain), 2, accuracy: 1e-9)
        XCTAssertNil(Verdict(Report(duration: 1, sampleRate: 48_000, channels: 2), .spotify), "no reading for silence")
    }
}
