import Foundation
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "Gladia")

final class GladiaProvider: BatchTranscriptionProvider {
    private let apiKey: String
    private let baseURL = "https://api.gladia.io/v2"
    private let session: any HTTPSession
    private let parser: any GladiaResultParsing
    private let pollInterval: TimeInterval = 2
    private let maxPollDuration: TimeInterval = 300 // 5 minutes

    init(
        apiKey: String,
        session: any HTTPSession = URLSession.shared,
        parser: any GladiaResultParsing = GladiaResultParser()
    ) {
        self.apiKey = apiKey
        self.session = session
        self.parser = parser
    }

    func transcribe(audioFileURL: URL, language: TranscriptionLanguage?) async throws -> BatchTranscriptionResult {
        // Step 1: Upload audio file
        logger.info("Uploading audio file…")
        let audioURL = try await uploadAudio(fileURL: audioFileURL)
        logger.info("Upload complete")

        // Step 2: Start transcription
        logger.info("Starting transcription with diarization…")
        let (jobId, resultURL) = try await startTranscription(audioURL: audioURL, language: language)
        logger.info("Polling transcription job…")

        // Step 3: Poll for results
        let result = try await pollResult(resultURL: resultURL)
        logger.info("Done. \(result.segments.count) segments, \(result.duration)s")

        // Step 4: Cleanup remote job
        await deleteJob(id: jobId)

        return result
    }

    // MARK: - Step 1: Upload

    private func uploadAudio(fileURL: URL) async throws -> String {
        let url = URL(string: "\(baseURL)/upload")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-gladia-key")

        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"\(fileURL.lastPathComponent)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try checkHTTPResponse(response, data: data)

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let audioURL = json?["audio_url"] as? String else {
            throw GladiaError.invalidResponse("Missing audio_url in upload response")
        }
        return audioURL
    }

    // MARK: - Step 2: Start transcription

    private func startTranscription(audioURL: String, language: TranscriptionLanguage?) async throws -> (String, String) {
        let url = URL(string: "\(baseURL)/pre-recorded")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-gladia-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "audio_url": audioURL,
            "diarization": true
        ]

        if let language, language != .auto {
            body["language_config"] = [
                "languages": [language.rawValue]
            ]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try checkHTTPResponse(response, data: data)

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let resultURL = json?["result_url"] as? String,
              let jobId = json?["id"] as? String else {
            throw GladiaError.invalidResponse("Missing result_url or id in transcription response")
        }
        return (jobId, resultURL)
    }

    // MARK: - Step 4: Cleanup

    private func deleteJob(id: String) async {
        let url = URL(string: "\(baseURL)/pre-recorded/\(id)")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(apiKey, forHTTPHeaderField: "x-gladia-key")

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 202 {
                logger.debug("Deleted job \(id)")
            }
        } catch {
            logger.warning("Failed to delete job \(id): \(error.localizedDescription)")
        }
    }

    // MARK: - Step 3: Poll for results

    private func pollResult(resultURL: String) async throws -> BatchTranscriptionResult {
        let url = URL(string: resultURL)!
        let startTime = Date()

        while true {
            var request = URLRequest(url: url)
            request.setValue(apiKey, forHTTPHeaderField: "x-gladia-key")

            let (data, _) = try await requestWithRetry(for: request)

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let status = json["status"] as? String else {
                throw GladiaError.invalidResponse("Missing status in poll response")
            }

            logger.debug("Status: \(status)")

            switch status {
            case "done":
                return try parser.parseTranscriptionResult(from: data)
            case "error":
                let errorMsg = (json["error"] as? [String: Any])?["message"] as? String ?? "Unknown error"
                throw GladiaError.serverError(errorMsg)
            default:
                // queued, processing, etc.
                if Date().timeIntervalSince(startTime) > maxPollDuration {
                    throw GladiaError.timeout
                }
                try await Task.sleep(for: .seconds(pollInterval))
            }
        }
    }

    // MARK: - Helpers

    private func requestWithRetry(for request: URLRequest, retries: Int = 3) async throws -> (Data, URLResponse) {
        var lastError: Error?
        for attempt in 0..<retries {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse {
                    switch http.statusCode {
                    case 200...299:
                        return (data, response)
                    case 401, 403:
                        throw GladiaError.invalidAPIKey
                    case 429:
                        let delay = pow(2.0, Double(attempt))
                        logger.warning("Rate limited, retrying in \(Int(delay))s…")
                        try await Task.sleep(for: .seconds(delay))
                        continue
                    case 500...599:
                        let delay = pow(2.0, Double(attempt))
                        logger.warning("Server error \(http.statusCode), retrying in \(Int(delay))s…")
                        try await Task.sleep(for: .seconds(delay))
                        continue
                    default:
                        let body = String(data: data, encoding: .utf8) ?? ""
                        throw GladiaError.httpError(http.statusCode, body)
                    }
                }
                return (data, response)
            } catch let error as GladiaError {
                throw error // Don't retry our own typed errors
            } catch {
                lastError = error
                if attempt < retries - 1 {
                    let delay = pow(2.0, Double(attempt))
                    logger.warning("Network error, retrying in \(Int(delay))s…")
                    try await Task.sleep(for: .seconds(delay))
                }
            }
        }
        throw lastError ?? GladiaError.invalidResponse("Max retries exceeded")
    }

    private func checkHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GladiaError.invalidResponse("Not an HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            switch http.statusCode {
            case 401, 403: throw GladiaError.invalidAPIKey
            default: throw GladiaError.httpError(http.statusCode, body)
            }
        }
    }
}

enum GladiaError: LocalizedError {
    case invalidResponse(String)
    case invalidAPIKey
    case httpError(Int, String)
    case serverError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let msg): "Gladia: \(msg)"
        case .invalidAPIKey: "Gladia: Invalid API key"
        case .httpError(let code, let body): "Gladia HTTP \(code): \(body.prefix(200))"
        case .serverError(let msg): "Gladia: \(msg)"
        case .timeout: "Gladia: transcription timed out (5min)"
        }
    }
}
