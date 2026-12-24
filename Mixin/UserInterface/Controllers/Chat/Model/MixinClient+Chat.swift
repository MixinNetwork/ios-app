import MixinClient

extension MixinClient {
    
    nonisolated func enqueueMessage(
        _ message: Message,
        children: [TranscriptMessage]?,
        owner: UserItem?,
        isGroup: Bool,
        silent: Bool,
        expireIn: Int64,
    ) async throws {
        let recipient: OutgoingMessageRequest.Recipient
        if isGroup {
            recipient = .group
        } else if let owner {
            if owner.isBot {
                let app = try await apps.fetch(userID: owner.userId)
                recipient = .bot(id: owner.userId, capabilities: app?.capabilities ?? [])
            } else {
                recipient = .contact(id: owner.userId)
            }
        } else {
            throw MessagingEngineError.invalidConversation(message.conversationID)
        }
        let request = try OutgoingMessageRequest(
            message: message,
            children: children,
            recipient: recipient,
            attachments: attachments,
            silent: silent,
            expireIn: expireIn,
        )
        _ = try await enqueueMessage(request)
    }
    
}
