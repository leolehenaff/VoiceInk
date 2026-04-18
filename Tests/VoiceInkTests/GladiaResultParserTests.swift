import Foundation
import Testing
@testable import VoiceInk

struct GladiaResultParserTests {
    @Test("Parser extracts text, speakers, language, and duration")
    func parserExtractsTranscriptionResult() throws {
        let parser = GladiaResultParser()
        let data = Data(
            """
            {
              "result": {
                "transcription": {
                  "utterances": [
                    {
                      "speaker": 0,
                      "text": "Bonjour",
                      "start": 0.0,
                      "end": 1.2,
                      "language": "fr"
                    },
                    {
                      "speaker": 1,
                      "text": "Salut",
                      "start": 1.2,
                      "end": 2.4,
                      "language": "fr"
                    }
                  ]
                },
                "metadata": {
                  "audio_duration": 2.4
                }
              }
            }
            """.utf8
        )

        let result = try parser.parseTranscriptionResult(from: data)

        #expect(result.fullText == "Bonjour Salut")
        #expect(result.language == "fr")
        #expect(result.duration == 2.4)
        #expect(result.segments.count == 2)
        #expect(result.segments[0].speaker == "Speaker 1")
        #expect(result.segments[1].speaker == "Speaker 2")
    }

    @Test("Parser rejects malformed payloads")
    func parserRejectsMalformedPayloads() {
        let parser = GladiaResultParser()
        let data = Data(#"{"status":"done"}"#.utf8)

        #expect(throws: GladiaError.self) {
            try parser.parseTranscriptionResult(from: data)
        }
    }
}
