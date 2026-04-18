import Foundation
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "FileOutput")

struct FileOutput: BatchResultHandling {
    let savePath: String
    private let fileStore: any OutputFileStoring
    private let dateProvider: any DateProviding

    init(
        savePath: String,
        fileStore: any OutputFileStoring = DefaultOutputFileStore(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.savePath = NSString(string: savePath).expandingTildeInPath
        self.fileStore = fileStore
        self.dateProvider = dateProvider
    }

    func handleBatchResult(_ result: BatchTranscriptionResult) async throws {
        let content = buildBatchMarkdown(result: result)
        try saveFile(content: content)
    }

    // MARK: - Private

    private func saveFile(content: String) throws {
        let directoryURL = URL(fileURLWithPath: savePath, isDirectory: true)
        try fileStore.ensureDirectoryExists(at: directoryURL)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: dateProvider.now())

        let fileURL = directoryURL.appendingPathComponent("transcription-\(timestamp).md")
        try fileStore.write(content, to: fileURL)
        logger.info("Saved transcription file")
    }

    private func buildBatchMarkdown(result: BatchTranscriptionResult) -> String {
        let isoDate = ISO8601DateFormatter().string(from: dateProvider.now())
        let durationStr = formatDuration(result.duration)
        let speakerCount = Set(result.segments.map(\.speaker)).count

        var md = """
        ---
        type: transcription
        mode: batch
        date: \(isoDate)
        language: \(result.language)
        provider: gladia
        duration: \(durationStr)
        speakers: \(speakerCount)
        ---

        """

        for segment in result.segments {
            let start = formatDuration(segment.startTime)
            let end = formatDuration(segment.endTime)
            md += "\n## \(segment.speaker) [\(start) → \(end)]\n\n\(segment.text)\n"
        }

        return md
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let h = Int(seconds) / 3600
        let m = (Int(seconds) % 3600) / 60
        let s = Int(seconds) % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
