import Foundation
import ServiceManagement

/// Open at login, through the system's login items (System Settings → General → Login Items).
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Returns an error message, or nil when it worked.
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            Log.error("Login item: \(error.localizedDescription)")
            return "macOS didn't allow it: \(error.localizedDescription)"
        }
    }
}
