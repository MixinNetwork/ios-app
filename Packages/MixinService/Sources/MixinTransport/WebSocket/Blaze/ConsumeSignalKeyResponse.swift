import Foundation

public struct ConsumeSignalKeyResponse: Sendable, Equatable, Codable {
    
    public let identityKey: String
    public let signedPreKey: SignalKeyUploadRequest.SignedPreKey
    public let oneTimePreKey: SignalKeyUploadRequest.OneTimePreKey
    public let registrationID: UInt32
    public let userID: String?
    public let sessionID: String?
    
    public init(
        identityKey: String,
        signedPreKey: SignalKeyUploadRequest.SignedPreKey,
        oneTimePreKey: SignalKeyUploadRequest.OneTimePreKey,
        registrationID: UInt32,
        userID: String?,
        sessionID: String?,
    ) {
        self.identityKey = identityKey
        self.signedPreKey = signedPreKey
        self.oneTimePreKey = oneTimePreKey
        self.registrationID = registrationID
        self.userID = userID
        self.sessionID = sessionID
    }
    
    private enum CodingKeys: String, CodingKey {
        case identityKey = "identity_key"
        case signedPreKey = "signed_pre_key"
        case oneTimePreKey = "one_time_pre_key"
        case registrationID = "registration_id"
        case userID = "user_id"
        case sessionID = "session_id"
    }
    
}
