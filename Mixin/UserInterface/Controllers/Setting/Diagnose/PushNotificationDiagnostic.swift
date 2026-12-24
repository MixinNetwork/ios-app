import UIKit
import MixinClient

@MainActor
final class PushNotificationDiagnostic {
    
    enum TokenStatus {
        case never
        case unauthorized
        case requested(Date)
        case failed(Error)
        case success(Date)
    }
    
    enum RegistrationStatus {
        case unknown
        case noSession
        case success(Date)
        case failed(Error)
    }
    
    static let global = PushNotificationDiagnostic()
    static let statusDidUpdateNotification = Notification.Name("one.mixin.messenger.PushNotificationDiagnostic.StatusChange")
    
    var token: TokenStatus = .never {
        didSet {
            NotificationCenter.default.post(name: Self.statusDidUpdateNotification, object: self)
        }
    }
    
    var registration: RegistrationStatus = .unknown {
        didSet {
            NotificationCenter.default.post(name: Self.statusDidUpdateNotification, object: self)
        }
    }
    
    var description: String {
        let tokenStatus = switch token {
        case .never:
            "Never"
        case .unauthorized:
            "Unauthorized"
        case .requested(let date):
            "Request at \(date)"
        case .failed(let error):
            error.localizedDescription
        case .success(let date):
            "Success at \(date)"
        }
        let registrationStatus = switch registration {
        case .unknown:
            "Unknown"
        case .noSession:
            "No Session"
        case .success(let date):
            "Success at \(date)"
        case .failed(let error):
            error.localizedDescription
        }
        return """
        Token: \(tokenStatus)
        Registration: \(registrationStatus)
        """
    }
    
    private init() {}
    
    func reset() {
        token = .never
        registration = .unknown
    }
    
}
