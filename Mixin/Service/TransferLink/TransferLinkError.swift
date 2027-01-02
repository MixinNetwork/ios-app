import Foundation

enum TransferLinkError: Error {
    case notTransferLink
    case invalidFormat
    case assetNotFound
    case alreadyPaid
    case requestError(Error)
    case mismatchedAmount
}

extension TransferLinkError: LocalizedError {
    
    var errorDescription: String? {
        switch self {
        case .notTransferLink, .invalidFormat, .mismatchedAmount:
            R.string.localizable.invalid_payment_link()
        case .assetNotFound:
            R.string.localizable.asset_not_found()
        case .alreadyPaid:
            R.string.localizable.pay_paid()
        case let .requestError(error):
            error.localizedDescription
        }
    }
    
}
