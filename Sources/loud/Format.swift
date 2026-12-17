import Foundation
import LoudKit

/// One decimal, without a "-0.0".
func number(_ value: Double) -> String {
    var rounded: Double = (value * 10).rounded() / 10
    if rounded == 0 { rounded = 0 }  // turns -0.0 into 0.0
    return String(format: "%.1f", rounded)
}

func lufs(_ value: Double?) -> String { value.map { number($0) + " LUFS" } ?? "—" }
func lu(_ value: Double?) -> String { value.map { number($0) + " LU" } ?? "—" }
func dbtp(_ value: Double?) -> String {
    guard let value else { return "—" }
    let text = number(value)
    return (text.hasPrefix("-") || text == "0.0" ? text : "+" + text) + " dBTP"
}

/// A target level: "-14 LUFS", or "-16.5 LUFS" when it isn't whole.
func level(_ t: Target) -> String {
    if t.loudness == t.loudness.rounded() { return "\(Int(t.loudness)) LUFS" }
    return number(t.loudness) + " LUFS"
}

func clock(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

func layout(_ channels: Int) -> String {
    switch channels {
    case 1: return "mono"
    case 2: return "stereo"
    case 6: return "5.1"
    case 8: return "7.1"
    default: return "\(channels) channels"
    }
}

func rate(_ hz: Double) -> String { String(format: "%g kHz", hz / 1000) }

/// What a target means for this file, in a few words.
func judge(_ r: Report, _ t: Target) -> (level: Level, text: String) {
    guard let v = Verdict(r, t) else { return (.info, "no reading: the audio is silent or shorter than 0.4 s") }
    var level = Level.good
    var parts: [String] = []
    let amount = number(abs(v.difference))
    if t.normalizes {
        if v.difference > 0.5 {
            level = .info
            parts.append("turns it down \(amount) dB")
        } else if v.difference < -0.5 {
            level = .info
            parts.append("\(amount) dB below its level")
        } else {
            parts.append("on target")
        }
    } else if v.loudnessOK {
        parts.append("on target")
    } else {
        level = .bad
        parts.append("\(amount) dB too \(v.difference > 0 ? "loud" : "quiet")")
    }
    let ceiling = t.ceiling(for: r)
    if !v.peakOK, let peak = r.truePeak {
        level = max(level, t.normalizes ? .warning : .bad)
        parts.append("true peak \(dbtp(peak)) is above its \(dbtp(ceiling))")
    } else if !t.normalizes, !v.loudnessOK, v.gain > 0, let after = v.peakAfterGain, after > ceiling {
        parts.append("raising it \(amount) dB takes the true peak to \(dbtp(after)), so it needs a limiter")
    }
    return (level, parts.joined(separator: "; "))
}

enum Format {
    static func report(_ name: String, _ r: Report, targets: [Target], style st: Style) -> String {
        var lines: [String] = []
        let facts = [clock(r.duration), rate(r.sampleRate), layout(r.channels)].joined(separator: " · ")
        lines.append(st.bold(name) + st.dim(" · " + facts))
        lines.append("")

        var peakLevel = Level.good
        if let peak = r.truePeak, peak > -1 { peakLevel = peak > 0 ? .bad : .warning }
        let rows: [(String, String, String)] = [
            ("Integrated", lufs(r.integrated), "the whole file, as platforms measure it"),
            ("Loudness range", lu(r.range), "how much it varies (EBU Tech 3342)"),
            ("True peak", dbtp(r.truePeak), peakLevel == .good ? "highest point between samples" : "above -1 dBTP: may clip once encoded"),
            ("Loudest 3 s", lufs(r.maxShortTerm), ""),
            ("Loudest 0.4 s", lufs(r.maxMomentary), ""),
        ]
        for (i, row) in rows.enumerated() {
            var value = row.1.right(11)
            if i == 2 { value = st.tint(value, peakLevel) }
            if i == 0 { value = st.bold(value) }
            lines.append("  " + row.0.padded(16) + value + (row.2.isEmpty ? "" : "   " + st.dim(row.2)))
        }

        guard !targets.isEmpty else { return lines.joined(separator: "\n") }
        lines.append("")
        lines.append(st.bold("Targets"))
        var unofficial = false
        for t in targets {
            let verdict = judge(r, t)
            let shown = ((t.official ? "" : "≈") + level(t)).right(9)
            if !t.official { unofficial = true }
            lines.append("  " + st.mark(verdict.level) + " " + t.name.padded(16) + shown + "   " + st.tint(verdict.text, verdict.level))
        }
        if unofficial { lines.append(st.dim("  ≈ YouTube doesn't publish its target; -14 LUFS is the level commonly measured.")) }
        return lines.joined(separator: "\n")
    }

    static func table(_ rows: [(name: String, report: Report)], check: Target?, style st: Style) -> String {
        let nameWidth = min(36, max(6, rows.map(\.name.count).max() ?? 6) + 2)
        let markWidth = check == nil ? 0 : 2
        var header = String(repeating: " ", count: markWidth) + "File".padded(nameWidth) + "Length".right(8) + "Integrated".right(13) + "Range".right(9)
        header += "True peak".right(12) + "Loudest 3 s".right(13)
        var lines = [st.dim(header)]
        for row in rows {
            let r = row.report
            var peakLevel = Level.good
            if let peak = r.truePeak, peak > -1 { peakLevel = peak > 0 ? .bad : .warning }
            var line = ""
            if let check {
                let ready = Verdict(r, check)?.passes == true
                line = st.mark(ready ? .good : .bad) + " "
            }
            line += row.name.padded(nameWidth) + clock(r.duration).right(8) + lufs(r.integrated).right(13)
            line += lu(r.range).right(9) + st.tint(dbtp(r.truePeak).right(12), peakLevel) + lufs(r.maxShortTerm).right(13)
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
