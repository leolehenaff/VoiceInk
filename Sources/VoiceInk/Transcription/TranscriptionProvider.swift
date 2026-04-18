import Foundation

// MARK: - Live streaming transcription

@MainActor
protocol TranscriptionProvider: AnyObject {
    var delegate: TranscriptionProviderDelegate? { get set }
    func connect(language: TranscriptionLanguage) async throws
    func sendAudio(_ pcmData: Data) async throws
    func disconnect() async
}

protocol TranscriptionProviderDelegate: AnyObject {
    func provider(_ provider: any TranscriptionProvider, didReceivePartial text: String)
    func provider(_ provider: any TranscriptionProvider, didFinalize text: String)
    func provider(_ provider: any TranscriptionProvider, didError error: Error)
}

// MARK: - Batch transcription (Phase 6)

struct SpeakerSegment {
    let speaker: String
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}

struct BatchTranscriptionResult {
    let fullText: String
    let segments: [SpeakerSegment]
    let language: String
    let duration: TimeInterval
}

protocol BatchTranscriptionProvider: AnyObject {
    func transcribe(audioFileURL: URL, language: TranscriptionLanguage?) async throws -> BatchTranscriptionResult
}

// MARK: - Shared

enum TranscriptionLanguage: String, CaseIterable, Sendable {
    case french = "fr"
    case english = "en"
    case auto = "auto"

    var displayName: String {
        switch self {
        case .french: "Français"
        case .english: "English"
        case .auto: "Auto-detect"
        }
    }
}
