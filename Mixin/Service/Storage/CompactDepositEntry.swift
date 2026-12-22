import Foundation
import GRDB
import MixinStorage

struct CompactDepositEntry {
    
    let destination: String
    let tag: String?
    
}

extension CompactDepositEntry: Decodable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case destination
        case tag
    }
    
}

extension CompactDepositEntry: CustomDebugStringConvertible {
    
    var debugDescription: String {
        let tagDescription: String
        if let tag {
            if tag.isEmpty {
                tagDescription = "(empty)"
            } else {
                tagDescription = tag
            }
        } else {
            tagDescription = "(null)"
        }
        return "<CompactDepositEntry dest: \(destination), tag: \(tagDescription)>"
    }
    
}
