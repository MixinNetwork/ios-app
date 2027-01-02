import Foundation
import MixinFoundation

public struct MessagingCapabilities: OptionSet, Sendable, Equatable {
    
    public static let receive = MessagingCapabilities(rawValue: 1 << 0)
    public static let send = MessagingCapabilities(rawValue: 1 << 1)
    public static let control = MessagingCapabilities(rawValue: 1 << 2)
    
    public static let mainApp: MessagingCapabilities = [.receive, .send, .control]
    public static let notificationService: MessagingCapabilities = [.receive, .control]
    public static let shareExtension: MessagingCapabilities = [.send, .control]
    
    public let rawValue: UInt8
    
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }
    
    public static func `default`(for process: ProcessProfile) -> MessagingCapabilities {
        switch process {
        case .app:
            .mainApp
        case .notificationServiceExtension:
            .notificationService
        case .shareExtension:
            .shareExtension
        }
    }
    
}
