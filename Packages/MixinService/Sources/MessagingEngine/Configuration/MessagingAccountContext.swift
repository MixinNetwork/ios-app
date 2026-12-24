import Foundation
import MixinAuth

public struct MessagingAccountContext: Sendable, Equatable {
    
    public let userID: String
    public let identityNumber: String
    public let sessionID: String
    public let fullName: String
    
    public init(
        userID: String,
        identityNumber: String,
        sessionID: String,
        fullName: String,
    ) {
        self.userID = userID
        self.identityNumber = identityNumber
        self.sessionID = sessionID
        self.fullName = fullName
    }
    
    public init(account: Account) {
        self.init(
            userID: account.userID,
            identityNumber: account.identityNumber,
            sessionID: account.sessionID,
            fullName: account.fullName,
        )
    }
    
}
