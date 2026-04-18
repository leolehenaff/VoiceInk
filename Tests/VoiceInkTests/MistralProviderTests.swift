import Foundation
import Testing
@testable import VoiceInk

@MainActor
struct MistralProviderTests {
    @Test("connect() throws missingAPIKey when apiKey is empty")
    func missingAPIKey() async throws {
        let provider = MistralProvider(apiKey: "")

        await #expect(throws: MistralError.self) {
            try await provider.connect(language: .french)
        }
    }

    @Test("sendAudio() is a no-op when not connected")
    func sendAudioWithoutConnect() async throws {
        let provider = MistralProvider(apiKey: "key")
        // Should not throw — guard returns early before any WebSocket use.
        try await provider.sendAudio(Data([0x00, 0x01]))
    }

    @Test("disconnect() is safe to call before connect")
    func disconnectWithoutConnect() async {
        let provider = MistralProvider(apiKey: "key")
        await provider.disconnect()
    }
}
