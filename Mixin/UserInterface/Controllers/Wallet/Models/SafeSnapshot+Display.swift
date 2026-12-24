import UIKit
import MixinClient

extension SafeSnapshot {
    
    enum Color {
        static let send = R.color.market_red()!
        static let receive = R.color.market_green()!
        static let pending = R.color.text_secondary()!
    }
    
    var decimalAmount: Decimal { Decimal(string: amount, locale: .enUSPOSIX) ?? 0 }
    
    var utf8DecodedMemo: String? {
        if let data = Data(hexEncodedString: memo) {
            return String(data: data, encoding: .utf8)
        } else {
            return nil
        }
    }
    
    var isInscription: Bool {
        !(inscriptionHash?.isEmpty ?? true)
    }
    
    func amountColor() -> UIColor {
        switch SnapshotType(rawValue: type) {
        case .pending:
            Color.pending
        default:
            if let withdrawal, withdrawal.hash.isEmpty {
                Color.pending
            } else if amount.hasMinusPrefix {
                Color.send
            } else {
                Color.receive
            }
        }
    }
    
}

extension SafeSnapshot.Deposit {
    
    var compactSender: String {
        Address.compactRepresentation(of: sender)
    }
    
}

extension SafeSnapshot.Withdrawal {
    
    var compactReceiver: String {
        Address.compactRepresentation(of: receiver)
    }
    
}
