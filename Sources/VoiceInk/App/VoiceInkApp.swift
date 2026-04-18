import SwiftUI
import KeyboardShortcuts

@main
struct VoiceInkApp: App {
    // Explicit init avoids a Swift 6.1 SILGen crash on emit-module when
    // @StateObject is initialized with a type whose default args capture @MainActor closures.
    @StateObject private var appState: AppState

    init() {
        _appState = StateObject(wrappedValue: AppState())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(appState: appState)
        } label: {
            Image(systemName: appState.state.systemImage)
            if appState.state == .recording && appState.recordingDuration > 0 {
                Text(appState.formattedDuration)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.menu)

        Window("VoiceInk Settings", id: "settings") {
            SettingsView()
        }
        .defaultSize(width: 450, height: 380)
    }
}

struct MenuBarView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var permissions: PermissionsChecker
    @ObservedObject var settings: SettingsManager
    @ObservedObject var audioDevices: AudioDeviceManager
    @Environment(\.openWindow) private var openWindow

    init(appState: AppState) {
        self.appState = appState
        self.permissions = appState.permissions
        self.settings = appState.settings
        self.audioDevices = appState.audioDevices
    }

    var body: some View {
        Text(appState.state.statusText)
            .font(.caption)

        Divider()

        if !permissions.microphoneGranted {
            Button("⚠ Grant Microphone Access") {
                Task { await permissions.requestMicrophone() }
            }
            Divider()
        }

        if !permissions.accessibilityGranted {
            Text("Type at cursor requires Accessibility access.")
                .font(.caption)

            Button("Grant Accessibility Access") {
                permissions.requestAccessibility()
            }

            Button("Open Accessibility Settings") {
                permissions.openAccessibilitySettings()
            }

            Divider()
        }

        // Mode actions
        ForEach(OutputMode.allCases, id: \.rawValue) { mode in
            let isCurrent = settings.outputMode == mode
            let shortcut = mode.shortcutName.flatMap { KeyboardShortcuts.getShortcut(for: $0)?.description } ?? ""
            let suffix = shortcut.isEmpty ? "" : "  (\(shortcut))"

            if mode.usesStartStop {
                let isRecordingThis = isCurrent && appState.state == .recording
                Button {
                    appState.activateMode(mode)
                } label: {
                    Text((isRecordingThis ? "■ Stop " : "● ") + mode.displayName + suffix)
                }
                .disabled(
                    appState.state == .processing ||
                    (mode.requiresMicrophone && !permissions.microphoneGranted) ||
                    (mode.requiresAccessibility && !permissions.accessibilityGranted)
                )

                if isRecordingThis && mode == .record {
                    Button("✕ Cancel recording") {
                        appState.cancelRecording()
                    }
                }
            } else {
                Button {
                    appState.activateMode(mode)
                } label: {
                    Text("● " + mode.displayName + suffix)
                }
                .disabled(appState.state == .processing)
            }
        }

        Divider()

        if !audioDevices.inputDevices.isEmpty {
            Picker("Microphone", selection: $audioDevices.selectedDeviceUID) {
                Text("System Default").tag(nil as String?)
                ForEach(audioDevices.inputDevices) { device in
                    Text(device.name).tag(device.uid as String?)
                }
            }
            .pickerStyle(.inline)
        }

        Button("Settings…") {
            openWindow(id: "settings")
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
