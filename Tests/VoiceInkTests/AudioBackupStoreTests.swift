import Foundation
import Testing
@testable import VoiceInk

struct AudioBackupStoreTests {
    @Test("Audio backup store copies WAV files into the configured directory")
    func archivesRecordingIntoConfiguredDirectory() throws {
        let fm = FileManager.default
        let baseDir = fm.temporaryDirectory.appendingPathComponent("voiceink-audio-backup-tests-\(UUID().uuidString)")
        let sourceURL = baseDir.appendingPathComponent("source.wav")
        let backupDir = baseDir.appendingPathComponent("backups")
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try Data("test-audio".utf8).write(to: sourceURL)

        defer { try? fm.removeItem(at: baseDir) }

        let date = try #require(ISO8601DateFormatter().date(from: "2026-04-18T10:15:30Z"))
        let store = DefaultAudioBackupStore(dateProvider: FixedAudioBackupDateProvider(date: date))

        let archivedURL = try store.archiveRecording(at: sourceURL, in: backupDir.path)

        #expect(archivedURL.path == backupDir.appendingPathComponent("recording-\(audioBackupExpectedTimestamp(for: date)).wav").path)
        #expect(fm.fileExists(atPath: archivedURL.path))
        let archivedData = try Data(contentsOf: archivedURL)
        #expect(archivedData == Data("test-audio".utf8))
    }
}

private struct FixedAudioBackupDateProvider: DateProviding {
    let date: Date

    func now() -> Date {
        date
    }
}

private func audioBackupExpectedTimestamp(for date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return formatter.string(from: date)
}
