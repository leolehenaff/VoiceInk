import Foundation

struct DefaultAudioBackupStore: AudioBackupStoring {
    private let dateProvider: any DateProviding

    init(dateProvider: any DateProviding = SystemDateProvider()) {
        self.dateProvider = dateProvider
    }

    @discardableResult
    func archiveRecording(at sourceURL: URL, in directoryPath: String) throws -> URL {
        let expandedDirectoryPath = NSString(string: directoryPath).expandingTildeInPath
        let directoryURL = URL(fileURLWithPath: expandedDirectoryPath, isDirectory: true)
        try DefaultOutputFileStore().ensureDirectoryExists(at: directoryURL)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: dateProvider.now())

        let archiveURL = directoryURL.appendingPathComponent("recording-\(timestamp).wav")
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            try FileManager.default.removeItem(at: archiveURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: archiveURL)
        return archiveURL
    }
}
