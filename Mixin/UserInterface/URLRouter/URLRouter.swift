import UIKit
import MixinClient
import WalletConnectUtils

@MainActor
struct URLRouter {
    
    struct ConversationReplier {
        weak var composer: ConversationMessageComposer?
    }
    
    enum Source {
        case openURL
        case userActivity
        case webView(MixinWebContext)
        case conversation(ConversationReplier)
        case qrCode(clearsNavigationStack: Bool)
        case order(Order, presenter: UIViewController, completion: Completion)
        case other
        
        var webContext: MixinWebContext? {
            if case let .webView(context) = self {
                return context
            }
            return nil
        }
        
        var clearsNavigationStack: Bool {
            if case let .qrCode(clearsNavigationStack) = self {
                return clearsNavigationStack
            }
            return true
        }
        
        var isExternal: Bool {
            switch self {
            case .openURL, .userActivity, .conversation, .order:
                true
            case .webView, .qrCode, .other:
                false
            }
        }
    }
    
    enum Route {
        case safe(SafeURL)
        case mixin(MixinURL)
        case internalLink(MixinInternalURL)
        
        var isPrefilledPayment: Bool {
            guard case let .safe(.payment(payment)) = self, case .prefilled = payment.request else {
                return false
            }
            return true
        }
        
        init?(url: URL, logger: MixinLogger) {
            if let safe = SafeURL(url: url, logger: logger) {
                self = .safe(safe)
            } else if let mixin = MixinURL(url: url) {
                self = .mixin(mixin)
            } else if let link = MixinInternalURL(url: url) {
                self = .internalLink(link)
            } else {
                return nil
            }
        }
    }
    
    struct RouteError: LocalizedError {
        let errorDescription: String?
        
        init(_ description: String) {
            errorDescription = description
        }
    }
    
    let session: SignedInSession
    
    var home: HomeContainerViewController? {
        guard let home = UIApplication.shared.homeContainerViewController, home.session === session else {
            return nil
        }
        return home
    }
    
    var navigationController: HomeNavigationController? {
        guard home != nil else {
            return nil
        }
        return UIApplication.shared.homeNavigationController
    }
    
    @discardableResult
    func open(_ url: URL, from source: Source) -> Bool {
        let route = Route(url: url, logger: session.client.logs.general)
        // Order responses may only open prefilled payment links.
        if case let .order(_, _, completion) = source {
            guard route?.isPrefilledPayment == true else {
                completion(R.string.localizable.invalid_payment_link())
                return false
            }
        }
        switch route {
        case .safe(let link):
            return open(link, from: source)
        case .mixin(.walletConnect(nil)):
            return false
        case .mixin(let link):
            if open(link, url: url, from: source) {
                return true
            }
            if source.isExternal, url.scheme == MixinURL.scheme {
                home?.present(UnknownURLWindow(url: url), animated: true)
                return true
            }
            return false
        case .internalLink(.identityNumber(let number)):
            return openUser(identityNumber: number)
        case .internalLink(.phoneNumber(let number)):
            presentPhoneActions(number)
            return true
        case nil:
            return false
        }
    }
    
    /// Pass `false` for codes detected in the current page, to keep that page in the navigation stack.
    func scan(_ string: String, clearsNavigationStack: Bool = true) {
        if openWithdrawal(string) {
            return
        }
        if let url = URL(string: string) {
            if let host = url.host, let navigationController,
               session.client.userDefaults.user[.externalSchemes].contains(where: { URL(string: $0)?.host == host })
            {
                navigationController.pushWebViewController(context: .init(conversationID: "", initialURL: url))
                return
            }
            if open(url, from: .qrCode(clearsNavigationStack: clearsNavigationStack)) {
                return
            }
        }
        if let uri = try? WalletConnectURI(uriString: string) {
            openWalletConnect(uri)
            return
        }
        home?.present(RecognizeWindow(text: string), animated: true)
    }
    
    private func open(_ link: SafeURL, from source: Source) -> Bool {
        switch link {
        case .payment(let payment):
            session.managedTasks.submit(SyncOutputsTask())
            openPayment(payment, from: source)
        case .multisig(let multisig):
            openMultisig(multisig)
        case .code(let code):
            session.managedTasks.submit(SyncOutputsTask())
            resolveScheme(code, from: source)
        case .tip(let tip):
            openTIP(tip, from: source)
        case .inscription(let hash):
            openInscription(hash: hash)
        case .trade(let trade):
            openTrade(trade)
        case .send(let context):
            return home?.share(context: context, webContext: source.webContext) ?? false
        case .market(let id):
            openMarket(id: id)
        case .membership:
            Task {
                let membership = await session.client.account.userMembership
                let plan = membership?.plan.map(SafeMembership.Plan.init(userMembershipPlan:)) ?? .basic
                let plans = MembershipPlansViewController(session: session, selectedPlan: plan)
                home?.present(plans, animated: true)
            }
        case .referral(let code):
            home?.presentReferralCode(code)
            EventReporting.report(event: .referralStart, tags: ["source": "url"])
        }
        return true
    }
    
    private func open(_ link: MixinURL, url: URL, from source: Source) -> Bool {
        switch link {
        case .codes(let id):
            return openCode(id: id, webContext: source.webContext)
        case .users(let id):
            return openUser(id: id)
        case .conversations(let id, let userID):
            return openConversation(id: id, userID: userID)
        case .apps(let id):
            var queries = url.getKeyVals()
            let action = queries.removeValue(forKey: "action")
            return openApp(userID: id, action: action == "open" ? .presentHomePage(additionalQueries: queries) : .presentProfile)
        case .address:
            return openAddress(url)
        case .send(let context):
            return home?.share(context: context, webContext: source.webContext) ?? false
        case .device(let id, let publicKey):
            openDesktopLogin(id: id, publicKey: publicKey)
        case .upgradeDesktop:
            home?.alert(R.string.localizable.desktop_upgrade())
        case .deviceTransfer:
            // Chats can only be restored during login. See RestoreFromPhoneViewController.
            break
        case .walletConnect(let uri):
            guard let uri else {
                return false
            }
            openWalletConnect(uri)
        case .buy:
            let buy = BuyTokenInputAmountViewController(session: session, wallet: .privacy)
            navigationController?.pushViewController(buy, animated: true)
            EventReporting.report(event: .buyStart, tags: ["wallet": "main", "source": "url"])
        case .info:
            return openInfo(from: source)
        case .pay:
            guard let transfer = try? LegacyInternalTransfer(string: url.absoluteString) else {
                return false
            }
            openLegacyInternalTransfer(transfer)
        case .snapshots:
            return openLegacySnapshot(url: url)
        case .transfer(let userID):
            return openLegacyTransfer(userID: userID, from: source)
        case .unknown:
            return false
        }
        return true
    }
    
    func resolveLegacyAsset(id: String) async throws -> AssetItem {
        let client = session.client
        if let cached = try await client.legacyAssetItem(id: id) {
            return cached
        }
        let remote: Asset = try await client.http.legacyAsset(id: id)
        try await client.saveLegacyAssets([remote])
        guard let item = try await client.legacyAssetItem(id: id) else {
            throw RouteError(R.string.localizable.asset_not_found())
        }
        return item
    }
    
    private func openLegacyInternalTransfer(_ transfer: LegacyInternalTransfer) {
        withProgress {
            let asset = try await resolveLegacyAsset(id: transfer.assetID)
            let user = try await session.client.localOrRemoteUser(id: transfer.recipientID)
            let action: PayWindow.PinAction = .transfer(
                trackId: transfer.traceID,
                user: user,
                fromWeb: true,
                returnTo: transfer.returnTo,
            )
            let memo = transfer.memo ?? ""
            let hud = Hud()
            hud.show(style: .busy, text: "")
            PayWindow.checkPay(
                session: session,
                traceId: transfer.traceID,
                asset: asset,
                action: action,
                opponentId: transfer.recipientID,
                amount: transfer.amount,
                memo: memo,
                fromWeb: true,
            ) { canPay, errorDescription in
                DispatchQueue.main.async {
                    if canPay {
                        hud.hide()
                        PayWindow.instance(session: session).render(
                            asset: asset,
                            action: action,
                            amount: transfer.amount,
                            isAmountLocalized: false,
                            memo: memo,
                        ).presentPopupControllerAnimated()
                    } else if let errorDescription {
                        hud.set(style: .error, text: errorDescription)
                        hud.scheduleAutoHidden()
                    } else {
                        hud.hide()
                    }
                }
            }
        }
    }
    
    private func openLegacySnapshot(url: URL) -> Bool {
        let snapshotID: String? = (url.pathComponents.count > 1 ? url.pathComponents[1] : nil).uuidString
        let traceID: String? = url.getKeyVals()["trace"].uuidString
        guard !(snapshotID ?? "").isEmpty || !(traceID ?? "").isEmpty else {
            return false
        }
        withProgress {
            let client = session.client
            let snapshotItem: SnapshotItem?
            if let traceID, !traceID.isEmpty {
                if let cached = try await client.legacySnapshotItem(traceID: traceID) {
                    snapshotItem = cached
                } else {
                    let remote: Snapshot = try await client.http.legacyTrace(traceID: traceID)
                    try await client.saveLegacySnapshot(remote)
                    snapshotItem = try await client.legacySnapshotItem(id: remote.snapshotId)
                }
            } else if let snapshotID, !snapshotID.isEmpty {
                if let cached = try await client.legacySnapshotItem(id: snapshotID) {
                    snapshotItem = cached
                } else {
                    let remote: Snapshot = try await client.http.legacySnapshot(id: snapshotID)
                    try await client.saveLegacySnapshot(remote)
                    snapshotItem = try await client.legacySnapshotItem(id: snapshotID)
                }
            } else {
                snapshotItem = nil
            }
            guard let snapshotItem else {
                throw RouteError(R.string.localizable.snapshot_not_found())
            }
            let asset = try await resolveLegacyAsset(id: snapshotItem.assetId)
            if snapshotItem.type == SnapshotType.transfer.rawValue, let opponentID = snapshotItem.opponentId, !opponentID.isEmpty {
                // The snapshot can be displayed without the opponent
                _ = try? await client.localOrRemoteUser(id: opponentID)
            }
            let vc = LegacyTransactionViewController.instance(
                session: session,
                asset: asset,
                snapshot: snapshotItem,
            )
            dismissModalPresentations {
                navigationController?.pushViewController(vc, animated: true)
            }
        }
        return true
    }
    
    private func openLegacyTransfer(userID: String, from source: Source) -> Bool {
        guard !userID.isEmpty,
              UUID(uuidString: userID) != nil,
              userID != session.client.userID
        else {
            return false
        }
        withProgress {
            let user = try await session.client.localOrRemoteUser(id: userID)
            let vc = LegacyTransferOutViewController.instance(session: session, asset: nil, type: .contact(user))
            dismissModalPresentations {
                if source.clearsNavigationStack {
                    navigationController?.pushViewController(afterRoot: vc)
                } else {
                    navigationController?.pushViewController(vc, animated: true)
                }
            }
        }
        return true
    }
    
    private func openTIP(_ tip: TIPURL, from source: Source) {
        switch tip {
        case .sign(let requestID, .solana, .signRawTransaction, let raw):
            withProgress {
                guard let transaction = Solana.Transaction(string: raw, encoding: .base64URL) else {
                    throw RouteError(R.string.localizable.invalid_payment_link())
                }
                let selectedWalletID = session.client.userDefaults.wallet[.dappConnectionWalletID]
                guard let wallet = try await session.web3Store.wallets.selectedWallet(walletID: selectedWalletID) else {
                    throw RouteError(R.string.localizable.not_found())
                }
                guard let address = try await session.web3Store.addresses.address(
                    walletID: wallet.walletID,
                    chainID: ChainID.solana,
                ) else {
                    throw RouteError(R.string.localizable.not_found())
                }
                let operation = try await SolanaTransferWithCustomRespondingOperation(
                    signedInSession: session,
                    wallet: wallet,
                    transaction: transaction,
                    fromAddress: address,
                    chain: .solana,
                    broadcastsTransaction: true,
                    respondWith: { _, transactionHash in
                        guard let transactionHash, let requestID, case let .conversation(replier) = source else {
                            return
                        }
                        let response = [
                            "request_id": requestID,
                            // Solana's transaction ID is its first signature, the link protocol calls it "signature"
                            "signature": transactionHash,
                        ]
                        // The transaction is already broadcast, don't report a failed reply as a failed transfer
                        guard let data = try? JSONSerialization.data(withJSONObject: response, options: .prettyPrinted),
                              let json = String(data: data, encoding: .utf8)
                        else {
                            return
                        }
                        await MainActor.run {
                            replier.composer?.sendMessage(
                                type: .signalText,
                                quote: nil,
                                value: json,
                                silentNotification: false,
                            )
                        }
                    },
                    rejectWith: nil,
                )
                let fee = try await operation.reloadFee().selected
                let feeRequirement = BalanceRequirement(token: fee.token, amount: fee.amount)
                if feeRequirement.isSufficient {
                    let transfer = Web3TransferPreviewViewController(
                        session: session,
                        operation: operation,
                        proposer: nil,
                    )
                    Web3PopupCoordinator.enqueue(popup: .request(transfer))
                } else {
                    let insufficient = InsufficientBalanceViewController(
                        session: session,
                        intent: .externalWeb3Transaction(wallet: wallet, fee: feeRequirement),
                        receiver: .address(operation.toAddress, label: nil),
                    )
                    Web3PopupCoordinator.enqueue(popup: .request(insufficient))
                }
            }
        }
    }
    
    private func openMarket(id: String) {
        guard !id.isEmpty else {
            return
        }
        withProgress {
            let cached: FavorableMarket? = if UUID.isValidUUIDString(id) {
                try await session.client.readChat { try $0.market(assetID: id) }
            } else {
                try await session.client.userStore { try await $0.market(coinID: id) }
            }
            let market: FavorableMarket?
            if let cached {
                market = cached
            } else {
                let remote = try await session.route.markets.market(id: id)
                let record = try UserStore.MarketRecord(
                    record: remote,
                    coinID: remote.coinID,
                    assetIDs: remote.assetIDs ?? [],
                )
                try await session.client.saveMarkets(
                    [record],
                    list: .other,
                    createdAt: Date().rfc3339String(),
                )
                market = try await session.client.userStore { store in
                    try await store.market(coinID: remote.coinID)
                }
            }
            guard let market else {
                return
            }
            let controller = MarketViewController(session: session, market: market)
            navigationController?.pushMarketViewController(controller, animated: true)
            EventReporting.report(event: .marketDetail, tags: ["type": "spot", "source": "schema"])
        }
    }
    
    private func openInfo(from source: Source) -> Bool {
        if case .webView = source {
            // Consume navigation from embedded web views so they do not fall through to UIApplication.open.
            return true
        }
        var presenter: UIViewController? = home
        while let next = presenter?.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        guard let presenter else {
            return false
        }
        if !(presenter is AppInfoViewController) {
            presenter.present(AppInfoViewController(session: session), animated: true)
        }
        return true
    }
    
    private func openWalletConnect(_ uri: WalletConnectURI) {
        session.walletConnect.connect(to: uri)
    }
    
    func dismissModalPresentations(completion: @escaping () -> Void) {
        if let scene = UIApplication.shared.firstWindowScene?.delegate as? SceneDelegate {
            scene.dismissModalPresentations(completion: completion)
        } else {
            completion()
        }
    }
    
    func withProgress(_ operation: @escaping @MainActor () async throws -> Void) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                try await operation()
                hud.hide()
            } catch {
                guard home != nil, !MixinClientError.isLifecycleInterruption(error) else {
                    hud.hide()
                    return
                }
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
    }
    
}
