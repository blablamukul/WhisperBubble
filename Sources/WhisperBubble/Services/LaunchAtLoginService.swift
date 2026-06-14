import Foundation
import ServiceManagement

enum LaunchAtLoginService {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusLabel: String {
        switch SMAppService.mainApp.status {
        case .enabled:
            "On"
        case .notRegistered:
            "Off"
        case .requiresApproval:
            "Needs approval"
        case .notFound:
            "Install first"
        @unknown default:
            "Unknown"
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
