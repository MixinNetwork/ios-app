import Foundation

public struct BlazeMessageParamSession: Sendable, Equatable, Codable {
    
    public let userID: String
    public let sessionID: String?
    
    public init(
        userID: String,
        sessionID: String?,
    ) {
        self.userID = userID
        self.sessionID = sessionID
    }
    
    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case sessionID = "session_id"
    }
    
}
