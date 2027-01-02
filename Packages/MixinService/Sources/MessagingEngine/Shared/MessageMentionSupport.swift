import Foundation
import MixinStorage

public enum MessageMentionDetector {
    
    private static let mentionRegex = try? NSRegularExpression(pattern: "@([0-9]{4,})", options: [])
    private static let groupBotRegex = try? NSRegularExpression(pattern: "^@700\\d* ", options: [])
    
    public static func identityNumbers(from text: String) -> [String] {
        guard let mentionRegex else {
            return []
        }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        let matches = mentionRegex.matches(in: text, options: [], range: range)
        var numbers: Set<String> = []
        for match in matches {
            numbers.insert(nsText.substring(with: match.range(at: 1)))
        }
        return Array(numbers)
    }
    
    public static func groupBotIdentityNumber(from text: String) -> String? {
        guard text.hasPrefix("@700"), let groupBotRegex else {
            return nil
        }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = groupBotRegex.firstMatch(in: text, options: [], range: range),
              match.range.length >= 2
        else {
            return nil
        }
        let matched = nsText.substring(with: match.range)
        return String(matched.dropFirst().dropLast())
    }
    
}

enum MessageMentionSupport {
    
    static func resolveIncomingMentions(
        content: String?,
        category: String,
        senderID: String,
        quoteMessageID: String?,
        account: MessagingAccountContext,
        userStore: UserStore,
    ) async throws(StorageError) -> (mentionsJSON: Data, hasRead: Bool)? {
        var mentions: [String: String]
        if category.hasSuffix("_TEXT"), let content, !content.isEmpty {
            let numbers = MessageMentionDetector.identityNumbers(from: content)
            mentions = try await userStore.users.fetchMentionsMap(identityNumbers: numbers)
        } else {
            mentions = [:]
        }
        if senderID != account.userID,
           let quoteMessageID,
           !quoteMessageID.isEmpty,
           let quoted = try await userStore.messages.fetch(id: quoteMessageID),
           quoted.status != MessageStatus.failed.rawValue,
           quoted.userID == account.userID
        {
            let fullName: String
            if !account.fullName.isEmpty {
                fullName = account.fullName
            } else {
                fullName = try await userStore.users.fetchFullNames(userIDs: [account.userID])[account.userID] ?? ""
            }
            mentions[account.identityNumber] = fullName
        }
        guard !mentions.isEmpty, let encoded = try? JSONEncoder.default.encode(mentions) else {
            return nil
        }
        let hasRead = senderID == account.userID || mentions[account.identityNumber] == nil
        return (encoded, hasRead)
    }
    
    static func resolveIncomingMentionsSync(
        content: String?,
        category: String,
        senderID: String,
        quoteMessageID: String?,
        account: MessagingAccountContext,
        userStore: UserStore,
    ) throws(StorageError) -> (mentionsJSON: Data, hasRead: Bool)? {
        var mentions: [String: String]
        if category.hasSuffix("_TEXT"), let content, !content.isEmpty {
            let numbers = MessageMentionDetector.identityNumbers(from: content)
            mentions = try userStore.users.fetchMentionsMapSync(identityNumbers: numbers)
        } else {
            mentions = [:]
        }
        if senderID != account.userID,
           let quoteMessageID,
           !quoteMessageID.isEmpty,
           let quoted = try userStore.messages.fetchSync(id: quoteMessageID),
           quoted.status != MessageStatus.failed.rawValue,
           quoted.userID == account.userID
        {
            let fullName: String
            if !account.fullName.isEmpty {
                fullName = account.fullName
            } else {
                fullName = try userStore.users.fetchFullNamesSync(userIDs: [account.userID])[account.userID] ?? ""
            }
            mentions[account.identityNumber] = fullName
        }
        guard !mentions.isEmpty, let encoded = try? JSONEncoder.default.encode(mentions) else {
            return nil
        }
        let hasRead = senderID == account.userID || mentions[account.identityNumber] == nil
        return (encoded, hasRead)
    }
    
    static func resolvePinNoticeMentions(
        content: String?,
        category: String,
        userStore: UserStore,
    ) async throws(StorageError) -> Data? {
        guard category.hasSuffix("_TEXT"), let content, !content.isEmpty else {
            return nil
        }
        let numbers = MessageMentionDetector.identityNumbers(from: content)
        let mentions = try await userStore.users.fetchMentionsMap(identityNumbers: numbers)
        guard !mentions.isEmpty else {
            return nil
        }
        return try? JSONEncoder.default.encode(mentions)
    }
    
    static func groupBotRecipient(
        content: String,
        conversationID: String,
        userStore: UserStore,
    ) async throws(StorageError) -> (userID: String, category: MessageCategory?)? {
        guard let number = MessageMentionDetector.groupBotIdentityNumber(from: content),
              let bot = try await userStore.users.fetchParticipantApp(conversationID: conversationID, identityNumber: number)
        else {
            return nil
        }
        return (bot.userID, bot.supportsEncryption.map { $0 ? .encryptedText : .plainText })
    }
    
}
