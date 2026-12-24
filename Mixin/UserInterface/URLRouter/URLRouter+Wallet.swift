import UIKit
import MixinClient

extension URLRouter {
    
    func openWithdrawal(_ string: String) -> Bool {
        guard ExternalTransfer.isDecodable(raw: string), let home else {
            return false
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        AddressValidator.validate(session: session, string: string, withdrawing: nil) { result in
            switch result {
            case .tagNeeded:
                hud.set(style: .error, text: R.string.localizable.invalid_payment_link())
                hud.scheduleAutoHidden()
            case let .addressVerified(token, destination):
                hud.hide()
                let input = WithdrawInputAmountViewController(session: session, tokenItem: token, destination: destination)
                navigationController?.pushViewController(afterRoot: input)
            case let .insufficientBalance(withdrawing, fee, destination):
                hud.hide()
                let insufficient = InsufficientBalanceViewController(
                    session: session,
                    intent: .withdraw(withdrawing: withdrawing, fee: fee),
                    receiver: .withdrawal(destination),
                )
                home.present(insufficient, animated: true)
            case let .withdrawPayment(payment, destination, fee):
                payment.checkPreconditions(
                    session: session,
                    withdrawTo: destination,
                    fee: fee,
                    on: home,
                ) { reason in
                    if let message = reason.message {
                        hud.set(style: .error, text: message)
                        hud.scheduleAutoHidden()
                    } else {
                        hud.hide()
                    }
                } onSuccess: { operation, issues in
                    hud.hide()
                    let preview = WithdrawPreviewViewController(issues: issues, operation: operation, amountDisplay: .byToken)
                    preview.manipulateNavigationStackOnFinished = false
                    home.present(preview, animated: true)
                }
            }
        } onFailure: { error in
            hud.set(style: .error, text: error.localizedDescription)
            hud.scheduleAutoHidden()
        }
        return true
    }
    
    func openAddress(_ url: URL) -> Bool {
        let queries = url.getKeyVals()
        guard let assetID = queries["asset"], UUID.isValidLowercasedUUIDString(assetID) else {
            return false
        }
        withProgress {
            let token = try await AddressValidator.syncToken(session: session, assetID: assetID)
            let preview: EditAddressPreviewViewController
            if queries["action"]?.lowercased() == "delete" {
                guard let id = queries["address"], UUID.isValidLowercasedUUIDString(id) else {
                    return
                }
                let address: Address
                if let cached = try await session.client.withdrawalAddress(id: id) {
                    address = cached
                } else {
                    do {
                        address = try await session.client.http.withdrawalAddress(id: id)
                    } catch HTTPClient.HTTPClientError.response(.notFound) {
                        throw RouteError(R.string.localizable.address_not_found())
                    }
                    try await session.client.saveWithdrawalAddresses([address])
                }
                preview = EditAddressPreviewViewController(
                    session: session,
                    token: token,
                    label: address.label,
                    destination: address.destination,
                    tag: address.tag,
                    action: .delete(id: address.addressId),
                )
            } else {
                guard let label = queries["label"], let destination = queries["destination"],
                      !label.isEmpty, !destination.isEmpty else {
                    return
                }
                let tag = queries["tag"] ?? ""
                let address = try await session.client.withdrawalAddress(chainID: token.chainID, destination: destination, tag: tag)
                preview = EditAddressPreviewViewController(
                    session: session,
                    token: token,
                    label: label,
                    destination: destination,
                    tag: tag,
                    action: address == nil ? .add : .update,
                )
            }
            home?.present(preview, animated: true)
        }
        return true
    }
    
    func openMultisig(_ link: MultisigURL) {
        withProgress {
            let client = session.client
            let response = try await client.http.multisig(id: link.id)
            guard response.revokedBy.isNilOrEmpty else {
                throw RouteError(R.string.localizable.multisig_revoked())
            }
            let recipient = response.receivers.first { $0.membersHash != response.sendersHash } ?? response.receivers.first
            guard let receiver = recipient, !receiver.members.isEmpty,
                  let amount = Decimal(string: response.amount, locale: .enUSPOSIX),
                  let index = response.senders.firstIndex(of: client.userID) else {
                throw RouteError(R.string.localizable.invalid_payment_link())
            }
            let assetID: String
            switch response.safe?.operation {
            case .transaction(let transaction):
                assetID = transaction.assetID
            case .recovery:
                throw RouteError(R.string.localizable.invalid_payment_link())
            case nil:
                assetID = response.assetID
            }
            let token = try await AddressValidator.syncToken(session: session, assetID: assetID)
            let senders = try await resolveUsers(response.senders)
            let members = try await resolveUsers(receiver.members)
            let state: MultisigPreviewViewController.State
            if response.signers.count >= response.sendersThreshold {
                state = .paid
            } else if link.action == .sign && response.signers.contains(client.userID) {
                state = .signed
            } else {
                state = .pending
            }
            let recipientLabels: [String: String]
            if case .transaction = response.safe?.operation {
                let addresses = try await client.withdrawalAddresses(chainID: token.chainID)
                recipientLabels = Dictionary(
                    addresses.map { ($0.destination, $0.label) },
                    uniquingKeysWith: { first, _ in first },
                )
            } else {
                recipientLabels = [:]
            }
            let preview = MultisigPreviewViewController(
                session: session,
                requestID: response.requestID,
                token: token,
                amount: amount,
                sendersThreshold: response.sendersThreshold,
                senders: senders,
                signers: response.signers,
                receiversThreshold: receiver.threshold,
                receivers: members,
                rawTransaction: response.rawTransaction,
                viewKeys: (response.views ?? []).joined(separator: ","),
                action: link.action,
                index: index,
                state: state,
                safe: response.safe,
                recipientLabels: recipientLabels,
            )
            home?.present(preview, animated: true)
        }
    }
    
}
