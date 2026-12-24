import Foundation

public enum AppButtonGroupContentConverter {
    
    // Due to historical reasons, we are using different serialization between local and outsend ones
    
    public static func generalAppButtonGroup(from localAppButtonGroup: String?) -> String? {
        localAppButtonGroup.flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) }
    }
    
    public static func localAppButtonGroup(from generalAppButtonGroup: String?) -> String? {
        generalAppButtonGroup.map { Data($0.utf8).base64EncodedString() }
    }
    
}
