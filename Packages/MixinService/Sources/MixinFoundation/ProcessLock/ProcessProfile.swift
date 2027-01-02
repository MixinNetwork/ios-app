import Foundation

public enum ProcessProfile: String, Sendable, Equatable, Codable {
    
    case app = "app"
    case notificationServiceExtension = "nse"
    case shareExtension = "se"
    
    public var isAppExtension: Bool {
        switch self {
        case .app:
            false
        case .notificationServiceExtension, .shareExtension:
            true
        }
    }
    
}
