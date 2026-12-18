import Foundation
import MixinServices

struct GlobalMarket: InstanceInitializable {
    
    let marketCap: Decimal
    let marketCapChangePercentage: Decimal
    let volume: Decimal
    let volumeChangePercentage: Decimal
    let dominance: String
    let dominancePercentage: Decimal
    let fearAndGreedIndex: String?
    
}

extension GlobalMarket: Codable {
    
    enum CodingKeys: String, CodingKey {
        case marketCap = "market_cap"
        case marketCapChangePercentage = "market_cap_change_percentage"
        case volume = "volume"
        case volumeChangePercentage = "volume_change_percentage"
        case dominance = "dominance"
        case dominancePercentage = "dominance_percentage"
        case fearAndGreedIndex = "fear_and_greed_index"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.marketCap = try container.decode(Decimal.self, forKey: .marketCap)
        self.marketCapChangePercentage = try container.decode(Decimal.self, forKey: .marketCapChangePercentage)
        self.volume = try container.decode(Decimal.self, forKey: .volume)
        self.volumeChangePercentage = try container.decode(Decimal.self, forKey: .volumeChangePercentage)
        self.dominance = try container.decode(String.self, forKey: .dominance)
        self.dominancePercentage = try container.decode(Decimal.self, forKey: .dominancePercentage)
        if let stringValue = try? container.decodeIfPresent(String.self, forKey: .fearAndGreedIndex) {
            self.fearAndGreedIndex = stringValue
        } else if let intValue = try? container.decodeIfPresent(Int.self, forKey: .fearAndGreedIndex) {
            self.fearAndGreedIndex = String(intValue)
        } else if let doubleValue = try? container.decodeIfPresent(Double.self, forKey: .fearAndGreedIndex) {
            self.fearAndGreedIndex = String(Int(doubleValue.rounded()))
        } else {
            self.fearAndGreedIndex = nil
        }
    }
    
}

extension GlobalMarket: LosslessStringConvertible {
    
    init?(_ description: String) {
        if let data = description.data(using: .utf8),
           let market = try? JSONDecoder.default.decode(GlobalMarket.self, from: data)
        {
            self.init(instance: market)
        } else {
            return nil
        }
    }
    
    var description: String {
        if let data = try? JSONEncoder.default.encode(self),
           let string = String(data: data, encoding: .utf8)
        {
            return string
        } else {
            return ""
        }
    }
    
}
