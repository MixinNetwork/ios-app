import UIKit
import MixinClient

extension URLRouter {
    
    func openInscription(hash: String) {
        withProgress {
            let client = session.client
            let controller: InscriptionViewController
            if let output = try await client.inscriptionOutputs(hash: hash, keyword: nil, limit: 1).first {
                controller = InscriptionViewController(session: session, output: output)
            } else {
                let item = try await resolveInscription(hash: hash)
                controller = InscriptionViewController(session: session, inscription: item)
            }
            navigationController?.pushViewController(controller, animated: true)
        }
    }
    
    func inscriptionPayment(
        hash: String,
        link: SafePaymentURL,
        destination: Payment.TransferDestination,
    ) async throws -> Payment {
        let client = session.client
        guard let result = try await client.inscriptionOutputs(hash: hash, keyword: nil, limit: 1).first else {
            throw RouteError(R.string.localizable.not_found())
        }
        let output = result.output
        guard let amount = output.decimalAmount,
              let assetID = try await client.assetID(kernelAssetID: output.asset) else {
            throw RouteError(R.string.localizable.invalid_payment_link())
        }
        let item = try await resolveInscription(hash: hash)
        let context: Payment.InscriptionContext
        if let requested = link.amount, requested != amount {
            guard requested > 0, requested < amount, link.asset == assetID,
                  case .user(let receiver) = destination, receiver.relationship == User.Relationship.me.rawValue else {
                throw RouteError(R.string.localizable.invalid_payment_link())
            }
            context = .release(amount: .half, output: output, outputAmount: amount, item: item)
        } else {
            context = .init(operation: .transfer, output: output, outputAmount: amount, item: item)
        }
        let token = try await AddressValidator.syncToken(session: session, assetID: assetID)
        return .inscription(
            currency: client.fiatCurrency,
            traceID: link.trace,
            token: token,
            memo: link.memo,
            context: context,
        )
    }
    
    private func resolveInscription(hash: String) async throws -> InscriptionItem {
        let client = session.client
        if let local = try await client.inscriptions.item(hash: hash) {
            return local
        }
        try await client.withMessaging { engine in
            try await engine.refreshInscription(hash: hash)
        }
        guard let item = try await client.inscriptions.item(hash: hash) else {
            throw RouteError(R.string.localizable.not_found())
        }
        return item
    }
    
}
