import CryptoKit
import Foundation
import MixinStorage

public enum ConversationChecksumCalculator {
    
    public static func checksum(sessionIDs: [String]) -> String {
        guard !sessionIDs.isEmpty else {
            return ""
        }
        let joined = sessionIDs.sorted().joined()
        let digest = Insecure.MD5.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
    
    public static func checksum(
        conversationID: String,
        in userStore: UserStore,
    ) async throws(StorageError) -> String {
        let sessionIDs = try await userStore.participantSessions.fetchSessionIDs(
            conversationID: conversationID,
        )
        return checksum(sessionIDs: sessionIDs)
    }
    
}
