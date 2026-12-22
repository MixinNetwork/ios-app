import UIKit
import Security
import NativeShell
import MixinServices

@MainActor
final class NshWalletHost {

    static let evmChainIDs = Web3Chain.Kind.evm.chains.map(\.chainID)

    private let userID = myUserId
    private var wallet: Web3Wallet
    private var reference = UUID().uuidString
    private weak var presenter: UIViewController?
    private weak var page: NshAppView?

    init(wallet: Web3Wallet) {
        self.wallet = wallet
    }

    private var address: Web3Address? {
        let addresses = Web3AddressDAO.shared.addresses(walletID: wallet.walletID)
        for id in Self.evmChainIDs {
            if let address = addresses.first(where: { $0.chainID == id }) {
                return address
            }
        }
        return nil
    }

    func install(on page: NshAppView, presenter: UIViewController) {
        self.page = page
        self.presenter = presenter
        page.handle("wallet.bootstrap") { [weak self] _, reply in
            guard let self, self.userID == myUserId else { return reply.reject("STALE_SESSION") }
            reply.resolve([
                "walletRef": self.reference,
                "address": self.address?.destination as Any,
                "wallet": ["name": self.wallet.name],
            ])
        }
        for method in ["wallet.select", "wallet.getBalance", "wallet.openSwap", "wallet.openTransfer",
                       "wallet.signTypedData", "wallet.signTypedDataBatch", "secureStorage.get", "secureStorage.set", "secureStorage.remove"] {
            page.handle(method) { [weak self] data, reply in
                guard let self, self.userID == myUserId, !self.userID.isEmpty,
                      let request = data as? [String: Any], request["walletRef"] as? String == self.reference,
                      let params = request["params"] as? [String: Any], let address = self.address,
                      let presenter = self.presenter, presenter.viewIfLoaded?.window != nil,
                      UIApplication.shared.applicationState == .active else { return reply.reject("STALE_SESSION") }
                self.handle(method, params, address: address, presenter: presenter, reply: reply)
            }
        }
    }

    private func handle(_ method: String, _ params: [String: Any], address: Web3Address,
                        presenter: UIViewController, reply: NshHostReply) {
        switch method {
        case "wallet.select":
            let walletIDs = Set(Web3AddressDAO.shared.addresses()
                .filter { Self.evmChainIDs.contains($0.chainID) }
                .map(\.walletID))
            let choices = Web3WalletDAO.shared.wallets().filter { walletIDs.contains($0.walletID) && $0.hasSecret() }
            let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
            for choice in choices {
                sheet.addAction(UIAlertAction(title: choice.name, style: .default) { [weak self] _ in
                    guard let self, self.userID == myUserId else { return reply.reject("STALE_SESSION") }
                    let changed = choice.walletID != self.wallet.walletID
                    reply.resolve(["changed": changed])
                    if changed {
                        self.wallet = choice
                        self.reference = UUID().uuidString
                        self.page?.send("wallet.changed", [:])
                    }
                })
            }
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel) { _ in
                reply.resolve(["changed": false])
            })
            presenter.present(sheet, animated: true)
        case "wallet.getBalance":
            guard let id = params["assetId"] as? String else { return reply.reject("INVALID_REQUEST") }
            reply.resolve(Web3TokenDAO.shared.token(walletID: wallet.walletID, assetID: id)?.amount ?? "0")
        case "wallet.openSwap":
            guard let output = params["output"] as? String,
                  let trade = TradeViewController(wallet: .common(wallet), trading: .simpleSpot, sendAssetID: nil,
                                                  receiveAssetID: output, referral: nil) else { return reply.reject("INVALID_REQUEST") }
            presenter.present(GeneralAppearanceNavigationController(rootViewController: trade), animated: true)
            reply.resolve(["opened": true])
        case "wallet.openTransfer":
            guard let asset = params["assetId"] as? String, let destination = params["destination"] as? String,
                  let raw = params["amount"] as? String, let amount = Decimal(string: raw, locale: .enUSPOSIX), amount > 0,
                  let token = Web3TokenDAO.shared.token(walletID: wallet.walletID, assetID: asset),
                  let chain = Web3Chain.chain(chainID: token.chainID), case .evm = chain.specification,
                  let from = Web3AddressDAO.shared.address(walletID: wallet.walletID, chainID: token.chainID) else {
                return reply.reject("INVALID_REQUEST")
            }
            let payment = Web3SendingTokenPayment(wallet: wallet, chain: chain, token: token, fromAddress: from)
            Web3AddressValidator.validate(string: destination, payment: payment) { [weak self, weak presenter, reference] result in
                guard let self, self.reference == reference, self.userID == myUserId, let presenter else {
                    return reply.reject("STALE_SESSION")
                }
                guard case let .address(to, label) = result else { return reply.reject("TRANSFER_UNAVAILABLE") }
                let target = Web3SendingTokenToAddressPayment(payment: payment, toAddress: to, toAddressLabel: label)
                let input = Web3TransferInputAmountViewController(payment: target)
                input.loadViewIfNeeded()
                input.accumulator.decimal = amount
                presenter.present(GeneralAppearanceNavigationController(rootViewController: input), animated: true)
                reply.resolve(["opened": true])
            } onFailure: { _ in
                reply.reject("TRANSFER_UNAVAILABLE")
            }
        case "wallet.signTypedDataBatch":
            signApprovals(params, address: address, presenter: presenter, reply: reply)
        case "wallet.signTypedData":
            sign(params, address: address, reply: reply)
        default:
            storage(method, params, address: address.destination, reply: reply)
        }
    }

    fileprivate static func signatureParts(_ signature: String) -> [String: Any]? {
        let hex = signature.dropFirst(2)
        guard hex.count == 130, let v = Int(hex.suffix(2), radix: 16) else { return nil }
        return ["r": "0x" + hex.prefix(64), "s": "0x" + hex.dropFirst(64).prefix(64), "v": v < 2 ? v + 27 : v]
    }

    private func signApprovals(_ params: [String: Any], address: Web3Address,
                               presenter: UIViewController, reply: NshHostReply) {
        guard let items = params["typedData"] as? [[String: Any]], (1...2).contains(items.count) else {
            return reply.reject("INVALID_REQUEST")
        }
        let top = presenter.topPresentedViewController
        guard !(top is AuthenticationViewController), top.presentedViewController == nil,
              top.viewIfLoaded?.window != nil else { return reply.reject("STALE_SESSION") }
        var approvals: [EVMTypedData] = []
        var types = Set<String>()
        var network: String?
        for item in items {
            guard let domain = item["domain"] as? [String: Any],
                  domain["name"] as? String == "HyperliquidSignTransaction",
                  domain["chainId"] as? Int == 421614,
                  let type = item["primaryType"] as? String,
                  ["HyperliquidTransaction:ApproveAgent", "HyperliquidTransaction:ApproveBuilderFee"].contains(type),
                  types.insert(type).inserted,
                  let message = item["message"] as? [String: Any],
                  let chain = message["hyperliquidChain"] as? String, ["Mainnet", "Testnet"].contains(chain),
                  network == nil || network == chain,
                  let json = try? JSONSerialization.data(withJSONObject: item),
                  let typed = try? EVMTypedData(json: json, chainID: 421614) else {
                return reply.reject("INVALID_REQUEST")
            }
            network = chain
            approvals.append(typed)
        }
        let intent = NshApprovalIntent(wallet: wallet, address: address, approvals: approvals, reply: reply) { [weak self, reference] in
            guard let self else { return false }
            // The app is still inactive right after Face ID, so only reject when it is in the background.
            return self.reference == reference && self.userID == myUserId &&
                self.address?.destination == address.destination && UIApplication.shared.applicationState != .background
        }
        top.present(AuthenticationViewController(intent: intent), animated: true)
    }

    private func sign(_ params: [String: Any], address: Web3Address, reply: NshHostReply) {
        guard let data = params["typedData"] as? [String: Any], let domain = data["domain"] as? [String: Any],
              let id = domain["chainId"] as? Int, id > 0,
              let json = try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]),
              let typed = try? EVMTypedData(json: json, chainID: id) else { return reply.reject("INVALID_REQUEST") }
        let chain = id == 421614 ? Web3Chain.evm(
            chainID: id, mixinChainID: ChainID.arbitrumOne, feeTokenAssetID: AssetID.arbitrumOneETH,
            name: "Arbitrum Sepolia", failsafeRPCServerURL: URL(string: "https://sepolia-rollup.arbitrum.io/rpc")!
        ) : Web3Chain.chain(evmChainID: id)
        guard let chain else { return reply.reject("UNSUPPORTED_CHAIN") }
        let operation = Web3SignWithBrowserWalletOperation(
            wallet: wallet, chain: chain, address: address,
            proposer: Web3DappProposer(name: R.string.localizable.perpetual_futures(), host: "Mixin"),
            signable: .typed(typed), humanReadableMessage: String(decoding: json, as: UTF8.self)
        ) { [weak self, reference] signature in
            await MainActor.run {
                guard let self, self.reference == reference, self.userID == myUserId else { return reply.reject("STALE_SESSION") }
                guard let result = Self.signatureParts(signature) else { return reply.reject("INVALID_SIGNATURE") }
                reply.resolve(result)
            }
        } rejectWith: {
            reply.reject("USER_CANCELLED")
        }
        let controller = Web3SignViewController(operation: operation)
        if let type = data["primaryType"] as? String {
            controller.dismissOnSuccess = type == "HyperliquidTransaction:ApproveAgent" || type == "HyperliquidTransaction:ApproveBuilderFee"
        }
        Web3PopupCoordinator.enqueue(popup: .request(controller))
    }

    private func storage(_ method: String, _ params: [String: Any], address: String, reply: NshHostReply) {
        guard let key = params["key"] as? String, !key.isEmpty else { return reply.reject("INVALID_REQUEST") }
        let account = [userID, wallet.walletID, address.lowercased(), key].joined(separator: "|")
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "one.mixin.messenger.nsh.perps", kSecAttrAccount: account,
        ]
        let status: OSStatus
        switch method {
        case "secureStorage.get":
            query[kSecReturnData] = true
            var result: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &result)
            if let data = result as? Data, status == errSecSuccess {
                return reply.resolve(String(data: data, encoding: .utf8))
            }
        case "secureStorage.set":
            guard let value = params["value"] as? String else { return reply.reject("INVALID_REQUEST") }
            let data = Data(value.utf8)
            let update = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
            if update == errSecItemNotFound {
                query[kSecValueData] = data
                query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(query as CFDictionary, nil)
            } else {
                status = update
            }
        default:
            status = SecItemDelete(query as CFDictionary)
        }
        if status == errSecSuccess || (status == errSecItemNotFound && method != "secureStorage.set") {
            reply.resolve()
        } else {
            reply.reject("STORAGE_UNAVAILABLE")
        }
    }
}

@MainActor
private final class NshApprovalIntent: @MainActor AuthenticationIntent {
    let intentTitle = R.string.localizable.perpetual_futures()
    let intentTitleIcon = R.image.ic_pin_setting()
    let intentSubtitleIconURL: AuthenticationIntentSubtitleIcon? = nil
    let intentSubtitle: String
    let options: AuthenticationIntentOptions = [.allowsBiometricAuthentication, .becomesFirstResponderOnAppear,
                                                 .neverRequestAddBiometricAuthentication]
    private let wallet: Web3Wallet
    private let address: Web3Address
    private let approvals: [EVMTypedData]
    private var reply: NshHostReply?
    private let current: @MainActor () -> Bool

    init(wallet: Web3Wallet, address: Web3Address, approvals: [EVMTypedData], reply: NshHostReply,
         current: @escaping @MainActor () -> Bool) {
        self.wallet = wallet
        self.address = address
        self.approvals = approvals
        self.reply = reply
        self.current = current
        intentSubtitle = "Hyperliquid · " + address.destination.prefix(6) + "…" + address.destination.suffix(4)
    }

    func authenticationViewController(_ controller: AuthenticationViewController, didInput pin: String,
                                      completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void) {
        Task {
            do {
                guard current() else { throw CancellationError() }
                var key = try await wallet.evmPrivateKey(pin: pin, address: address)
                defer { key.resetBytes(in: 0..<key.count) }
                guard current(), let reply else { throw CancellationError() }
                let signatures = try approvals.map { data in
                    let signature = try EVM.signTypedData(data, chainID: 421614, privateKey: key)
                    guard let parts = NshWalletHost.signatureParts(signature) else { throw Web3SignOperation.SigningError.invalidSignature }
                    return parts
                }
                self.reply = nil
                completion(.success)
                controller.dismiss(animated: true) {
                    if self.current() { reply.resolve(signatures) } else { reply.reject("STALE_SESSION") }
                }
            } catch is CancellationError {
                // Not a user cancellation, which the module dismisses silently. If the user did close
                // the sheet, the reply has already been rejected and cleared.
                reply?.reject("STALE_SESSION")
                reply = nil
                controller.dismiss(animated: true)
            } catch {
                completion(.failure(error: error, retry: .inputPINAgain))
            }
        }
    }

    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        reply?.reject("USER_CANCELLED")
        reply = nil
    }
}
