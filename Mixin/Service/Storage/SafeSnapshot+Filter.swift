import Foundation
import MixinClient

extension SafeSnapshot {
    
    enum Order: Sendable {
        case newest
        case oldest
        case mostValuable
        case biggestAmount
    }
    
    enum Offset: Sendable {
        case before(offset: SafeSnapshot, tokenUSDPrice: Decimal?, includesOffset: Bool)
        case after(offset: SafeSnapshot, tokenUSDPrice: Decimal?, includesOffset: Bool)
    }
    
    enum DisplayType: Sendable {
        case deposit
        case withdrawal
        case transfer
        case pending
    }
    
    var displayTypes: Set<DisplayType> {
        if deposit != nil {
            if type == SnapshotType.pending.rawValue {
                [.deposit, .pending]
            } else {
                [.deposit]
            }
        } else if withdrawal != nil {
            [.withdrawal]
        } else {
            [.transfer]
        }
    }
    
    struct Filter: CustomStringConvertible {
        
        // For array-type properties, when the value is empty,
        // it indicates that this filter should not be applied.
        
        var type: SafeSnapshot.DisplayType?
        var tokens: [MixinTokenItem]
        var users: [UserItem]
        var addresses: [AddressItem]
        var startDate: Date?
        var endDate: Date?
        
        var description: String {
            "<Filter type: \(String(describing: type)), tokens: \(tokens.map(\.symbol)), users: \(users.map(\.fullName)), addresses: \(addresses.map(\.label)), startDate: \(String(describing: startDate)), endDate: \(String(describing: endDate))>"
        }
        
        init(
            type: SafeSnapshot.DisplayType? = nil,
            tokens: [MixinTokenItem] = [],
            users: [UserItem] = [],
            addresses: [AddressItem] = [],
            startDate: Date? = nil,
            endDate: Date? = nil
        ) {
            self.type = type
            self.tokens = tokens
            self.users = users
            self.addresses = addresses
            self.startDate = startDate
            self.endDate = endDate
        }
        
        func isIncluded(snapshot: SafeSnapshot) -> Bool {
            var isIncluded = true
            if let type {
                isIncluded = isIncluded && snapshot.displayTypes.contains(type)
            }
            if !tokens.isEmpty {
                isIncluded = isIncluded && tokens.contains(where: { $0.assetID == snapshot.assetID })
            }
            if !users.isEmpty {
                isIncluded = isIncluded && users.contains(where: { $0.userId == snapshot.opponentID })
            }
            if !addresses.isEmpty {
                isIncluded = isIncluded && addresses.contains(where: { address in
                    snapshot.deposit?.sender == address.destination || snapshot.withdrawal?.receiver == address.destination
                })
            }
            if let startDate {
                isIncluded = isIncluded && Date(rfc3339: snapshot.createdAt).map({ $0 >= startDate }) ?? false
            }
            if let endDate {
                isIncluded = isIncluded && Date(rfc3339: snapshot.createdAt).map({ $0 <= endDate }) ?? false
            }
            return isIncluded
        }
        
    }
    
}
