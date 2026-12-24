import Foundation

public enum AppCardContentConverter {
    
    // Due to historical reasons, we are using different serialization between local and outsend ones
    
    public static func generalAppCard(from localAppCard: String?) -> String? {
        localAppCard.flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) }
    }
    
    public static func localAppCard(from generalAppCard: String?) -> String? {
        generalAppCard.map { Data($0.utf8).base64EncodedString() }
    }
    
}
