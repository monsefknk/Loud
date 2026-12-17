import Foundation

/// A loudness target: what a platform or standard normalises to, and its true-peak ceiling.
public struct Target: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    /// Integrated loudness, LUFS.
    public var loudness: Double
    /// How far from `loudness` a file may be and still pass `--check`, in LU.
    public var tolerance: Double
    /// The highest true peak allowed or recommended, dBTP.
    public var ceiling: Double
    /// Whether the platform publishes this number itself.
    public var official: Bool
    /// Whether the platform turns every file to this level on playback.
    public var normalizes: Bool
    public var source: String

    public static let spotify = Target(
        id: "spotify", name: "Spotify", loudness: -14, tolerance: 1, ceiling: -1, official: true, normalizes: true,
        source: "Spotify for Artists, “Loudness normalization”: tracks are adjusted to −14 LUFS; keep masters below −1 dBTP (−2 dBTP if louder than −14 LUFS)")
    public static let youtube = Target(
        id: "youtube", name: "YouTube", loudness: -14, tolerance: 1, ceiling: -1, official: false, normalizes: true,
        source: "YouTube doesn't publish a target; about −14 LUFS is the level commonly measured")
    public static let podcasts = Target(
        id: "podcasts", name: "Apple Podcasts", loudness: -16, tolerance: 1, ceiling: -1, official: true, normalizes: false,
        source: "Apple Podcasts audio requirements: around −16 LKFS ±1 dB, true peak no higher than −1 dBFS")
    public static let ebu = Target(
        id: "ebu", name: "EBU R 128", loudness: -23, tolerance: 0.2, ceiling: -1, official: true, normalizes: false,
        source: "EBU R 128 (2023): −23.0 LUFS, ±0.2 LU for measurement error (±1.0 LU where −23 isn't practical, as in live programmes); true peak ≤ −1 dBTP")

    public static let all: [Target] = [.spotify, .youtube, .podcasts, .ebu]

    /// A target by id ("spotify"), or a custom one from a number ("-16" or "-16 LUFS").
    public static func named(_ text: String) -> Target? {
        let key = text.lowercased()
        if let found = all.first(where: { $0.id == key }) { return found }
        let number = key.replacingOccurrences(of: "lufs", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(number), value < 0, value > -70 else { return nil }
        return Target(id: number, name: "\(number) LUFS", loudness: value, tolerance: 1, ceiling: -1, official: true,
                      normalizes: false, source: "Custom target")
    }

    /// The ceiling that applies to this measurement. Spotify asks for −2 dBTP from masters louder than −14 LUFS.
    public func ceiling(for m: Report) -> Double {
        if id == "spotify", let i = m.integrated, i > loudness { return -2 }
        return ceiling
    }
}

/// How a measurement compares with a target.
public struct Verdict: Codable, Sendable, Equatable {
    /// Integrated loudness minus the target, LU: positive means louder than the target.
    public var difference: Double
    /// The gain that would bring it to the target, dB.
    public var gain: Double
    /// The true peak after that gain.
    public var peakAfterGain: Double?
    public var loudnessOK: Bool
    public var peakOK: Bool
    public var passes: Bool { loudnessOK && peakOK }

    public init?(_ m: Report, _ target: Target) {
        guard let integrated = m.integrated else { return nil }
        let difference = integrated - target.loudness
        let gain = -difference
        self.difference = difference
        self.gain = gain
        if let peak = m.truePeak { peakAfterGain = peak + gain } else { peakAfterGain = nil }
        // A platform that normalises turns any level to its target, so only the peak matters there.
        loudnessOK = target.normalizes || abs(difference) <= target.tolerance + 1e-9
        peakOK = (m.truePeak ?? -Double.infinity) <= target.ceiling(for: m) + 1e-9
    }
}
