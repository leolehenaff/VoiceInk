import CoreGraphics
import ApplicationServices
import Foundation
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "KeyboardOutput")

struct KeyboardOutput: OutputHandler {
    func handleTranscribedText(_ text: String) async throws {
        guard !text.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            logger.warning("Accessibility permission not granted — text dropped (\(text.count) chars). Grant access in System Settings > Privacy & Security > Accessibility.")
            return
        }
        typeText(text)
    }

    func reset() {}

    private func typeText(_ text: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        for char in text.utf16 {
            var unichar = char
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
            keyDown?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unichar)
            keyDown?.flags = []  // Clear modifiers so held shortcut keys don't interfere
            keyDown?.post(tap: .cghidEventTap)

            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            keyUp?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unichar)
            keyUp?.flags = []
            keyUp?.post(tap: .cghidEventTap)

            usleep(1000) // 1ms between keystrokes
        }
    }
}
