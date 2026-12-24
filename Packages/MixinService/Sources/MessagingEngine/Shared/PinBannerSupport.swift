import Foundation
import MixinFoundation
import MixinStorage
import os

enum PinBannerSupport {
    
    private static let lock = OSAllocatedUnfairLock()
    
    static func setBanner(
        noticeMessageID: String,
        conversationID: String,
        userDefaults: AccountUserDefaults,
    ) {
        lock.withLock {
            var banners = userDefaults.user[.pinMessageBanners]
            banners[conversationID] = noticeMessageID
            userDefaults.user[.pinMessageBanners] = banners
        }
    }
    
    static func clearBannerIfMatching(
        referencedMessageIDs: [String],
        conversationID: String,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
    ) async throws(StorageError) {
        guard !referencedMessageIDs.isEmpty else {
            return
        }
        guard let bannerMessageID = userDefaults.user[.pinMessageBanners][conversationID] else {
            return
        }
        let quotedID = try await userStore.messages.fetchQuoteMessageID(messageID: bannerMessageID)
        if let quotedID, referencedMessageIDs.contains(quotedID) {
            lock.withLock {
                var banners = userDefaults.user[.pinMessageBanners]
                guard banners[conversationID] == bannerMessageID else {
                    return
                }
                banners.removeValue(forKey: conversationID)
                userDefaults.user[.pinMessageBanners] = banners
            }
        }
    }
    
}
