import Foundation

public enum MixinKeys {
    
    public enum Foursquare {
        public static let clientID = values.foursquare.clientID
        public static let clientSecret = values.foursquare.clientSecret
    }
    
    public static let reCaptcha = values.reCaptcha
    public static let hCaptcha = values.hCaptcha
    public static let giphy = values.giphy
    public static let walletConnect = values.walletConnect
    public static let appsFlyer = values.appsFlyer
    public static let geeTest = values.geeTest
    public static let testAccountPrefix = values.testAccountPrefix
    public static let bugsnag = values.bugsnag
    
}

extension MixinKeys {
    
    private struct Values: Decodable, Sendable {
        
        struct FoursquareValues: Decodable, Sendable {
            
            let clientID: String
            let clientSecret: String
            
            enum CodingKeys: String, CodingKey {
                case clientID = "ClientID"
                case clientSecret = "ClientSecret"
            }
            
        }
        
        let foursquare: FoursquareValues
        let reCaptcha: String
        let hCaptcha: String
        let giphy: String
        let walletConnect: String
        let appsFlyer: String
        let geeTest: String
        let testAccountPrefix: String
        let bugsnag: String
        
        enum CodingKeys: String, CodingKey {
            case foursquare = "Foursquare"
            case reCaptcha = "ReCaptcha"
            case hCaptcha = "hCaptcha"
            case giphy = "Giphy"
            case walletConnect = "WalletConnect"
            case appsFlyer = "AppsFlyer"
            case geeTest = "GeeTest"
            case testAccountPrefix = "TestAccountPrefix"
            case bugsnag = "Bugsnag"
        }
        
    }
    
    private static let values: Values = {
        let url = Bundle.main.url(forResource: "Mixin-Keys", withExtension: "plist")!
        let data = try! Data(contentsOf: url)
        return try! PropertyListDecoder().decode(Values.self, from: data)
    }()
    
}
