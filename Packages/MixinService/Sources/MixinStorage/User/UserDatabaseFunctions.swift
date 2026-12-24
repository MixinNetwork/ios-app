import Foundation
import GRDB

public enum UserDatabaseFunctions {
    
    static func uuidTokenString(uuidString: String) -> String {
        var bytes = Array(uuidString.utf8)
        let count = min(36, bytes.count)
        for index in 0..<count {
            if bytes[index] == 0x2D { // '-'
                bytes[index] = 0x7A // 'z'
            } else if bytes[index] >= 0x30 && bytes[index] <= 0x39 {
                bytes[index] &+= 55
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    
    static func uuidString(uuidTokenString: String) -> String {
        var bytes = Array(uuidTokenString.utf8)
        let count = min(36, bytes.count)
        for index in 0..<count {
            if bytes[index] == 0x7A { // 'z'
                bytes[index] = 0x2D // '-'
            } else if bytes[index] > 0x66 { // 'f'
                bytes[index] &-= 55
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    
    static func unixTimeInMilliseconds(iso8601: String) -> String? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: iso8601) {
            return String(Int(date.timeIntervalSince1970 * 1000))
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: iso8601) {
            return String(Int(date.timeIntervalSince1970 * 1000))
        }
        return nil
    }
    
    static func ftsContent(
        category: String,
        content: String?,
        name: String?,
        caption: String?,
    ) -> String? {
        if category.hasSuffix("_DATA") {
            return name
        }
        if category.hasSuffix("_TEXT") || category.hasSuffix("_POST") {
            return content
        }
        if category.hasSuffix("_IMAGE") {
            return caption
        }
        return nil
    }
    
    static let uuidToToken = DatabaseFunction(
        "utot",
        argumentCount: 1,
        pure: true,
    ) { values -> String? in
        switch values.first?.storage {
        case let .string(text):
            return uuidTokenString(uuidString: text)
        default:
            return nil
        }
    }
    
    static let tokenToUUID = DatabaseFunction(
        "ttou",
        argumentCount: 1,
        pure: true,
    ) { values -> String? in
        switch values.first?.storage {
        case let .string(text):
            return uuidString(uuidTokenString: text)
        default:
            return nil
        }
    }
    
    static let iso8601ToUnixTime = DatabaseFunction(
        "i8tout",
        argumentCount: 1,
        pure: true,
    ) { values -> String? in
        switch values.first?.storage {
        case let .string(text):
            return unixTimeInMilliseconds(iso8601: text)
        default:
            return nil
        }
    }
    
    static let ftsContent = DatabaseFunction(
        "fts_content",
        argumentCount: 5,
        pure: true,
    ) { values -> String? in
        guard values.count == 5,
              let category = values[1].storage.value as? String
        else {
            return nil
        }
        let content = values[2].storage.value as? String
        let name = values[3].storage.value as? String
        let caption = values[4].storage.value as? String
        return ftsContent(
            category: category,
            content: content,
            name: name,
            caption: caption,
        )
    }
    
}
