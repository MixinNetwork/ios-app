import Foundation

enum MessagingTextSupport {
    
    static let maxTextByteCount = 64 * 1024
    
    static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else {
            return text
        }
        var byteCount = 0
        var endIndex = text.startIndex
        for index in text.indices {
            let nextIndex = text.index(after: index)
            let charBytes = text[index..<nextIndex].utf8.count
            if byteCount + charBytes > maxBytes {
                break
            }
            byteCount += charBytes
            endIndex = nextIndex
        }
        return String(text[..<endIndex])
    }
    
}
