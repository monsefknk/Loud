import AVFoundation
import Foundation

public enum LoudError: Error, CustomStringConvertible, Equatable {
    case missing(String)
    case noAudio(String)
    case unreadable(String, String)

    public var description: String {
        switch self {
        case .missing(let path): return "\(path) doesn't exist"
        case .noAudio(let path): return "\(path) has no audio track"
        case .unreadable(let path, let reason): return "can't read \(path): \(reason)"
        }
    }
}

/// Decodes any file AVFoundation can open (WAV, AIFF, CAF, MP3, AAC/M4A, ALAC, FLAC, MOV, MP4…)
/// to 32-bit float and measures it. A video's first audio track is used.
public enum Reader {
    public static func measure(_ url: URL) async throws -> Report {
        guard FileManager.default.fileExists(atPath: url.path) else { throw LoudError.missing(url.path) }
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw LoudError.unreadable(url.path, error.localizedDescription)
        }
        guard let track = tracks.first else { throw LoudError.noAudio(url.path) }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw LoudError.unreadable(url.path, error.localizedDescription)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw LoudError.unreadable(url.path, "unsupported audio format") }
        reader.add(output)
        guard reader.startReading() else {
            throw LoudError.unreadable(url.path, reader.error?.localizedDescription ?? "unknown error")
        }

        var meter: Meter?
        while let buffer = output.copyNextSampleBuffer() {
            guard let format = CMSampleBufferGetFormatDescription(buffer),
                  let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
            let channels = Int(description.mChannelsPerFrame)
            guard channels > 0 else { continue }
            if meter == nil { meter = Meter(sampleRate: description.mSampleRate, channels: channels) }
            var blockBuffer: CMBlockBuffer?
            var list = AudioBufferList()
            let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                buffer, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size,
                blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer)
            guard status == noErr, let data = list.mBuffers.mData else { continue }
            let frames = Int(list.mBuffers.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            meter?.add(interleaved: data.assumingMemoryBound(to: Float.self), frames: frames)
        }
        if reader.status == .failed {
            throw LoudError.unreadable(url.path, reader.error?.localizedDescription ?? "decoding failed")
        }
        guard let meter else { throw LoudError.noAudio(url.path) }
        return meter.finish()
    }
}
