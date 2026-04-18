import SwiftUI
import KeyboardShortcuts
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "AppState")

enum RecordingState: Equatable {
    case idle
    case recording
    case processing
    case error(String)

    var systemImage: String {
        switch self {
        case .idle: "waveform.circle"
        case .recording: "waveform.circle.fill"
        case .processing: "hourglass.circle"
        case .error: "exclamationmark.circle"
        }
    }

    var statusText: String {
        switch self {
        case .idle: "Idle"
        case .recording: "Recording…"
        case .processing: "Processing…"
        case .error(let msg): "Error: \(msg)"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var state: RecordingState = .idle
    @Published var currentTranscription: String = ""
    @Published var recordingDuration: TimeInterval = 0

    let permissions: PermissionsChecker
    let settings: SettingsManager
    let audioDevices = AudioDeviceManager()
    private let permissionsChecker: any PermissionsChecking
    private let settingsStore: any AppSettingsProviding
    private let audioCapture: any AudioCapturing
    private let audioFileSelector: any AudioFileSelecting
    private let liveOutput: any OutputHandler
    private let makeLiveProvider: (String) -> any TranscriptionProvider
    private let makeBatchProvider: (String) -> any BatchTranscriptionProvider
    private let makeTranscriptOutput: (String) -> any BatchResultHandling
    private let audioBackupStore: any AudioBackupStoring
    private var provider: (any TranscriptionProvider)?
    private var recordingStart: Date?
    private var timerTask: Task<Void, Never>?
    private var batchTask: Task<Void, Never>?
    private var processingTimeoutTask: Task<Void, Never>?
    private var pendingPushToTalkStop = false

    init(
        permissions: PermissionsChecker = PermissionsChecker(),
        settings: SettingsManager = .shared,
        permissionsChecker: (any PermissionsChecking)? = nil,
        settingsStore: (any AppSettingsProviding)? = nil,
        audioCapture: any AudioCapturing = AudioCaptureService(),
        audioFileSelector: any AudioFileSelecting = OpenPanelAudioFileSelector(),
        liveOutput: any OutputHandler = KeyboardOutput(),
        makeLiveProvider: @escaping (String) -> any TranscriptionProvider = { MistralProvider(apiKey: $0) },
        makeBatchProvider: @escaping (String) -> any BatchTranscriptionProvider = { GladiaProvider(apiKey: $0) },
        makeTranscriptOutput: @escaping (String) -> any BatchResultHandling = { FileOutput(savePath: $0) },
        audioBackupStore: any AudioBackupStoring = DefaultAudioBackupStore(),
        registerShortcuts: Bool = true
    ) {
        self.permissions = permissions
        self.settings = settings
        self.permissionsChecker = permissionsChecker ?? permissions
        self.settingsStore = settingsStore ?? settings
        self.audioCapture = audioCapture
        self.audioFileSelector = audioFileSelector
        self.liveOutput = liveOutput
        self.makeLiveProvider = makeLiveProvider
        self.makeBatchProvider = makeBatchProvider
        self.makeTranscriptOutput = makeTranscriptOutput
        self.audioBackupStore = audioBackupStore
        audioCapture.delegate = self
        if registerShortcuts {
            setupGlobalShortcut()
        }
    }

    private func setupGlobalShortcut() {
        // Type at cursor: push-to-talk (hold = record, release = stop)
        KeyboardShortcuts.onKeyDown(for: .typeAtCursor) { [weak self] in
            self?.handleTypeAtCursorKeyDown()
        }
        KeyboardShortcuts.onKeyUp(for: .typeAtCursor) { [weak self] in
            self?.handleTypeAtCursorKeyUp()
        }

        // Record: toggle (press to start, press to stop)
        KeyboardShortcuts.onKeyDown(for: .record) { [weak self] in
            self?.activateMode(.record)
        }

        // Upload: opens file picker
        KeyboardShortcuts.onKeyDown(for: .upload) { [weak self] in
            self?.activateMode(.upload)
        }
    }

    func activateMode(_ mode: OutputMode) {
        if mode == .upload {
            transcribeFile()
            return
        }

        // If already recording in this mode, stop
        if state == .recording && settingsStore.outputMode == mode {
            stopRecording()
            return
        }

        // If idle or error, switch mode and start
        switch state {
        case .idle:
            settingsStore.outputMode = mode
            startRecording()
        case .error:
            state = .idle
            settingsStore.outputMode = mode
            startRecording()
        default:
            break
        }
    }

    func handleTypeAtCursorKeyDown() {
        switch state {
        case .idle:
            settingsStore.outputMode = .typeAtCursor
            startRecording()
        case .error:
            state = .idle
            settingsStore.outputMode = .typeAtCursor
            startRecording()
        case .recording, .processing:
            break
        }
    }

    func handleTypeAtCursorKeyUp() {
        guard settingsStore.outputMode == .typeAtCursor else { return }

        if state == .recording {
            stopRecording()
        } else if provider != nil {
            // Connection still in progress — stop as soon as recording starts.
            pendingPushToTalkStop = true
        }
    }

    func toggleRecording() {
        switch state {
        case .idle:
            startRecording()
        case .recording:
            stopRecording()
        case .processing:
            break
        case .error:
            state = .idle
        }
    }

    func reset() {
        audioCapture.stop()
        stopTimer()
        currentTranscription = ""
        state = .idle
    }

    func cancelRecording() {
        audioCapture.stop()
        audioCapture.setRecordingToFile(false)
        audioCapture.clearWAVBuffer()
        stopTimer()
        provider = nil
        currentTranscription = ""
        state = .idle
        logger.info("Recording cancelled")
    }

    private func startTimer() {
        recordingStart = Date()
        recordingDuration = 0
        timerTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if let start = recordingStart {
                    recordingDuration = Date().timeIntervalSince(start)
                }
            }
        }
    }

    private func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
        recordingStart = nil
        recordingDuration = 0
    }

    private func startProcessingTimeout(seconds: UInt64 = 15) {
        processingTimeoutTask?.cancel()
        processingTimeoutTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if state == .processing {
                logger.warning("Processing timeout — forcing idle")
                state = .idle
            }
        }
    }

    private func cancelProcessingTimeout() {
        processingTimeoutTask?.cancel()
        processingTimeoutTask = nil
    }

    var formattedDuration: String {
        let m = Int(recordingDuration) / 60
        let s = Int(recordingDuration) % 60
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Transcribe file (upload mode)

    func transcribeFile() {
        guard let url = audioFileSelector.selectAudioFile() else { return }

        guard !settingsStore.gladiaAPIKey.isEmpty else {
            state = .error("Gladia API key not set")
            return
        }

        state = .processing
        startProcessingTimeout(seconds: 330) // 5.5 min (Gladia has 5 min internal timeout)

        batchTask?.cancel()
        batchTask = Task {
            do {
                let gladia = makeBatchProvider(settingsStore.gladiaAPIKey)
                let result = try await gladia.transcribe(audioFileURL: url, language: settingsStore.language)
                try await makeTranscriptOutput(settingsStore.transcriptSavePath).handleBatchResult(result)
                cancelProcessingTimeout()
                state = .idle
            } catch {
                cancelProcessingTimeout()
                if !Task.isCancelled { state = .error(error.localizedDescription) }
            }
        }
    }

    // MARK: - Start/Stop

    private func startRecording() {
        guard state == .idle else { return }
        guard permissionsChecker.microphoneGranted else {
            Task { await permissionsChecker.requestMicrophone() }
            return
        }

        switch settingsStore.outputMode {
        case .typeAtCursor:
            startLiveTranscription()
        case .record:
            startRecordForBatch()
        case .upload:
            break // uses transcribeFile() instead
        }
    }

    private func stopRecording() {
        switch settingsStore.outputMode {
        case .typeAtCursor:
            stopLiveTranscription()
        case .record:
            stopRecordForBatch()
        case .upload:
            break
        }
    }

    // MARK: - Type at cursor (Mistral live)

    private func startLiveTranscription() {
        guard permissionsChecker.accessibilityGranted else {
            state = .error("Accessibility permission required for Type at cursor")
            return
        }

        guard !settingsStore.mistralAPIKey.isEmpty else {
            state = .error("Mistral API key not set")
            return
        }

        let mistral = makeLiveProvider(settingsStore.mistralAPIKey)
        mistral.delegate = self
        provider = mistral
        currentTranscription = ""
        pendingPushToTalkStop = false

        Task {
            do {
                try await mistral.connect(language: settingsStore.language)
                audioCapture.selectedDeviceID = audioDevices.selectedDeviceID
                try audioCapture.start()
                startTimer()
                state = .recording

                // If key was released during connection, stop now
                if pendingPushToTalkStop {
                    pendingPushToTalkStop = false
                    stopRecording()
                }
            } catch {
                state = .error(error.localizedDescription)
                provider = nil
            }
        }
    }

    private func stopLiveTranscription() {
        audioCapture.stop()
        stopTimer()
        state = .processing
        startProcessingTimeout()

        Task {
            await provider?.disconnect()
            provider = nil
            currentTranscription = ""
            cancelProcessingTimeout()
            if state == .processing { state = .idle }
        }
    }

    // MARK: - Record (Gladia batch)

    private func startRecordForBatch() {
        audioCapture.setRecordingToFile(true)
        audioCapture.clearWAVBuffer()
        audioCapture.selectedDeviceID = audioDevices.selectedDeviceID

        do {
            try audioCapture.start()
            startTimer()
            state = .recording
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func stopRecordForBatch() {
        audioCapture.stop()
        stopTimer()
        audioCapture.setRecordingToFile(false)
        state = .processing

        guard !settingsStore.gladiaAPIKey.isEmpty else {
            state = .error("Gladia API key not set")
            return
        }

        startProcessingTimeout(seconds: 330)

        batchTask?.cancel()
        batchTask = Task {
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("voiceink-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: tempURL) }

            do {
                try audioCapture.saveToWAV(url: tempURL)

                if settingsStore.audioBackupEnabled {
                    do {
                        try audioBackupStore.archiveRecording(at: tempURL, in: settingsStore.audioBackupPath)
                    } catch {
                        logger.warning("Audio backup failed: \(error.localizedDescription)")
                    }
                }

                let gladia = makeBatchProvider(settingsStore.gladiaAPIKey)
                let result = try await gladia.transcribe(audioFileURL: tempURL, language: settingsStore.language)
                try await makeTranscriptOutput(settingsStore.transcriptSavePath).handleBatchResult(result)
                cancelProcessingTimeout()
                if state == .processing { state = .idle }
            } catch {
                cancelProcessingTimeout()
                if !Task.isCancelled { state = .error(error.localizedDescription) }
            }
        }
    }
}

// MARK: - AudioCaptureDelegate

extension AppState: AudioCaptureDelegate {
    nonisolated func didCapturePCMChunk(_ data: Data) {
        Task { @MainActor in
            guard state == .recording else { return }
            // Only send to Mistral in live mode
            if settingsStore.outputMode == .typeAtCursor, let provider {
                do {
                    try await provider.sendAudio(data)
                } catch {
                    logger.error("Send audio error: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - TranscriptionProviderDelegate

extension AppState: TranscriptionProviderDelegate {
    nonisolated func provider(_ provider: any TranscriptionProvider, didReceivePartial text: String) {
        Task { @MainActor in
            currentTranscription += text
            if settingsStore.outputMode == .typeAtCursor {
                try? await liveOutput.handleTranscribedText(text)
            }
        }
    }

    nonisolated func provider(_ provider: any TranscriptionProvider, didFinalize text: String) {
    }

    nonisolated func provider(_ provider: any TranscriptionProvider, didError error: Error) {
        logger.error("Provider error: \(error.localizedDescription)")
        Task { @MainActor in
            state = .error(error.localizedDescription)
            self.provider = nil
        }
    }
}
