import Foundation
import Testing
@testable import VoiceInk

struct GladiaProviderTests {
    @Test("Happy path: upload → start → poll-done returns parsed result")
    func happyPath() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-123", "result_url": "https://gladia.test/jobs/job-123"]
        )
        session.stubGet(
            path: "/jobs/job-123",
            response: [
                "status": "done",
                "result": [
                    "transcription": [
                        "utterances": [[
                            "speaker": 0,
                            "text": "Bonjour",
                            "start": 0.0,
                            "end": 1.2,
                            "language": "fr"
                        ]]
                    ],
                    "metadata": ["audio_duration": 1.2]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-123", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        let result = try await provider.transcribe(audioFileURL: audioFile, language: .french)

        #expect(result.fullText == "Bonjour")
        #expect(result.segments.count == 1)
        #expect(result.language == "fr")
        #expect(result.duration == 1.2)
    }

    @Test("401 on upload throws invalidAPIKey")
    func invalidAPIKey() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stub(path: "/v2/upload", status: 401, body: Data("{}".utf8))

        let provider = GladiaProvider(apiKey: "bad-key", session: session)

        await #expect(throws: GladiaError.self) {
            _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)
        }
    }

    @Test("language=auto omits language_config from request body")
    func autoLanguageOmitsConfig() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-1", "result_url": "https://gladia.test/jobs/job-1"]
        )
        session.stubGet(
            path: "/jobs/job-1",
            response: [
                "status": "done",
                "result": [
                    "transcription": ["utterances": []],
                    "metadata": ["audio_duration": 0.0]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-1", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)

        let startRequest = try #require(session.recordedBody(forPath: "/v2/pre-recorded"))
        let body = try #require(try JSONSerialization.jsonObject(with: startRequest) as? [String: Any])
        #expect(body["language_config"] == nil)
        #expect(body["diarization"] as? Bool == true)
    }

    @Test("language=french includes language_config in request body")
    func frenchLanguageIncludesConfig() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-1", "result_url": "https://gladia.test/jobs/job-1"]
        )
        session.stubGet(
            path: "/jobs/job-1",
            response: [
                "status": "done",
                "result": [
                    "transcription": ["utterances": []],
                    "metadata": ["audio_duration": 0.0]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-1", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        _ = try await provider.transcribe(audioFileURL: audioFile, language: .french)

        let startRequest = try #require(session.recordedBody(forPath: "/v2/pre-recorded"))
        let body = try #require(try JSONSerialization.jsonObject(with: startRequest) as? [String: Any])
        let langConfig = try #require(body["language_config"] as? [String: Any])
        let languages = try #require(langConfig["languages"] as? [String])
        #expect(languages == ["fr"])
    }

    @Test("500 on upload throws httpError (upload is not retried)")
    func uploadServerErrorThrows() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stub(path: "/v2/upload", status: 500, body: Data("server on fire".utf8))

        let provider = GladiaProvider(apiKey: "test-key", session: session)

        await #expect(throws: GladiaError.self) {
            _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)
        }
        #expect(session.callCount(forPath: "/v2/upload") == 1)
    }

    @Test("403 on upload throws invalidAPIKey")
    func uploadForbiddenThrows() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stub(path: "/v2/upload", status: 403, body: Data("{}".utf8))

        let provider = GladiaProvider(apiKey: "bad-key", session: session)

        await #expect(throws: GladiaError.self) {
            _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)
        }
    }

    @Test("Missing audio_url in upload response throws invalidResponse")
    func uploadMissingAudioURL() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["unexpected": "shape"])

        let provider = GladiaProvider(apiKey: "test-key", session: session)

        await #expect(throws: GladiaError.self) {
            _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)
        }
    }

    @Test("Poll retries on 429 then returns done result")
    func pollRetriesOn429() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-r", "result_url": "https://gladia.test/jobs/job-r"]
        )
        // First poll: 429. Second poll: 200 done.
        session.enqueue(path: "/jobs/job-r", status: 429, body: Data("{}".utf8))
        session.enqueueGet(
            path: "/jobs/job-r",
            response: [
                "status": "done",
                "result": [
                    "transcription": ["utterances": []],
                    "metadata": ["audio_duration": 0.0]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-r", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)

        #expect(session.callCount(forPath: "/jobs/job-r") == 2)
    }

    @Test("Poll retries on 500 then returns done result")
    func pollRetriesOn500() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-s", "result_url": "https://gladia.test/jobs/job-s"]
        )
        session.enqueue(path: "/jobs/job-s", status: 500, body: Data("boom".utf8))
        session.enqueueGet(
            path: "/jobs/job-s",
            response: [
                "status": "done",
                "result": [
                    "transcription": ["utterances": []],
                    "metadata": ["audio_duration": 0.0]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-s", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)

        #expect(session.callCount(forPath: "/jobs/job-s") == 2)
    }

    @Test("Poll handles queued → done transitions across multiple rounds")
    func pollMultiRound() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-q", "result_url": "https://gladia.test/jobs/job-q"]
        )
        session.enqueueGet(path: "/jobs/job-q", response: ["status": "queued"])
        session.enqueueGet(
            path: "/jobs/job-q",
            response: [
                "status": "done",
                "result": [
                    "transcription": [
                        "utterances": [[
                            "speaker": 0,
                            "text": "ok",
                            "start": 0.0,
                            "end": 0.5,
                            "language": "en"
                        ]]
                    ],
                    "metadata": ["audio_duration": 0.5]
                ]
            ]
        )
        session.stubDelete(path: "/v2/pre-recorded/job-q", status: 202)

        let provider = GladiaProvider(apiKey: "test-key", session: session)
        let result = try await provider.transcribe(audioFileURL: audioFile, language: .auto)

        #expect(result.fullText == "ok")
        #expect(session.callCount(forPath: "/jobs/job-q") == 2)
    }

    @Test("Poll status=error throws serverError with message")
    func pollErrorThrows() async throws {
        let audioFile = try writeTempAudioFile()
        defer { try? FileManager.default.removeItem(at: audioFile) }

        let session = MockHTTPSession()
        session.stubUpload(response: ["audio_url": "https://gladia.test/files/abc"])
        session.stubPost(
            path: "/v2/pre-recorded",
            response: ["id": "job-x", "result_url": "https://gladia.test/jobs/job-x"]
        )
        session.stubGet(
            path: "/jobs/job-x",
            response: [
                "status": "error",
                "error": ["message": "audio too short"]
            ]
        )

        let provider = GladiaProvider(apiKey: "test-key", session: session)

        await #expect(throws: GladiaError.self) {
            _ = try await provider.transcribe(audioFileURL: audioFile, language: .auto)
        }
    }
}

// MARK: - Helpers

private func writeTempAudioFile() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("gladia-test-\(UUID().uuidString).wav")
    try Data([0x52, 0x49, 0x46, 0x46]).write(to: url) // tiny stub "RIFF"
    return url
}

// MARK: - Mock HTTPSession

final class MockHTTPSession: HTTPSession, @unchecked Sendable {
    struct Stub {
        let status: Int
        let body: Data
    }

    // Queue of responses per path. When empty, falls back to repeatedly returning the last stub.
    private var queues: [String: [Stub]] = [:]
    private var recorded: [String: Data] = [:]
    private var callCounts: [String: Int] = [:]

    func enqueue(path: String, status: Int, body: Data) {
        queues[path, default: []].append(Stub(status: status, body: body))
    }

    func stub(path: String, status: Int, body: Data) {
        queues[path] = [Stub(status: status, body: body)]
    }

    func stubUpload(response: [String: Any]) {
        let body = try! JSONSerialization.data(withJSONObject: response)
        stub(path: "/v2/upload", status: 200, body: body)
    }

    func stubPost(path: String, response: [String: Any]) {
        let body = try! JSONSerialization.data(withJSONObject: response)
        stub(path: path, status: 201, body: body)
    }

    func stubGet(path: String, response: [String: Any]) {
        let body = try! JSONSerialization.data(withJSONObject: response)
        stub(path: path, status: 200, body: body)
    }

    func enqueueGet(path: String, response: [String: Any], status: Int = 200) {
        let body = try! JSONSerialization.data(withJSONObject: response)
        enqueue(path: path, status: status, body: body)
    }

    func stubDelete(path: String, status: Int) {
        stub(path: path, status: status, body: Data())
    }

    func recordedBody(forPath path: String) -> Data? {
        recorded[path]
    }

    func callCount(forPath path: String) -> Int {
        callCounts[path] ?? 0
    }

    // MARK: HTTPSession

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        respond(to: request)
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> (Data, URLResponse) {
        respond(to: request)
    }

    private func respond(to request: URLRequest) -> (Data, URLResponse) {
        let url = request.url!
        let path = url.path

        if let bodyData = request.httpBody {
            recorded[path] = bodyData
        }
        callCounts[path, default: 0] += 1

        let stub: Stub
        if var queue = queues[path], !queue.isEmpty {
            if queue.count == 1 {
                stub = queue[0] // keep the last stub around for repeated calls
            } else {
                stub = queue.removeFirst()
                queues[path] = queue
            }
        } else {
            stub = Stub(status: 404, body: Data("stub missing for \(path)".utf8))
        }

        let response = HTTPURLResponse(
            url: url,
            statusCode: stub.status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        return (stub.body, response)
    }
}
