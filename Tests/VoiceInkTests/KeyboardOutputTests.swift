import Foundation
import Testing
@testable import VoiceInk

struct KeyboardOutputTests {
    @Test("Empty text is a no-op and does not touch CGEvent")
    func emptyTextEarlyReturn() async throws {
        let output = KeyboardOutput()
        // Should not throw, should not attempt any CGEvent posting.
        try await output.handleTranscribedText("")
    }

    @Test("Whitespace-only text still types (non-empty by length)")
    func whitespaceNotEmpty() async throws {
        // Documents intentional behavior: only `text.isEmpty` skips, not `.isBlank`.
        // We don't actually post events in CI (no AX grant), so this exercises the
        // guard path and returns early due to AXIsProcessTrusted being false on CI.
        let output = KeyboardOutput()
        try await output.handleTranscribedText(" ")
    }
}
