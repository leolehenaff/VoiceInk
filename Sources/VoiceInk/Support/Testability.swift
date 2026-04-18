import AppKit
import Foundation
import UniformTypeIdentifiers

protocol DateProviding: Sendable {
    func now() -> Date
}

struct SystemDateProvider: DateProviding {
    func now() -> Date {
        Date()
    }
}

protocol OutputFileStoring: Sendable {
    func ensureDirectoryExists(at url: URL) throws
    func write(_ content: String, to url: URL) throws
}

struct DefaultOutputFileStore: OutputFileStoring {
    func ensureDirectoryExists(at url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func write(_ content: String, to url: URL) throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}

@MainActor
protocol PermissionsChecking: AnyObject {
    var microphoneGranted: Bool { get }
    var accessibilityGranted: Bool { get }
    func requestMicrophone() async
}

@MainActor
protocol AppSettingsProviding: AnyObject {
    var mistralAPIKey: String { get set }
    var gladiaAPIKey: String { get set }
    var language: TranscriptionLanguage { get set }
    var outputMode: OutputMode { get set }
    var transcriptSavePath: String { get set }
    var audioBackupEnabled: Bool { get set }
    var audioBackupPath: String { get set }
}

@MainActor
protocol AudioCapturing: AnyObject {
    var delegate: AudioCaptureDelegate? { get set }
    var selectedDeviceID: UInt32? { get set }
    func start() throws
    func stop()
    func setRecordingToFile(_ value: Bool)
    func clearWAVBuffer()
    func saveToWAV(url: URL) throws
}

@MainActor
protocol AudioFileSelecting {
    func selectAudioFile() -> URL?
}

struct OpenPanelAudioFileSelector: AudioFileSelecting {
    func selectAudioFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = false
        panel.prompt = "Transcribe"

        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

protocol HTTPSession: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPSession {}

protocol BatchResultHandling: Sendable {
    func handleBatchResult(_ result: BatchTranscriptionResult) async throws
}

protocol AudioBackupStoring: Sendable {
    @discardableResult
    func archiveRecording(at sourceURL: URL, in directoryPath: String) throws -> URL
}

protocol GladiaResultParsing: Sendable {
    func parseTranscriptionResult(from data: Data) throws -> BatchTranscriptionResult
}

struct GladiaResultParser: GladiaResultParsing {
    func parseTranscriptionResult(from data: Data) throws -> BatchTranscriptionResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GladiaError.invalidResponse("Result payload is not a JSON object")
        }
        return try parse(json)
    }

    private func parse(_ json: [String: Any]) throws -> BatchTranscriptionResult {
        guard let result = json["result"] as? [String: Any] else {
            throw GladiaError.invalidResponse("Missing result in response")
        }
        guard let transcription = result["transcription"] as? [String: Any] else {
            throw GladiaError.invalidResponse("Missing transcription in result")
        }

        let utterances = transcription["utterances"] as? [[String: Any]] ?? []
        let metadata = result["metadata"] as? [String: Any]
        let duration = metadata?["audio_duration"] as? Double ?? 0

        var fullText = ""
        var segments: [SpeakerSegment] = []

        for utterance in utterances {
            let speaker = utterance["speaker"] as? Int ?? 0
            let text = utterance["text"] as? String ?? ""
            let start = utterance["start"] as? Double ?? 0
            let end = utterance["end"] as? Double ?? 0

            segments.append(SpeakerSegment(
                speaker: "Speaker \(speaker + 1)",
                text: text,
                startTime: start,
                endTime: end
            ))

            if !fullText.isEmpty { fullText += " " }
            fullText += text
        }

        let detectedLanguage = utterances.first?["language"] as? String ?? "unknown"

        return BatchTranscriptionResult(
            fullText: fullText,
            segments: segments,
            language: detectedLanguage,
            duration: duration
        )
    }
}

extension PermissionsChecker: PermissionsChecking {}
extension SettingsManager: AppSettingsProviding {}
extension AudioCaptureService: AudioCapturing {}
