import ServiceManagement

/// Open at login, through SMAppService (the app itself is the login item; no helper).
@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns the resulting state; registration can need the user's approval in System Settings.
    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            return isEnabled
        }
        return isEnabled
    }
}
