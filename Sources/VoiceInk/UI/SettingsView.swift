import SwiftUI
import KeyboardShortcuts

struct SettingsView: View {
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject var launchAtLogin = LaunchAtLogin.shared
    @StateObject private var permissions = PermissionsChecker()

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin.isEnabled)
            }

            Section("API Keys") {
                SecureField("Mistral API Key", text: $settings.mistralAPIKey)
                SecureField("Gladia API Key", text: $settings.gladiaAPIKey)

                Text("Stored in your macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Transcription") {
                Picker("Language", selection: $settings.languageRaw) {
                    ForEach(TranscriptionLanguage.allCases, id: \.rawValue) { lang in
                        Text(lang.displayName).tag(lang.rawValue)
                    }
                }

                Text("Record and Upload use the selected language. Type at cursor uses Mistral realtime auto-detection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("File Output") {
                HStack {
                    TextField("Transcript save path", text: $settings.transcriptSavePath)
                    Button("Browse…") {
                        chooseDirectory { settings.transcriptSavePath = $0 }
                    }
                }
                Text("Files: transcription-YYYY-MM-DD_HH-mm-ss.md")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Keep a backup copy of recorded audio", isOn: $settings.audioBackupEnabled)

                HStack {
                    TextField("Backup audio path", text: $settings.audioBackupPath)
                        .disabled(!settings.audioBackupEnabled)
                    Button("Browse…") {
                        chooseDirectory { settings.audioBackupPath = $0 }
                    }
                    .disabled(!settings.audioBackupEnabled)
                }

                Text("Optional `.wav` backups are only created for Record mode and are disabled by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Permissions") {
                PermissionStatusRow(title: "Microphone", isGranted: permissions.microphoneGranted)
                if !permissions.microphoneGranted {
                    Button("Request Microphone Access") {
                        Task { await permissions.requestMicrophone() }
                    }
                }

                PermissionStatusRow(title: "Accessibility", isGranted: permissions.accessibilityGranted)
                if !permissions.accessibilityGranted {
                    Button("Grant Accessibility Access") {
                        permissions.requestAccessibility()
                    }

                    Button("Open Accessibility Settings") {
                        permissions.openAccessibilitySettings()
                    }

                    Text("Required for Type at cursor.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Shortcuts") {
                KeyboardShortcuts.Recorder("Type at cursor", name: .typeAtCursor)
                KeyboardShortcuts.Recorder("Record", name: .record)
                KeyboardShortcuts.Recorder("Upload", name: .upload)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 500)
    }

    private func chooseDirectory(_ apply: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"

        if panel.runModal() == .OK, let url = panel.url {
            apply(url.path)
        }
    }
}

private struct PermissionStatusRow: View {
    let title: String
    let isGranted: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(isGranted ? "Granted" : "Missing")
                .foregroundStyle(isGranted ? .green : .orange)
        }
    }
}
