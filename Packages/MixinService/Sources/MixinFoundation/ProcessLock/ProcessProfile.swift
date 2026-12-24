import Foundation

public enum ProcessProfile: String, Sendable, Equatable, Codable {
    
    case mainApp = "main_app"
    case notificationService = "notification_service"
    case shareExtension = "share_extension"
    
    public var isAppExtension: Bool {
        switch self {
        case .mainApp:
            return false
        case .notificationService, .shareExtension:
            return true
        }
    }
    
}
