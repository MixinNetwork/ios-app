import Foundation
import MixinFoundation

public struct ClientHeaders: Sendable {
    
    public static func defaultUserAgent() -> String {
        let osVersion = Device.current.osVersion
        let languageCode = Locale.current.language.languageCode?.identifier ?? ""
        let regionCode = Locale.current.region?.identifier ?? ""
        return "Mixin/\(Bundle.main.shortVersionString) (iOS \(osVersion); \(Device.current.machineName); \(languageCode)-\(regionCode))"
    }
    
    private let deviceID: String
    private let userAgent: String
    private let acceptLanguage: String
    
    init(deviceID: String) {
        let languageCode = Locale.current.language.languageCode?.identifier ?? ""
        
        self.deviceID = deviceID
        self.userAgent = Self.defaultUserAgent()
        self.acceptLanguage = languageCode.isEmpty ? "en" : languageCode
    }
    
    func apply(to request: inout URLRequest) {
        request.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if !deviceID.isEmpty {
            request.setValue(deviceID, forHTTPHeaderField: "Mixin-Device-Id")
        }
    }
    
}
