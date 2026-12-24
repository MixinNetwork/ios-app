enum NotificationPreview {
    
    static func text(
        category: String,
        content: String,
        userFullName: String,
        includeSender: Bool,
        snapshotType: String?,
    ) -> String {
        if category.hasSuffix("_TEXT") || category.hasSuffix("_POST") {
            if includeSender {
                return "\(userFullName): \(content)"
            } else {
                return content
            }
        } else if category.hasSuffix("_IMAGE") {
            if includeSender {
                return R.string.localizable.alert_key_group_image_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_image_message()
            }
        } else if category.hasSuffix("_VIDEO") {
            if includeSender {
                return R.string.localizable.alert_key_group_video_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_video_message()
            }
        } else if category.hasSuffix("_LIVE") {
            if includeSender {
                return R.string.localizable.alert_key_group_live_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_live_message()
            }
        } else if category.hasSuffix("_AUDIO") {
            if includeSender {
                return R.string.localizable.alert_key_group_audio_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_audio_message()
            }
        } else if category.hasSuffix("_DATA") {
            if includeSender {
                return R.string.localizable.alert_key_group_data_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_data_message()
            }
        } else if category.hasSuffix("_STICKER") {
            if includeSender {
                return R.string.localizable.alert_key_group_sticker_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_sticker_message()
            }
        } else if category.hasSuffix("_CONTACT") {
            if includeSender {
                return R.string.localizable.alert_key_group_contact_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_contact_message()
            }
        } else if category.hasSuffix("_LOCATION") {
            if includeSender {
                return R.string.localizable.alert_key_group_location_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_location_message()
            }
        } else if category.hasPrefix("KRAKEN_") {
            return R.string.localizable.alert_key_group_audio_invite_message(userFullName)
        } else if category == "SYSTEM_ACCOUNT_SNAPSHOT" {
            switch snapshotType {
            case "deposit":
                return R.string.localizable.content_deposit()
            case "transfer":
                return R.string.localizable.alert_key_contact_transfer_message()
            case "withdrawal":
                return R.string.localizable.content_withdrawal()
            case "fee":
                return R.string.localizable.content_fee()
            case "rebate":
                return R.string.localizable.content_rebate()
            default:
                return R.string.localizable.you_have_a_new_message()
            }
        } else if category == "SYSTEM_SAFE_SNAPSHOT" {
            return R.string.localizable.alert_key_contact_transfer_message()
        } else if category == "SYSTEM_SAFE_INSCRIPTION" {
            return R.string.localizable.alert_key_contact_collectible_message()
        } else if category == "WEBRTC_AUDIO_OFFER" {
            return R.string.localizable.alert_key_contact_audio_call_message()
        } else if category == "WEBRTC_AUDIO_CANCEL" {
            return R.string.localizable.voice_call_cancelled()
        } else if category.hasSuffix("_TRANSCRIPT") {
            if includeSender {
                return R.string.localizable.alert_key_group_transcript_message(userFullName)
            } else {
                return R.string.localizable.alert_key_contact_transcript_message()
            }
        } else if category == "MESSAGE_PIN" {
            return R.string.localizable.pinned_a_general(userFullName)
        } else {
            return R.string.localizable.you_have_a_new_message()
        }
    }
    
}
