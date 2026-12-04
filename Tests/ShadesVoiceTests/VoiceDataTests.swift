import AVFoundation
import ShadesCore
@testable import ShadesVoice
import XCTest

private final class DataVoiceRecognizer: SpeechRecognizing {
    var finalText = "Um, push it to git hub, no, actually release it."
    private(set) var finishedSamples: [Float] = []
    private(set) var vocabulary: [String] = []

    func load(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func setVocabulary(_ words: [String]) async { vocabulary = words }

    func draft(_ samples: [Float]) async throws -> String { "" }

    func finish(_ samples: [Float]) async throws -> String {
        finishedSamples = samples
        return finalText
    }
}

private final class UnusedAudioSource: AudioSource {
    func prepare() throws {}
    func start(_ onSamples: @escaping ([Float]) -> Void) throws {}
    func stop() {}
}

final class VoiceDataTests: XCTestCase {
    private func makeWAV(seconds: Double, sampleRate: Double = 44_100, channels: AVAudioChannelCount = 2, amplitude: Float = 0.25) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-test-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            let data = try XCTUnwrap(buffer.floatChannelData?[channel])
            for index in 0..<Int(frames) {
                data[index] = amplitude * sinf(Float(index) * 2 * .pi * 440 / Float(sampleRate))
            }
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    private func makeM4A(seconds: Double, amplitude: Float = 0.25) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-test-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let sampleRate: Double = 48_000
        let inputFormat = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(frames) {
            channel[index] = amplitude * sinf(Float(index) * 2 * .pi * 440 / Float(sampleRate))
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    private func leftoverTempFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?
            .filter { $0.hasPrefix("shades-voice-") } ?? []
    }

    func testAudioDataDecoderResamplesWAVAndCleansTempFiles() async throws {
        let before = Set(leftoverTempFiles())
        let wav = try makeWAV(seconds: 0.6)
        let samples = try await AudioDataDecoder.decode(wav, contentType: "audio/wav")
        XCTAssertEqual(Double(samples.count) / AudioFormat.sampleRate, 0.6, accuracy: 0.05)
        let rms = sqrt(samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        XCTAssertGreaterThan(rms, 0.05)
        XCTAssertEqual(Set(leftoverTempFiles()).subtracting(before), [])
    }

    func testAudioDataDecoderDecodesM4A() async throws {
        let before = Set(leftoverTempFiles())
        let m4a = try makeM4A(seconds: 0.6)
        let samples = try await AudioDataDecoder.decode(m4a, contentType: "audio/mp4; codecs=mp4a.40.2")
        XCTAssertEqual(Double(samples.count) / AudioFormat.sampleRate, 0.6, accuracy: 0.12)
        let rms = sqrt(samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        XCTAssertGreaterThan(rms, 0.05)
        XCTAssertEqual(Set(leftoverTempFiles()).subtracting(before), [])
    }

    func testAudioDataDecoderRejectsEmptyAndCorruptBytesWithoutLeakingTempFiles() async {
        let before = Set(leftoverTempFiles())
        do {
            _ = try await AudioDataDecoder.decode(Data(), contentType: "audio/mp4")
            XCTFail("expected unreadableAudio")
        } catch VoiceError.unreadableAudio {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        do {
            _ = try await AudioDataDecoder.decode(Data("not audio bytes".utf8), contentType: "audio/mp4")
            XCTFail("expected unreadableAudio")
        } catch VoiceError.unreadableAudio {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertEqual(Set(leftoverTempFiles()).subtracting(before), [])
    }

    func testEngineTranscribeDataRequiresPreparedEngine() async throws {
        var options = ParakeetVoiceEngine.Options()
        options.useCleanupModel = false
        let engine = ParakeetVoiceEngine(source: UnusedAudioSource(), recognizer: DataVoiceRecognizer(), options: options)
        let wav = try makeWAV(seconds: 0.5)
        do {
            _ = try await engine.transcribe(audioData: wav, contentType: "audio/wav")
            XCTFail("expected notPrepared")
        } catch VoiceError.notPrepared {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testEngineTranscribeDataAppliesCleanupAndVocabulary() async throws {
        var options = ParakeetVoiceEngine.Options()
        options.useCleanupModel = false
        let recognizer = DataVoiceRecognizer()
        recognizer.finalText = "Um, push it to git hub."
        let engine = ParakeetVoiceEngine(source: UnusedAudioSource(), recognizer: recognizer, options: options)
        try await engine.prepare()
        await engine.applyVocabulary(["GitHub"])

        let wav = try makeWAV(seconds: 0.5)
        let transcript = try await engine.transcribe(audioData: wav, contentType: "audio/wav")
        XCTAssertEqual(transcript.raw, "Um, push it to git hub.")
        XCTAssertEqual(transcript.cleaned, "Push it to GitHub.")
        XCTAssertEqual(Double(recognizer.finishedSamples.count) / AudioFormat.sampleRate, 0.5, accuracy: 0.05)
    }

    func testEngineTranscribeDataSkipsSilenceAndTooShortClips() async throws {
        var options = ParakeetVoiceEngine.Options()
        options.useCleanupModel = false
        let recognizer = DataVoiceRecognizer()
        let engine = ParakeetVoiceEngine(source: UnusedAudioSource(), recognizer: recognizer, options: options)
        try await engine.prepare()

        let silent = try makeWAV(seconds: 0.5, amplitude: 0)
        let silentTranscript = try await engine.transcribe(audioData: silent, contentType: "audio/wav")
        XCTAssertEqual(silentTranscript.cleaned, "")
        XCTAssertTrue(recognizer.finishedSamples.isEmpty)

        let short = try makeWAV(seconds: 0.05, amplitude: 0.3)
        let shortTranscript = try await engine.transcribe(audioData: short, contentType: "audio/wav")
        XCTAssertEqual(shortTranscript.cleaned, "")
        XCTAssertTrue(recognizer.finishedSamples.isEmpty)
    }
}
