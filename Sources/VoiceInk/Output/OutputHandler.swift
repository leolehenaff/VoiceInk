import Foundation
import KeyboardShortcuts

protocol OutputHandler: Sendable {
    func handleTranscribedText(_ text: String) async throws
    func reset()
}

enum OutputMode: String, CaseIterable {
    case typeAtCursor
    case record
    case upload

    var displayName: String {
        switch self {
        case .typeAtCursor: "Type at cursor"
        case .upload: "Upload"
        case .record: "Record"
        }
    }

    var usesStartStop: Bool {
        self != .upload
    }

    var requiresMicrophone: Bool {
        self != .upload
    }

    var requiresAccessibility: Bool {
        self == .typeAtCursor
    }

    var shortcutName: KeyboardShortcuts.Name? {
        switch self {
        case .typeAtCursor: .typeAtCursor
        case .record: .record
        case .upload: .upload
        }
    }
}
