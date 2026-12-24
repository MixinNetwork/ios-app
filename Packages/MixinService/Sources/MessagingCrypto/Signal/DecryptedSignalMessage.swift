import Foundation

public struct DecryptedSignalMessage: Sendable, Equatable {
    
    public let plaintext: Data
    public let resendMessageID: String?
    
    public init(plaintext: Data, resendMessageID: String?) {
        self.plaintext = plaintext
        self.resendMessageID = resendMessageID
    }
    
}
