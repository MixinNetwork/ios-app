import Foundation

enum Web3TransactionDAO {
    
    enum UserInfoKey {
        static let transactions = "s"
        static let sponsorTxID = "stid"
    }
    
    enum Offset: CustomDebugStringConvertible {
        
        case before(offset: Web3Transaction, includesOffset: Bool)
        case after(offset: Web3Transaction, includesOffset: Bool)
        
        var debugDescription: String {
            switch self {
            case .before(let offset, let includesOffset):
                "<Offset before: \(offset), include: \(includesOffset)>"
            case .after(let offset, let includesOffset):
                "<Offset after: \(offset), include: \(includesOffset)>"
            }
        }
        
    }
    
    static let transactionDidUpdateNotification = Notification.Name("one.mixin.services.Web3TransactionDAO.TransactionDidUpdate")
    
}
