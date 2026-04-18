import SwiftUI

@MainActor
final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()
    static let defaultTranscriptSavePath = "~/Documents/VoiceInk/Transcripts"
    static let defaultAudioBackupPath = "~/Documents/VoiceInk/Recordings"

    private enum UserDefaultsKey {
        static let legacyMistralAPIKey = "mistralAPIKey"
        static let legacyGladiaAPIKey = "gladiaAPIKey"
        static let language = "language"
        static let outputMode = "outputMode"
        static let legacyTranscriptSavePath = "vaultPath"
        static let transcriptSavePath = "transcriptSavePath"
        static let audioBackupEnabled = "audioBackupEnabled"
        static let audioBackupPath = "audioBackupPath"
    }

    private enum KeychainAccount {
        static let mistralAPIKey = "mistralAPIKey"
        static let gladiaAPIKey = "gladiaAPIKey"
    }

    private let keychain: KeychainStore

    @Published var mistralAPIKey: String {
        didSet { persistSecret(mistralAPIKey, for: KeychainAccount.mistralAPIKey) }
    }

    @Published var gladiaAPIKey: String {
        didSet { persistSecret(gladiaAPIKey, for: KeychainAccount.gladiaAPIKey) }
    }

    @AppStorage(UserDefaultsKey.language) var languageRaw = TranscriptionLanguage.french.rawValue
    @AppStorage(UserDefaultsKey.outputMode) var outputModeRaw = OutputMode.typeAtCursor.rawValue
    @AppStorage(UserDefaultsKey.transcriptSavePath) var transcriptSavePath = defaultTranscriptSavePath
    @AppStorage(UserDefaultsKey.audioBackupEnabled) var audioBackupEnabled = false
    @AppStorage(UserDefaultsKey.audioBackupPath) var audioBackupPath = defaultAudioBackupPath

    private init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
        self.mistralAPIKey = Self.loadSecret(
            account: KeychainAccount.mistralAPIKey,
            legacyDefaultsKey: UserDefaultsKey.legacyMistralAPIKey,
            using: keychain
        )
        self.gladiaAPIKey = Self.loadSecret(
            account: KeychainAccount.gladiaAPIKey,
            legacyDefaultsKey: UserDefaultsKey.legacyGladiaAPIKey,
            using: keychain
        )
        migrateLegacyPreferences()
        migrateLegacyShortcuts()
    }

    var language: TranscriptionLanguage {
        get { TranscriptionLanguage(rawValue: languageRaw) ?? .french }
        set { languageRaw = newValue.rawValue }
    }

    var outputMode: OutputMode {
        get {
            switch outputModeRaw {
            case "recordObsidian":
                return .record
            case "uploadTranscript":
                return .upload
            default:
                return OutputMode(rawValue: outputModeRaw) ?? .typeAtCursor
            }
        }
        set { outputModeRaw = newValue.rawValue }
    }

    private func persistSecret(_ value: String, for account: String) {
        do {
            if value.isEmpty {
                try keychain.removeValue(for: account)
            } else {
                try keychain.set(value, for: account)
            }
        } catch {
            assertionFailure("Failed to persist secret for \(account): \(error)")
        }
    }

    private static func loadSecret(account: String, legacyDefaultsKey: String, using keychain: KeychainStore) -> String {
        let defaults = UserDefaults.standard

        if let value = try? keychain.string(for: account) {
            if defaults.object(forKey: legacyDefaultsKey) != nil {
                defaults.removeObject(forKey: legacyDefaultsKey)
            }
            return value
        }

        guard let legacyValue = defaults.string(forKey: legacyDefaultsKey), !legacyValue.isEmpty else {
            return ""
        }

        try? keychain.set(legacyValue, for: account)
        defaults.removeObject(forKey: legacyDefaultsKey)
        return legacyValue
    }

    private func migrateLegacyPreferences() {
        let defaults = UserDefaults.standard

        if defaults.object(forKey: UserDefaultsKey.transcriptSavePath) == nil,
           let legacyTranscriptSavePath = defaults.string(forKey: UserDefaultsKey.legacyTranscriptSavePath),
           !legacyTranscriptSavePath.isEmpty
        {
            transcriptSavePath = legacyTranscriptSavePath
        }

        defaults.removeObject(forKey: UserDefaultsKey.legacyTranscriptSavePath)

        if outputModeRaw == "recordObsidian" {
            outputModeRaw = OutputMode.record.rawValue
        } else if outputModeRaw == "uploadTranscript" {
            outputModeRaw = OutputMode.upload.rawValue
        }
    }

    private func migrateLegacyShortcuts() {
        let defaults = UserDefaults.standard
        migrateShortcut(
            from: "KeyboardShortcuts_recordObsidian",
            to: "KeyboardShortcuts_record",
            defaults: defaults
        )
        migrateShortcut(
            from: "KeyboardShortcuts_uploadTranscript",
            to: "KeyboardShortcuts_upload",
            defaults: defaults
        )
    }

    private func migrateShortcut(from legacyKey: String, to newKey: String, defaults: UserDefaults) {
        guard defaults.object(forKey: newKey) == nil,
              let legacyValue = defaults.object(forKey: legacyKey) else {
            defaults.removeObject(forKey: legacyKey)
            return
        }

        defaults.set(legacyValue, forKey: newKey)
        defaults.removeObject(forKey: legacyKey)
    }
}
