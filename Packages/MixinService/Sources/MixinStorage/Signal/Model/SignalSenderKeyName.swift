import Foundation

public struct SignalSenderKeyName: Sendable, Equatable, Hashable {
    
    public let groupID: String
    public let sender: SignalAddress
    
    public init(groupID: String, sender: SignalAddress) {
        self.groupID = groupID
        self.sender = sender
    }
    
}
