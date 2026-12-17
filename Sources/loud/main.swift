import Foundation
import LoudKit

enum Loud { static let version = "0.1.0" }

let usage = """
loud \(Loud.version) · how loud is it, really?

USAGE
  loud <file>...                  Integrated loudness, loudness range, true peak and the loudest
                                  moments, and what Spotify, YouTube, Apple Podcasts and EBU R 128
                                  will make of it. Any audio or video file macOS can play.
  loud --check <target> <file>... Exit 1 unless every file is ready for the target:
                                  spotify, youtube, podcasts, ebu, or a level such as -16

OPTIONS
  --json        machine-readable output
  --no-color    plain text
  --version
"""

var files: [String] = []
var flags: Set<String> = []
var check: Target?
var arguments = Array(CommandLine.arguments.dropFirst())
let known: Set = ["--json", "--no-color", "--version", "-v", "--help", "-h"]
while !arguments.isEmpty {
    let arg = arguments.removeFirst()
    if arg == "--check" {
        guard let name = arguments.first else {
            Terminal.fail("--check needs a target: spotify, youtube, podcasts, ebu, or a level such as -16")
            exit(2)
        }
        arguments.removeFirst()
        guard let target = Target.named(name) else {
            Terminal.fail("unknown target \(name). Use spotify, youtube, podcasts, ebu, or a level such as -16")
            exit(2)
        }
        check = target
    } else if arg.hasPrefix("-") && arg != "-" {
        guard known.contains(arg) else {
            Terminal.fail("unknown option \(arg). Run 'loud --help' for the options.")
            exit(2)
        }
        flags.insert(arg)
    } else {
        files.append(arg)
    }
}

if flags.contains("--version") || flags.contains("-v") {
    Terminal.say("loud \(Loud.version)")
    exit(0)
}
if flags.contains("--help") || flags.contains("-h") {
    Terminal.say(usage)
    exit(0)
}
if files.isEmpty {
    Terminal.say(usage)
    exit(2)
}

let style = Style(on: Terminal.colorEnabled(disabled: flags.contains("--no-color") || flags.contains("--json")))
let targets = check.map { [$0] } ?? Target.all

/// Measures every file, several at a time, keeping the order they were given in.
func measureAll(_ paths: [String]) async -> [(path: String, result: Result<Report, Error>)] {
    await withTaskGroup(of: (Int, Result<Report, Error>).self) { group in
        for (i, path) in paths.enumerated() {
            group.addTask {
                do {
                    return (i, .success(try await Reader.measure(URL(fileURLWithPath: path))))
                } catch {
                    return (i, .failure(error))
                }
            }
        }
        var results: [(Int, Result<Report, Error>)] = []
        for await result in group { results.append(result) }
        return results.sorted { $0.0 < $1.0 }.map { (paths[$0.0], $0.1) }
    }
}

struct FileResult: Encodable {
    var file: String
    var report: Report
    var targets: [TargetResult]
}

struct TargetResult: Encodable {
    var target: Target
    var verdict: Verdict?
}

let results = await measureAll(files)
var measured: [(name: String, report: Report)] = []
var failed = false
for (path, result) in results {
    switch result {
    case .success(let report): measured.append(((path as NSString).lastPathComponent, report))
    case .failure(let error):
        Terminal.fail("\(error)")
        failed = true
    }
}

var notReady: [String] = []
if let check {
    for (name, report) in measured where Verdict(report, check)?.passes != true { notReady.append(name) }
}

if flags.contains("--json") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let payload = zip(results.filter { if case .success = $0.result { return true } else { return false } }, measured).map { pair in
        FileResult(file: pair.0.path, report: pair.1.report, targets: targets.map { TargetResult(target: $0, verdict: Verdict(pair.1.report, $0)) })
    }
    let value: Data?
    if payload.count == 1 { value = try? encoder.encode(payload[0]) } else { value = try? encoder.encode(payload) }
    if let value { Terminal.say(String(decoding: value, as: UTF8.self)) }
} else if measured.count == 1 {
    Terminal.say(Format.report(measured[0].name, measured[0].report, targets: targets, style: style))
} else if !measured.isEmpty {
    Terminal.say(Format.table(measured, check: check, style: style))
}

if let check, !flags.contains("--json"), !measured.isEmpty {
    Terminal.say("")
    if notReady.isEmpty {
        let subject = measured.count == 1 ? "Ready" : "All \(measured.count) files are ready"
        Terminal.say(style.green("✓") + " \(subject) for \(check.name).")
    } else if measured.count == 1 {
        Terminal.say(style.red("✗") + " Not ready for \(check.name).")
    } else {
        let verb = notReady.count == 1 ? "isn't" : "aren't"
        Terminal.say(style.red("✗") + " \(notReady.count) of \(measured.count) \(verb) ready for \(check.name): " + notReady.joined(separator: ", "))
    }
}
if failed { exit(2) }
exit(notReady.isEmpty ? 0 : 1)
