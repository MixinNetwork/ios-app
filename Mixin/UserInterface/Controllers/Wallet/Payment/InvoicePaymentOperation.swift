import Foundation
import MixinClient

protocol InvoicePaymentOperationTransaction {
    
    var entry: Invoice.Entry { get }
    var token: MixinTokenItem { get }
    
}

protocol InvoicePaymentOperation {
    
    associatedtype Transaction: InvoicePaymentOperationTransaction
    
    var session: SignedInSession { get }
    var destination: Payment.TransferDestination { get }
    var transactions: [Transaction] { get }
    var memo: TransferExtra? { get }
    
    func start(pin: String) async throws
    
}
