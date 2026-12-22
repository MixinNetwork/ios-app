import Foundation
import MixinFoundation

enum RecentMarketSearch: Codable, Equatable {
    case crypto(coinID: String)
    case perps(marketID: String)
}

extension RecentMarketSearch: RawRepresentable {
    
    init?(rawValue: Data) {
        if let object = try? JSONDecoder.default.decode(RecentMarketSearch.self, from: rawValue) {
            self = object
        } else {
            return nil
        }
    }
    
    var rawValue: Data {
        if let data = try? JSONEncoder.default.encode(self) {
            return data
        } else {
            return Data()
        }
    }
    
}
