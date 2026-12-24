import Foundation
import MixinClient

enum ReceiveMessageSource: String {
    case everybody = "EVERYBODY"
    case contacts = "CONTACTS"
}

enum AcceptConversationSource: String {
    case everybody = "EVERYBODY"
    case contacts = "CONTACTS"
}

enum AcceptSearchSource: String {
    case everybody = "EVERYBODY"
    case contacts = "CONTACTS"
    case nobody = "NOBODY"
}

extension Account {
    
    var hasSaltExported: Bool {
        if let date = DateFormatter.iso8601Full.date(from: saltExportedAt) {
            date.timeIntervalSince1970 >= 0
        } else {
            false
        }
    }
    
    var hasEmptyName: Bool {
        fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
}
