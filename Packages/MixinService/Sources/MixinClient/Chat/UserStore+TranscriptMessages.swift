import MixinStorage

extension UserStore.TranscriptMessagesTable {
    
    public func fetchItems(
        id: String,
        messageID: String?,
    ) async throws(Executor.DatabaseFailure) -> sending [MessageItem] {
        try await database.readChat { snapshot in
            let items = try snapshot.transcript(MessageItem.self, id: id, messageID: messageID)
            for item in items {
                if let data = item.quoteContent, let content = String(data: data, encoding: .utf8) {
                    item.quoteContent = QuoteContentConverter.localQuoteContent(from: content)
                }
                if let data = item.mentionsJson, let mentions = String(data: data, encoding: .utf8) {
                    item.mentionsJson = MentionConverter.localMention(from: mentions)
                }
                if item.category == MessageCategory.appCard.rawValue {
                    item.content = AppCardContentConverter.localAppCard(from: item.content)
                }
            }
            return items
        }
    }
    
}
