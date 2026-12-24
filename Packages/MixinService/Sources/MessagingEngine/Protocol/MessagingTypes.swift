import Foundation

public enum MessageStatus: String, Sendable, Equatable, Codable {
    case sending = "SENDING"
    case sent = "SENT"
    case delivered = "DELIVERED"
    case read = "READ"
    case unknown = "UNKNOWN"
    case failed = "FAILED"
}

public enum MediaStatus: String, Sendable, Equatable, Codable {
    case pending = "PENDING"
    case done = "DONE"
    case canceled = "CANCELED"
    case expired = "EXPIRED"
    case read = "READ"
}

public enum ConversationCategory: String, Sendable, Equatable, Codable {
    case contact = "CONTACT"
    case group = "GROUP"
}

public enum ConversationStatus: Int, Sendable, Equatable, Codable {
    case start = 0
    case success = 1
    case quit = 2
}

public enum SenderKeyStatus: Int, Sendable, Equatable, Codable {
    case unknown = 0
    case sent = 1
}

public enum RatchetStatus: String, Sendable, Equatable, Codable {
    case requesting = "REQUESTING"
}

public enum MessageMentionStatus: String, Sendable, Equatable, Codable {
    case mentionRead = "MENTION_READ"
}

public enum ParticipantStatus: Int, Sendable, Equatable, Codable {
    case start = 0
    case success = 1
    case error = 2
}

public enum TransferPinAction: String, Sendable, Equatable, Codable {
    case pin = "PIN"
    case unpin = "UNPIN"
}

public enum SystemConversationAction: String, Sendable, Equatable, Codable {
    case create = "CREATE"
    case update = "UPDATE"
    case add = "ADD"
    case remove = "REMOVE"
    case join = "JOIN"
    case exit = "EXIT"
    case role = "ROLE"
    case expire = "EXPIRE"
}

public enum SystemUserMessageAction: String, Sendable, Equatable, Codable {
    case update = "UPDATE"
}

public enum SystemCircleMessageAction: String, Sendable, Equatable, Codable {
    case create = "CREATE"
    case delete = "DELETE"
    case update = "UPDATE"
    case add = "ADD"
    case remove = "REMOVE"
}

public enum SystemSessionMessageAction: String, Sendable, Equatable, Codable {
    case provision = "PROVISION"
    case destroy = "DESTROY"
}
