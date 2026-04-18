import Foundation
import Testing
@testable import VoiceInk

@MainActor
struct AppStateTests {
    @Test("Repeated key down does not stop push-to-talk")
    func repeatedKeyDownDoesNotStopPushToTalk() async {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts"
        )
        let audioCapture = MockAudioCapture()
        let liveProvider = MockLiveProvider()
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: audioCapture,
            makeLiveProvider: { _ in liveProvider }
        )

        sut.handleTypeAtCursorKeyDown()
        #expect(await waitUntil { sut.state == .recording })

        sut.handleTypeAtCursorKeyDown()
        await Task.yield()

        #expect(sut.state == .recording)
        #expect(liveProvider.disconnectCallCount == 0)
        #expect(audioCapture.stopCallCount == 0)

        sut.handleTypeAtCursorKeyUp()
        #expect(await waitUntil { sut.state == .idle })
    }

    @Test("Type at cursor enters recording, then returns to idle after stop")
    func typeAtCursorStartAndStopTransitions() async throws {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts"
        )
        let audioCapture = MockAudioCapture()
        let liveProvider = MockLiveProvider()
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: audioCapture,
            makeLiveProvider: { _ in liveProvider }
        )

        sut.handleTypeAtCursorKeyDown()
        #expect(await waitUntil { sut.state == .recording })

        #expect(sut.state == .recording)
        #expect(settings.outputMode == .typeAtCursor)
        #expect(liveProvider.connectLanguages == [.english])
        #expect(audioCapture.startCallCount == 1)

        sut.handleTypeAtCursorKeyUp()
        #expect(sut.state == .processing)

        #expect(await waitUntil { sut.state == .idle })

        #expect(sut.state == .idle)
        #expect(liveProvider.disconnectCallCount == 1)
        #expect(audioCapture.stopCallCount == 1)
    }

    @Test("Missing microphone requests permission and stays idle")
    func missingMicrophoneRequestsPermission() async {
        let permissions = MockPermissions(microphoneGranted: false, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .french,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts"
        )
        let audioCapture = MockAudioCapture()
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: audioCapture
        )

        sut.activateMode(.record)
        #expect(await waitUntil { permissions.requestMicrophoneCallCount == 1 })

        #expect(sut.state == .idle)
        #expect(permissions.requestMicrophoneCallCount == 1)
        #expect(audioCapture.startCallCount == 0)
    }

    @Test("Upload mode runs batch transcription and file output")
    func uploadModeProcessesSelectedFile() async throws {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .upload,
            transcriptSavePath: "/tmp/transcripts"
        )
        let selector = MockAudioFileSelector(selectedURL: URL(fileURLWithPath: "/tmp/source.m4a"))
        let batchProvider = MockBatchProvider(
            result: BatchTranscriptionResult(
                fullText: "Bonjour Salut",
                segments: [
                    SpeakerSegment(speaker: "Speaker 1", text: "Bonjour", startTime: 0, endTime: 1),
                    SpeakerSegment(speaker: "Speaker 2", text: "Salut", startTime: 1, endTime: 2)
                ],
                language: "fr",
                duration: 2
            )
        )
        let output = MockBatchOutput()
        var createdOutputPaths: [String] = []
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: MockAudioCapture(),
            audioFileSelector: selector,
            makeBatchProvider: { _ in batchProvider },
            makeTranscriptOutput: { path in
                createdOutputPaths.append(path)
                return output
            }
        )

        sut.transcribeFile()
        #expect(sut.state == .processing)

        #expect(await waitUntil { sut.state == .idle })

        #expect(sut.state == .idle)
        #expect(batchProvider.transcribeCalls.count == 1)
        #expect(batchProvider.transcribeCalls.first?.audioFileURL == selector.selectedURL)
        #expect(batchProvider.transcribeCalls.first?.language == .english)
        #expect(createdOutputPaths == ["/tmp/transcripts"])
        #expect(output.savedResults.count == 1)
        #expect(output.savedResults.first?.fullText == "Bonjour Salut")
    }

    @Test("Record mode archives audio when backup storage is enabled")
    func recordModeArchivesAudioWhenBackupEnabled() async throws {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts",
            audioBackupEnabled: true,
            audioBackupPath: "/tmp/recordings"
        )
        let audioCapture = MockAudioCapture()
        let batchProvider = MockBatchProvider(result: .empty)
        let output = MockBatchOutput()
        let backupStore = MockAudioBackupStore()
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: audioCapture,
            makeBatchProvider: { _ in batchProvider },
            makeTranscriptOutput: { _ in output },
            audioBackupStore: backupStore
        )

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .recording })

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .idle })

        #expect(audioCapture.savedURLs.count == 1)
        #expect(backupStore.archiveCalls.count == 1)
        #expect(backupStore.archiveCalls.first?.directoryPath == "/tmp/recordings")
        #expect(output.savedResults.count == 1)
    }

    @Test("Record mode skips audio archive when backup storage is disabled")
    func recordModeSkipsAudioArchiveWhenBackupDisabled() async throws {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts",
            audioBackupEnabled: false,
            audioBackupPath: "/tmp/recordings"
        )
        let audioCapture = MockAudioCapture()
        let backupStore = MockAudioBackupStore()
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: audioCapture,
            makeBatchProvider: { _ in MockBatchProvider(result: .empty) },
            makeTranscriptOutput: { _ in MockBatchOutput() },
            audioBackupStore: backupStore
        )

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .recording })

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .idle })

        #expect(audioCapture.savedURLs.count == 1)
        #expect(backupStore.archiveCalls.isEmpty)
    }

    @Test("Record mode still completes when backup storage fails")
    func recordModeContinuesWhenBackupFails() async throws {
        let permissions = MockPermissions(microphoneGranted: true, accessibilityGranted: true)
        let settings = MockSettings(
            mistralAPIKey: "mistral-key",
            gladiaAPIKey: "gladia-key",
            language: .english,
            outputMode: .record,
            transcriptSavePath: "/tmp/transcripts",
            audioBackupEnabled: true,
            audioBackupPath: "/tmp/recordings"
        )
        let batchProvider = MockBatchProvider(result: .empty)
        let output = MockBatchOutput()
        let backupStore = MockAudioBackupStore()
        backupStore.error = MockError.backupFailed
        let sut = makeAppState(
            permissions: permissions,
            settings: settings,
            audioCapture: MockAudioCapture(),
            makeBatchProvider: { _ in batchProvider },
            makeTranscriptOutput: { _ in output },
            audioBackupStore: backupStore
        )

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .recording })

        sut.activateMode(.record)
        #expect(await waitUntil { sut.state == .idle })

        #expect(backupStore.archiveCalls.count == 1)
        #expect(output.savedResults.count == 1)
        #expect(batchProvider.transcribeCalls.count == 1)
    }
}

@MainActor
private func makeAppState(
    permissions: MockPermissions,
    settings: MockSettings,
    audioCapture: MockAudioCapture,
    audioFileSelector: any AudioFileSelecting = MockAudioFileSelector(selectedURL: nil),
    makeLiveProvider: @escaping (String) -> any TranscriptionProvider = { _ in MockLiveProvider() },
    makeBatchProvider: @escaping (String) -> any BatchTranscriptionProvider = { _ in MockBatchProvider(result: .empty) },
    makeTranscriptOutput: @escaping (String) -> any BatchResultHandling = { _ in MockBatchOutput() },
    audioBackupStore: any AudioBackupStoring = MockAudioBackupStore()
) -> AppState {
    AppState(
        permissions: PermissionsChecker(),
        settings: .shared,
        permissionsChecker: permissions,
        settingsStore: settings,
        audioCapture: audioCapture,
        audioFileSelector: audioFileSelector,
        liveOutput: MockLiveOutput(),
        makeLiveProvider: makeLiveProvider,
        makeBatchProvider: makeBatchProvider,
        makeTranscriptOutput: makeTranscriptOutput,
        audioBackupStore: audioBackupStore,
        registerShortcuts: false
    )
}

private func waitUntil(
    _ condition: @escaping @MainActor () -> Bool,
    attempts: Int = 50,
    delay: Duration = .milliseconds(20)
) async -> Bool {
    for _ in 0..<attempts {
        if await MainActor.run(body: condition) {
            return true
        }
        try? await Task.sleep(for: delay)
    }
    return await MainActor.run(body: condition)
}

@MainActor
private final class MockPermissions: PermissionsChecking {
    var microphoneGranted: Bool
    var accessibilityGranted: Bool
    private(set) var requestMicrophoneCallCount = 0

    init(microphoneGranted: Bool, accessibilityGranted: Bool) {
        self.microphoneGranted = microphoneGranted
        self.accessibilityGranted = accessibilityGranted
    }

    func requestMicrophone() async {
        requestMicrophoneCallCount += 1
    }
}

@MainActor
private final class MockSettings: AppSettingsProviding {
    var mistralAPIKey: String
    var gladiaAPIKey: String
    var language: TranscriptionLanguage
    var outputMode: OutputMode
    var transcriptSavePath: String
    var audioBackupEnabled: Bool
    var audioBackupPath: String

    init(
        mistralAPIKey: String,
        gladiaAPIKey: String,
        language: TranscriptionLanguage,
        outputMode: OutputMode,
        transcriptSavePath: String,
        audioBackupEnabled: Bool = false,
        audioBackupPath: String = "/tmp/recordings"
    ) {
        self.mistralAPIKey = mistralAPIKey
        self.gladiaAPIKey = gladiaAPIKey
        self.language = language
        self.outputMode = outputMode
        self.transcriptSavePath = transcriptSavePath
        self.audioBackupEnabled = audioBackupEnabled
        self.audioBackupPath = audioBackupPath
    }
}

@MainActor
private final class MockAudioCapture: AudioCapturing {
    weak var delegate: AudioCaptureDelegate?
    var selectedDeviceID: UInt32?
    var startError: Error?
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var recordingToFileValues: [Bool] = []
    private(set) var clearWAVBufferCallCount = 0
    private(set) var savedURLs: [URL] = []

    func start() throws {
        startCallCount += 1
        if let startError {
            throw startError
        }
    }

    func stop() {
        stopCallCount += 1
    }

    func setRecordingToFile(_ value: Bool) {
        recordingToFileValues.append(value)
    }

    func clearWAVBuffer() {
        clearWAVBufferCallCount += 1
    }

    func saveToWAV(url: URL) throws {
        savedURLs.append(url)
    }
}

@MainActor
private final class MockLiveProvider: TranscriptionProvider {
    weak var delegate: TranscriptionProviderDelegate?
    private(set) var connectLanguages: [TranscriptionLanguage] = []
    private(set) var sentAudioChunks: [Data] = []
    private(set) var disconnectCallCount = 0

    func connect(language: TranscriptionLanguage) async throws {
        connectLanguages.append(language)
    }

    func sendAudio(_ pcmData: Data) async throws {
        sentAudioChunks.append(pcmData)
    }

    func disconnect() async {
        disconnectCallCount += 1
    }
}

private struct MockAudioFileSelector: AudioFileSelecting {
    let selectedURL: URL?

    func selectAudioFile() -> URL? {
        selectedURL
    }
}

private final class MockBatchProvider: BatchTranscriptionProvider, @unchecked Sendable {
    struct Call: Sendable {
        let audioFileURL: URL
        let language: TranscriptionLanguage?
    }

    var result: BatchTranscriptionResult
    private(set) var transcribeCalls: [Call] = []

    init(result: BatchTranscriptionResult) {
        self.result = result
    }

    func transcribe(audioFileURL: URL, language: TranscriptionLanguage?) async throws -> BatchTranscriptionResult {
        transcribeCalls.append(Call(audioFileURL: audioFileURL, language: language))
        return result
    }
}

private final class MockBatchOutput: BatchResultHandling, @unchecked Sendable {
    private(set) var savedResults: [BatchTranscriptionResult] = []

    func handleBatchResult(_ result: BatchTranscriptionResult) async throws {
        savedResults.append(result)
    }
}

private final class MockAudioBackupStore: AudioBackupStoring, @unchecked Sendable {
    struct Call: Sendable {
        let sourceURL: URL
        let directoryPath: String
    }

    var error: Error?
    private(set) var archiveCalls: [Call] = []

    @discardableResult
    func archiveRecording(at sourceURL: URL, in directoryPath: String) throws -> URL {
        archiveCalls.append(Call(sourceURL: sourceURL, directoryPath: directoryPath))
        if let error {
            throw error
        }
        return URL(fileURLWithPath: directoryPath).appendingPathComponent(sourceURL.lastPathComponent)
    }
}

private final class MockLiveOutput: OutputHandler, @unchecked Sendable {
    private(set) var handledTexts: [String] = []

    func handleTranscribedText(_ text: String) async throws {
        handledTexts.append(text)
    }

    func reset() {}
}

private extension BatchTranscriptionResult {
    static let empty = BatchTranscriptionResult(
        fullText: "",
        segments: [],
        language: "unknown",
        duration: 0
    )
}

private enum MockError: Error {
    case backupFailed
}
