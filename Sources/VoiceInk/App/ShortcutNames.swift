import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let typeAtCursor = Self("typeAtCursor", default: .init(.r, modifiers: [.option, .command]))
    static let record = Self("record", default: .init(.r, modifiers: [.option, .command, .shift]))
    static let upload = Self("upload", default: .init(.u, modifiers: [.option, .command]))
}
