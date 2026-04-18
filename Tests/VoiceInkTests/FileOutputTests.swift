import Foundation
import Testing
@testable import VoiceInk

struct FileOutputTests {
    @Test("Batch output includes speaker sections and metadata")
    func batchOutputIncludesSpeakerSections() async throws {
        let store = MockOutputFileStore()
        let date = try #require(
            ISO8601DateFormatter().date(from: "2026-04-17T14:00:00Z")
        )
        let output = FileOutput(
            savePath: "/tmp/voiceink-tests",
            fileStore: store,
            dateProvider: FixedDateProvider(date: date)
        )
        let result = BatchTranscriptionResult(
            fullText: "Bonjour Salut",
            segments: [
                SpeakerSegment(speaker: "Speaker 1", text: "Bonjour", startTime: 0, endTime: 1.2),
                SpeakerSegment(speaker: "Speaker 2", text: "Salut", startTime: 1.2, endTime: 2.4)
            ],
            language: "fr",
            duration: 2.4
        )

        try await output.handleBatchResult(result)

        let write = try #require(store.writes.first)
        #expect(write.content.contains("mode: batch"))
        #expect(write.content.contains("language: fr"))
        #expect(write.content.contains("speakers: 2"))
        #expect(write.content.contains("## Speaker 1 [00:00:00 → 00:00:01]"))
        #expect(write.content.contains("## Speaker 2 [00:00:01 → 00:00:02]"))
    }
}

private struct FixedDateProvider: DateProviding {
    let date: Date

    func now() -> Date {
        date
    }
}

private func expectedTimestamp(for date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return formatter.string(from: date)
}

private final class MockOutputFileStore: OutputFileStoring, @unchecked Sendable {
    struct Write: Sendable {
        let url: URL
        let content: String
    }

    private(set) var createdDirectories: [URL] = []
    private(set) var writes: [Write] = []

    func ensureDirectoryExists(at url: URL) throws {
        createdDirectories.append(url)
    }

    func write(_ content: String, to url: URL) throws {
        writes.append(Write(url: url, content: content))
    }
}
