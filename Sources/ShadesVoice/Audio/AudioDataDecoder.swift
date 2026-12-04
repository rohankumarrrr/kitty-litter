import AVFoundation
import CoreMedia
import Foundation

public enum AudioDataDecoder {
    public static let maximumSeconds: TimeInterval = 125
    private static let maximumSamples = Int(maximumSeconds * AudioFormat.sampleRate)

    public static func decode(_ data: Data, contentType: String? = nil) async throws -> [Float] {
        guard !data.isEmpty else { throw VoiceError.unreadableAudio }
        let ext = fileExtension(for: contentType)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shades-voice-\(UUID().uuidString).\(ext)")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }

        if let samples = try? await readWithAssetReader(url), !samples.isEmpty {
            return samples
        }
        if let samples = try? FileAudioSource.load(url), !samples.isEmpty {
            return Array(samples.prefix(maximumSamples))
        }
        throw VoiceError.unreadableAudio
    }

    static func fileExtension(for contentType: String?) -> String {
        let base = contentType?
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        switch base {
        case "audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac", "video/mp4":
            return "m4a"
        case "audio/wav", "audio/x-wav", "audio/wave":
            return "wav"
        case "audio/caf", "audio/x-caf":
            return "caf"
        case "audio/mpeg", "audio/mp3":
            return "mp3"
        case "audio/ogg":
            return "ogg"
        case "audio/webm":
            return "webm"
        default:
            return "m4a"
        }
    }

    private static func readWithAssetReader(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw VoiceError.unreadableAudio }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: AudioFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VoiceError.unreadableAudio }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? VoiceError.unreadableAudio }

        var samples: [Float] = []
        samples.reserveCapacity(Int(4 * AudioFormat.sampleRate))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let byteCount = CMBlockBufferGetDataLength(block)
            let sampleCount = byteCount / MemoryLayout<Float>.size
            guard sampleCount > 0 else { continue }
            let remaining = maximumSamples - samples.count
            let takeCount = min(sampleCount, remaining)
            if takeCount > 0 {
                let takeBytes = takeCount * MemoryLayout<Float>.size
                var chunk = [Float](repeating: 0, count: takeCount)
                let status = chunk.withUnsafeMutableBytes { dest -> OSStatus in
                    guard let pointer = dest.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: takeBytes, destination: pointer)
                }
                if status == kCMBlockBufferNoErr {
                    samples.append(contentsOf: chunk)
                }
            }
            if samples.count >= maximumSamples {
                reader.cancelReading()
                break
            }
        }
        if reader.status == .failed {
            throw reader.error ?? VoiceError.unreadableAudio
        }
        return samples
    }
}
