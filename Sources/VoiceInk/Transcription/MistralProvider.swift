import Foundation
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "Mistral")

@MainActor
final class MistralProvider: TranscriptionProvider {
    weak var delegate: TranscriptionProviderDelegate?

    private let apiKey: String
    private var webSocketTask: URLSessionWebSocketTask?
    private var isConnected = false
    private var receiveTask: Task<Void, Never>?

    private var sessionCreatedContinuation: CheckedContinuation<Void, Error>?
    private var finalizeContinuation: CheckedContinuation<String, Error>?

    private let model = "voxtral-mini-transcribe-realtime-2602"
    private let streamingDelayMs = 240
    private let connectTimeoutSeconds: UInt64 = 10
    private let disconnectTimeoutSeconds: UInt64 = 10

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    // MARK: - TranscriptionProvider

    func connect(language _: TranscriptionLanguage) async throws {
        guard !apiKey.isEmpty else {
            throw MistralError.missingAPIKey
        }

        var components = URLComponents(string: "wss://api.mistral.ai/v1/audio/transcriptions/realtime")!
        components.queryItems = [URLQueryItem(name: "model", value: model)]
        let url = components.url!

        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let session = URLSession(configuration: .default)
        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()

        // Start receive loop
        receiveTask = Task { [weak self] in
            guard let self else { return }
            await self.receiveLoop()
        }

        // Wait for session.created with timeout
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionCreatedContinuation = continuation
            Task {
                try? await Task.sleep(for: .seconds(connectTimeoutSeconds))
                if sessionCreatedContinuation != nil {
                    sessionCreatedContinuation?.resume(throwing: MistralError.timeout)
                    sessionCreatedContinuation = nil
                }
            }
        }

        // Mistral's realtime transcription docs currently expose target delay but not a
        // language override for the websocket session, so live mode stays auto-detected.
        let sessionUpdate: [String: Any] = [
            "type": "session.update",
            "session": [
                "target_streaming_delay_ms": streamingDelayMs
            ]
        ]
        try await sendJSON(sessionUpdate)
        isConnected = true
        logger.info("Connected. Model: \(self.model), delay: \(self.streamingDelayMs)ms")
    }

    func sendAudio(_ pcmData: Data) async throws {
        guard isConnected else { return }

        let base64Audio = pcmData.base64EncodedString()
        let message: [String: Any] = [
            "type": "input_audio.append",
            "audio": base64Audio
        ]
        try await sendJSON(message)
    }

    func disconnect() async {
        guard isConnected else { return }
        isConnected = false

        do {
            try await sendJSON(["type": "input_audio.end"])

            // Wait for transcription.done with timeout
            let finalText = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                finalizeContinuation = continuation
                Task {
                    try? await Task.sleep(for: .seconds(disconnectTimeoutSeconds))
                    if finalizeContinuation != nil {
                        finalizeContinuation?.resume(throwing: MistralError.timeout)
                        finalizeContinuation = nil
                    }
                }
            }

            delegate?.provider(self, didFinalize: finalText)
        } catch {
            logger.error("Disconnect error: \(error.localizedDescription)")
        }

        cleanup()
    }

    // MARK: - WebSocket receive loop

    private func receiveLoop() async {
        guard let ws = webSocketTask else { return }

        while !Task.isCancelled {
            do {
                let message = try await ws.receive()
                switch message {
                case .string(let text):
                    handleMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handleMessage(text)
                    }
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled {
                    logger.error("Receive error: \(error.localizedDescription)")
                    // Resume any waiting continuations so callers don't hang
                    failPendingContinuations(error: error)
                    delegate?.provider(self, didError: error)
                }
                break
            }
        }
    }

    private func handleMessage(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            logger.warning("Failed to parse message")
            return
        }

        switch type {
        case "session.created":
            sessionCreatedContinuation?.resume()
            sessionCreatedContinuation = nil

        case "session.updated":
            break

        case "transcription.text.delta":
            if let text = json["text"] as? String {
                delegate?.provider(self, didReceivePartial: text)
            }

        case "transcription.segment":
            break

        case "transcription.language":
            if let lang = json["language"] as? String {
                logger.debug("Language: \(lang)")
            }

        case "transcription.done":
            let text = json["text"] as? String ?? ""
            finalizeContinuation?.resume(returning: text)
            finalizeContinuation = nil

        case "error":
            let errorInfo = json["error"] as? [String: Any]
            let message = errorInfo?["message"] as? String ?? "Unknown error"
            let error = MistralError.serverError(message)
            logger.error("Error: \(message)")
            failPendingContinuations(error: error)
            delegate?.provider(self, didError: error)

        default:
            logger.debug("Unhandled: \(type)")
        }
    }

    // MARK: - Helpers

    private func failPendingContinuations(error: Error) {
        sessionCreatedContinuation?.resume(throwing: error)
        sessionCreatedContinuation = nil
        finalizeContinuation?.resume(throwing: error)
        finalizeContinuation = nil
    }

    private func cleanup() {
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isConnected = false
        logger.info("Disconnected")
    }

    private func sendJSON(_ dict: [String: Any]) async throws {
        guard let ws = webSocketTask else {
            throw MistralError.notConnected
        }
        let data = try JSONSerialization.data(withJSONObject: dict)
        let string = String(data: data, encoding: .utf8)!
        try await ws.send(.string(string))
    }
}

enum MistralError: LocalizedError {
    case missingAPIKey
    case notConnected
    case timeout
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: "Mistral API key not configured"
        case .notConnected: "WebSocket not connected"
        case .timeout: "Transcription timed out"
        case .serverError(let msg): "Mistral: \(msg)"
        }
    }
}
