import Foundation

extension Data {
    
    public init?<S: StringProtocol>(base64URLEncoded string: S) {
        var str = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = str.count % 4
        if remainder != 0 {
            str.append(String(repeating: "=", count: 4 - remainder))
        }
        self.init(base64Encoded: str, options: .ignoreUnknownCharacters)
    }
    
    public func base64RawURLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    
}
