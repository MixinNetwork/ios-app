import MessagingEngine
import UIKit
import MixinClient

extension MessageCategory {
    
    static func iconImage(forMessageCategoryString category: String) -> UIImage? {
        if category.hasSuffix("_IMAGE") {
            return R.image.ic_message_photo()
        } else if category.hasSuffix("_STICKER") {
            return R.image.ic_message_sticker()
        } else if category.hasSuffix("_CONTACT") {
            return R.image.ic_message_contact()
        } else if category.hasSuffix("_DATA") {
            return R.image.ic_message_file()
        } else if category.hasSuffix("_VIDEO") {
            return R.image.ic_message_video()
        } else if category.hasSuffix("_LIVE") {
            return R.image.ic_message_live()
        } else if category.hasSuffix("_AUDIO") {
            return R.image.ic_message_audio()
        } else if category.hasSuffix("_POST") {
            return R.image.ic_message_post()
        } else if category.hasSuffix("_LOCATION") {
            return R.image.ic_message_location()
        } else if category.hasSuffix("_TRANSCRIPT") {
            return R.image.ic_message_transcript()
        } else if ["SYSTEM_ACCOUNT_SNAPSHOT", "SYSTEM_SAFE_SNAPSHOT", "SYSTEM_SAFE_INSCRIPTION"].contains(category) {
            return R.image.ic_message_transfer()
        } else if ["WEBRTC_", "KRAKEN_"].contains(where: category.hasPrefix(_:)) {
            return R.image.ic_message_call()
        } else if category == MessageCategory.messageRecall.rawValue {
            return R.image.ic_message_recalled()
        } else if category == MessageCategory.appButtonGroup.rawValue || category == MessageCategory.appCard.rawValue {
            return R.image.ic_message_bot_menu()
        } else {
            return nil
        }
    }
    
}
