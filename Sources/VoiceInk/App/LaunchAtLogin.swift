import ServiceManagement
import SwiftUI

@MainActor
final class LaunchAtLogin: ObservableObject {
    static let shared = LaunchAtLogin()

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            do {
                if isEnabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Revert on failure
                isEnabled = oldValue
            }
        }
    }

    private init() {
        self.isEnabled = SMAppService.mainApp.status == .enabled
    }
}
