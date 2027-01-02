import Foundation
import GRDB

final class MixinTokenizer: FTS5WrapperTokenizer {
    
    private enum CharType {
        case asciiDigits
        case grouping
        case nonGrouping
    }
    
    static let name = "mixin"
    
    let wrappedTokenizer: FTS5Tokenizer
    
    required init(db: GRDB.Database, arguments: [String]) throws {
        let components = [
            "unicode61",
            "remove_diacritics",
            "2",
        ]
        let descriptor = FTS5TokenizerDescriptor(components: components)
        self.wrappedTokenizer = try db.makeTokenizer(descriptor)
    }
    
    func accept(
        token: String,
        flags: FTS5TokenFlags,
        for tokenization: FTS5Tokenization,
        tokenCallback: (String, FTS5TokenFlags) throws -> Void,
    ) throws {
        guard !token.isEmpty else {
            return
        }
        var index = token.startIndex
        var groupingBuffer: [Character] = []
        var groupingType: CharType = .asciiDigits
        
        while index < token.endIndex {
            let char = token[index]
            let charType: CharType
            if let value = char.asciiValue {
                if 0x30...0x39 ~= value {
                    charType = .asciiDigits
                } else {
                    charType = .grouping
                }
            } else {
                let firstUnicodeScalar = char.unicodeScalars[char.unicodeScalars.startIndex]
                let firstCodepoint = firstUnicodeScalar.value
                let needsSplitting = 0x2E80...0xA4CF ~= firstCodepoint
                    || 0x0E00...0x0E7F ~= firstCodepoint
                    || 0x0E80...0x0EFF ~= firstCodepoint
                    || 0x0F00...0x0FFF ~= firstCodepoint
                    || 0x1000...0x109F ~= firstCodepoint
                    || 0x1780...0x17FF ~= firstCodepoint
                    || 0x1100...0x11FF ~= firstCodepoint
                    || 0xA900...0xA92F ~= firstCodepoint
                    || 0xA930...0xA95F ~= firstCodepoint
                    || 0xA960...0xA97F ~= firstCodepoint
                    || 0xA9E0...0xA9FF ~= firstCodepoint
                    || 0xAA60...0xAA7F ~= firstCodepoint
                    || 0xAC00...0xD7AF ~= firstCodepoint
                    || 0xD7B0...0xD7FF ~= firstCodepoint
                    || 0xF900...0xFAFF ~= firstCodepoint
                    || 0xFE30...0xFE4F ~= firstCodepoint
                    || firstUnicodeScalar.properties.isEmoji
                charType = needsSplitting ? .nonGrouping : .grouping
            }
            if charType != groupingType {
                if !groupingBuffer.isEmpty {
                    try tokenCallback(String(groupingBuffer), [])
                    groupingBuffer = []
                }
                groupingType = charType
            }
            switch charType {
            case .asciiDigits, .grouping:
                groupingBuffer.append(char)
            case .nonGrouping:
                try tokenCallback(String(char), [])
            }
            index = token.index(after: index)
        }
        
        if !groupingBuffer.isEmpty {
            try tokenCallback(String(groupingBuffer), [])
        }
    }
    
}
