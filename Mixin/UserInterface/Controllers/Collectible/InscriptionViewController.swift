import UIKit
import SafariServices
import MixinClient

final class InscriptionViewController: UIViewController {
    
    private enum Row {
        case content(InscriptionContent?)
        case action
        case hash(String)
        case id(UInt64)
        case collection(String)
        case contentType(String)
        case rawOwner(String)
        case owners([UserItem], threshold: Int32?)
        case traits([InscriptionItem.NameValueTrait])
    }
    
    @IBOutlet weak var backgroundImageView: UIImageView!
    @IBOutlet weak var tableView: UITableView!
    
    let inscriptionHash: String
    
    override var preferredStatusBarStyle: UIStatusBarStyle {
        .lightContent
    }
    
    private let session: SignedInSession
    private let output: Output?
    
    private lazy var traceID = UUID().uuidString.lowercased()
    
    private var rows: [Row] = [.content(nil)]
    private var inscription: InscriptionItem?
    
    init(session: SignedInSession, output: InscriptionOutput) {
        self.session = session
        self.inscriptionHash = output.inscriptionHash
        self.output = output.output
        self.inscription = output.inscription
        super.init(nibName: nil, bundle: nil)
    }
    
    init(session: SignedInSession, inscription: InscriptionItem) {
        self.session = session
        self.inscriptionHash = inscription.inscriptionHash
        self.output = nil
        self.inscription = inscription
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 27.0, *) {
            let appearance = UINavigationBarAppearance.transparent.copy()
            appearance.overrideUserInterfaceStyle = .dark
            navigationItem.standardAppearance = appearance
            navigationItem.scrollEdgeAppearance = appearance
            navigationItem.compactAppearance = appearance
            navigationItem.compactScrollEdgeAppearance = appearance
        } else {
            navigationItem.standardAppearance = .transparent
            navigationItem.scrollEdgeAppearance = .transparent
            navigationItem.compactAppearance = .transparent
            navigationItem.compactScrollEdgeAppearance = .transparent
        }
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: R.image.ic_title_back(),
            style: .plain,
            target: self,
            action: #selector(goBack(_:)),
        )
        navigationItem.leftBarButtonItem?.tintColor = .white
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: R.image.ic_title_more(),
            style: .plain,
            target: self,
            action: #selector(showMoreMenu(_:)),
        )
        navigationItem.rightBarButtonItem?.tintColor = .white
        tableView.register(R.nib.inscriptionContentCell)
        tableView.register(R.nib.inscriptionActionCell)
        tableView.register(R.nib.inscriptionHashCell)
        tableView.register(R.nib.authenticationPreviewCompactInfoCell)
        tableView.register(R.nib.inscriptionTraitsCell)
        tableView.register(R.nib.paymentUserGroupCell)
        tableView.dataSource = self
        tableView.delegate = self
        reloadData()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadFromNotification(_:)),
            name: RefreshInscriptionTask.didFinishNotification,
            object: session.client,
        )
        session.managedTasks.submit(RefreshInscriptionTask(hash: inscriptionHash))
    }
    
    @objc private func goBack(_ sender: Any) {
        navigationController?.popViewController(animated: true)
    }
    
    @objc private func showMoreMenu(_ sender: Any) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        switch inscription?.inscriptionContent {
        case .image:
            if backgroundImageView.image != nil {
                sheet.addAction(UIAlertAction(title: R.string.localizable.set_as_avatar(), style: .default, handler: setAsAvatar(_:)))
                sheet.addAction(UIAlertAction(title: R.string.localizable.save_to_camera_roll(), style: .default, handler: saveToLibrary(_:)))
            }
        case .text, .none:
            break
        }
        if output != nil {
            sheet.addAction(UIAlertAction(title: R.string.localizable.view_on_explorer(), style: .default, handler: viewOnExplorer(_:)))
        }
        sheet.addAction(UIAlertAction(title: R.string.localizable.view_on_marketplace(), style: .default, handler: viewOnMarketplace(_:)))
        if output != nil {
            sheet.addAction(UIAlertAction(title: R.string.localizable.release(), style: .destructive, handler: releaseInscription(_:)))
        }
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
        }
        present(sheet, animated: true)
    }
    
    @objc private func reloadFromNotification(_ notification: Notification) {
        guard
            let inscription = notification.userInfo?[RefreshInscriptionTask.UserInfoKey.item] as? InscriptionItem,
            inscription.inscriptionHash == inscriptionHash
        else {
            return
        }
        self.inscription = inscription
        reloadData()
    }
    
    private func reloadData() {
        if let inscription {
            rows = [.content(inscription.inscriptionContent)]
            if output != nil {
                rows.append(.action)
            }
            rows.append(contentsOf: [
                .hash(inscriptionHash),
                .id(inscription.sequence),
                .collection(inscription.collectionName),
                .contentType(inscription.contentType)
            ])
            if let owner = inscription.owner {
                if let address = MIXAddress(string: owner) {
                    switch address {
                    case let .user(userID):
                        appendOwner(raw: owner, userID: userID)
                    case let .multisig(threshold, userIDs):
                        appendOwner(raw: owner, userIDs: userIDs, threshold: threshold)
                    case let .mainnet(_, address):
                        rows.append(.rawOwner(address))
                    }
                } else {
                    rows.append(.rawOwner(owner))
                }
            }
            if let traits = inscription.nameValueTraits, !traits.isEmpty {
                rows.append(.traits(traits))
            }
        } else {
            rows = [.content(nil), .hash(inscriptionHash)]
        }
        tableView.reloadData()
        
        switch inscription?.inscriptionContent {
        case let .image(url):
            backgroundImageView.sd_setImage(with: url)
        case let .text(collectionIconURL, _):
            backgroundImageView.sd_setImage(with: collectionIconURL)
        case nil:
            backgroundImageView.sd_cancelCurrentImageLoad()
            backgroundImageView.image = nil
        }
    }
    
    private func setAsAvatar(_ action: UIAlertAction) {
        guard let image = backgroundImageView.image else {
            return
        }
        let cropController = ImageCropViewController()
        cropController.load(image: image)
        cropController.delegate = self
        cropController.modalPresentationStyle = .fullScreen
        present(cropController, animated: true)
    }
    
    private func saveToLibrary(_ action: UIAlertAction) {
        guard let image = backgroundImageView.image else {
            return
        }
        PhotoLibrary.saveImage(source: .image(image)) { alert in
            self.present(alert, animated: true)
        }
    }
    
    private func viewOnExplorer(_ action: UIAlertAction) {
        guard
            let hash = output?.transactionHash,
            let url = URL(string: "https://mixin.space/tx/\(hash)")
        else {
            return
        }
        let safari = SFSafariViewController(url: url)
        present(safari, animated: true)
    }
    
    private func viewOnMarketplace(_ action: UIAlertAction) {
        guard let url = URL(string: "https://rune.fan/items/\(inscriptionHash)") else {
            return
        }
        guard let navigationController = UIApplication.shared.homeNavigationController else {
            return
        }
        navigationController.pushWebViewController(
            context: .init(conversationID: "", initialURL: url)
        )
    }
    
    private func releaseInscription(_ action: UIAlertAction) {
        guard
            let navigationController,
            let output,
            let item = inscription,
            let context = Payment.InscriptionContext.release(amount: .half, output: output, item: item)
        else {
            return
        }
        let session = self.session
        let traceID = self.traceID
        Task {
            do {
                guard let token = try await session.client.tokenItem(kernelAssetID: output.asset) else {
                    return
                }
                let myself = try await session.client.localOrRemoteUser(id: session.client.userID)
                let payment: Payment = .inscription(
                    currency: session.client.fiatCurrency,
                    traceID: traceID,
                    token: token,
                    memo: "",
                    context: context,
                )
                payment.checkPreconditions(
                    session: session,
                    transferTo: .user(myself),
                    reference: nil,
                    on: navigationController,
                ) { reason in
                    switch reason {
                    case .userCancelled, .loggedOut:
                        break
                    case .description(let message):
                        showAutoHiddenHud(style: .error, text: message)
                    }
                } onSuccess: { operation, issues in
                    let preview = TransferPreviewViewController(
                        issues: issues,
                        operation: operation,
                        amountDisplay: .byToken,
                        redirection: nil,
                    )
                    navigationController.present(preview, animated: true)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "InscriptionViewController")
            }
        }
    }
    
    private func previewForContextMenu(with configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard 
            let identifier = configuration.identifier as? NSIndexPath,
            let cell = tableView.cellForRow(at: identifier as IndexPath)
        else {
            return nil
        }
        let param = UIPreviewParameters()
        param.backgroundColor = .clear
        return UITargetedPreview(view: cell.contentView, parameters: param)
    }
    
    private func appendOwner(row: Row) {
        let replacing = rows.enumerated().first(where: { (_, row) in
            switch row {
            case .rawOwner, .owners:
                true
            default:
                false
            }
        })
        if let index = replacing?.offset {
            UIView.performWithoutAnimation {
                rows[index] = row
                tableView.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
            }
        } else {
            let index: Int
            switch rows.last {
            case .traits:
                index = rows.count - 1
            case .none:
                return
            default:
                index = rows.count
            }
            UIView.performWithoutAnimation {
                rows.insert(row, at: index)
                tableView.insertRows(at: [IndexPath(row: index, section: 0)], with: .none)
            }
        }
    }
    
    private func appendOwner(raw: String, userID: String) {
        Task { [weak self, session] in
            do {
                let user = try await session.client.localOrRemoteUser(id: userID)
                guard let self, self.inscription?.owner == raw else {
                    return
                }
                self.appendOwner(row: .owners([user], threshold: nil))
            } catch {
                session.client.logs.reportWalletError(error, category: "InscriptionViewController")
            }
        }
    }
    
    private func appendOwner(raw: String, userIDs: [String], threshold: Int32) {
        Task { [weak self, session] in
            do {
                let client = session.client
                var users: [String: UserItem] = try await client.users
                    .fetchItems(ids: userIDs)
                    .reduce(into: [:]) { result, item in
                        result[item.userId] = item
                    }
                let missingUserIDs = userIDs.filter { id in
                    users[id] == nil
                }
                if !missingUserIDs.isEmpty {
                    let responses = try await client.http.fetchUsers(ids: missingUserIDs)
                    try Task.checkCancellation()
                    try await client.users.upsertProfiles(responses)
                    let fetchedItems = try await client.users.fetchItems(ids: missingUserIDs)
                    for item in fetchedItems {
                        users[item.userId] = item
                    }
                }
                let items = userIDs.compactMap { id in users[id] }
                guard items.count == userIDs.count else {
                    return
                }
                guard let self, self.inscription?.owner == raw else {
                    return
                }
                self.appendOwner(row: .owners(items, threshold: threshold))
            } catch {
                session.client.logs.reportWalletError(error, category: "InscriptionViewController")
            }
        }
    }
    
}

extension InscriptionViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rows[indexPath.row]
        switch row {
        case let .content(content):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.inscription_content, for: indexPath)!
            if let content {
                cell.placeholderImageView.isHidden = true
                cell.contentImageView.isHidden = false
                switch content {
                case .image(let url):
                    cell.contentImageView.contentMode = .scaleAspectFill
                    cell.contentImageView.sd_setImage(with: url)
                case let .text(collectionIconURL, textContentURL):
                    cell.contentImageView.contentMode = .scaleToFill
                    cell.contentImageView.image = R.image.collectible_text_background()
                    cell.setTextContent(collectionIconURL: collectionIconURL,
                                        textContentURL: textContentURL)
                }
            } else {
                cell.placeholderImageView.isHidden = false
                cell.contentImageView.isHidden = true
            }
            return cell
        case .action:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.inscription_action, for: indexPath)!
            cell.delegate = self
            return cell
        case let .hash(hash):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.inscription_hash, for: indexPath)!
            cell.hashPatternView.content = hash
            cell.hashLabel.text = hash
            return cell
        case let .id(sequence):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
            cell.setInscriptionInfo(caption: R.string.localizable.id(), content: sequence)
            return cell
        case let .collection(name):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
            cell.setInscriptionInfo(caption: R.string.localizable.collection(), content: name)
            return cell
        case let .contentType(type):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
            cell.setInscriptionInfo(caption: R.string.localizable.content_type(), content: type)
            return cell
        case let .rawOwner(owner):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
            cell.setInscriptionInfo(caption: R.string.localizable.collectible_owner(), content: owner)
            return cell
        case let .owners(users, threshold):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.payment_user_group, for: indexPath)!
            cell.overrideUserInterfaceStyle = .dark
            cell.selectionStyle = .none
            cell.contentView.backgroundColor = .clear
            var caption = R.string.localizable.collectible_owner().uppercased()
            if let threshold, users.count > 1 {
                caption += "(\(threshold)/\(users.count))"
            }
            cell.captionLabel.text = caption
            cell.captionLabel.textColor = UIColor(displayP3RgbValue: 0x999999)
            cell.reloadUsers(with: users, checkmarkCondition: .never)
            cell.delegate = self
            return cell
        case let .traits(traits):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.inscription_traits, for: indexPath)!
            cell.traits = traits
            return cell
        }
    }
    
}

extension InscriptionViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if case .content(.image(_)) = rows[indexPath.row],
           let cell = tableView.cellForRow(at: indexPath) as? InscriptionContentCell,
           let image = cell.contentImageView.image
        {
            let preview = ImagePreviewViewController(
                image: image,
                sourceImageView: cell.contentImageView,
                sourceWrapperView: cell.imageWrapperView,
            )
            present(preview, animated: true)
        }
    }
    
    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let content: String
        switch rows[indexPath.row] {
        case let .hash(hash):
            content = hash
        case let .rawOwner(owner):
            content = owner
        default:
            return nil
        }
        return UIContextMenuConfiguration(identifier: indexPath as NSIndexPath, previewProvider: nil) { _ in
            let action = UIAction(title: R.string.localizable.copy(), image: R.image.web.ic_action_copy()) { _ in
                UIPasteboard.general.string = content
                showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
            }
            return UIMenu(title: "", children: [action])
        }
    }
    
    func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
    func tableView(_ tableView: UITableView, previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
}

extension InscriptionViewController: InscriptionActionCellDelegate {
    
    func inscriptionActionCellRequestToSend(_ cell: InscriptionActionCell) {
        guard
            let navigationController,
            let output,
            let item = inscription,
            let context = Payment.InscriptionContext(operation: .transfer, output: output, item: item)
        else {
            return
        }
        let session = self.session
        let traceID = self.traceID
        Task {
            do {
                guard let token = try await session.client.tokenItem(kernelAssetID: output.asset) else {
                    return
                }
                let payment: Payment = .inscription(
                    currency: session.client.fiatCurrency,
                    traceID: traceID,
                    token: token,
                    memo: "",
                    context: context,
                )
                let selector = TransferReceiverViewController(client: session.client)
                selector.onSelect = { [weak selector] (user) in
                    cell.sendButton.isBusy = true
                    payment.checkPreconditions(
                        session: session,
                        transferTo: .user(user),
                        reference: nil,
                        on: navigationController,
                    ) { reason in
                        cell.sendButton.isBusy = false
                        switch reason {
                        case .userCancelled, .loggedOut:
                            break
                        case .description(let message):
                            showAutoHiddenHud(style: .error, text: message)
                        }
                    } onSuccess: { operation, issues in
                        cell.sendButton.isBusy = false
                        let preview = TransferPreviewViewController(
                            issues: issues,
                            operation: operation,
                            amountDisplay: .byToken,
                            redirection: nil,
                        )
                        navigationController.present(preview, animated: true) {
                            if navigationController.viewControllers.last == selector {
                                navigationController.popViewController(animated: false)
                            }
                        }
                    }
                }
                navigationController.pushViewController(selector, animated: true)
            } catch {
                session.client.logs.reportWalletError(error, category: "InscriptionViewController")
            }
        }
    }
    
    func inscriptionActionCellRequestToShare(_ cell: InscriptionActionCell) {
        guard let inscription, let output else {
            return
        }
        Task { [weak self, session] in
            do {
                guard let token = try await session.client.tokenItem(kernelAssetID: output.asset) else {
                    return
                }
                let share = ShareInscriptionViewController(inscription: inscription, token: token)
                self?.present(share, animated: true)
            } catch {
                session.client.logs.reportWalletError(error, category: "InscriptionViewController")
            }
        }
    }
    
}

extension InscriptionViewController: ImageCropViewControllerDelegate {
    
    func imageCropViewController(_ controller: ImageCropViewController, didCropImage croppedImage: UIImage) {
        guard let avatarBase64 = croppedImage.imageByScaling(to: .avatar)?.asBase64Avatar() else {
            alert(R.string.localizable.failed_to_compose_avatar())
            return
        }
        let client = session.client
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let account = try await client.http.updateProfile(fullName: nil, avatarBase64: avatarBase64)
                try Task.checkCancellation()
                _ = try await client.updateAccount(account)
                hud.set(style: .notification, text: R.string.localizable.changed())
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
}

extension InscriptionViewController: PaymentUserGroupCellDelegate {
    
    func paymentUserGroupCell(_ cell: PaymentUserGroupCell, didSelectMessengerUser item: UserItem) {
        let profile = UserProfileViewController(session: session, user: item)
        present(profile, animated: true, completion: nil)
    }
    
}

extension InscriptionViewController {
    
    private final class ImagePreviewViewController: UIViewController, UIViewControllerTransitioningDelegate {
        
        let backgroundView = UIVisualEffectView()
        let closeButton = UIButton(type: .system)
        let imageView: UIImageView
        
        weak var sourceImageView: UIImageView?
        weak var sourceWrapperView: UIView?
        
        var isAnimatingTransition = false
        
        var expandedImageFrame: CGRect {
            let bounds = view.bounds
            let height = ceil(bounds.width * (image.size.height / image.size.width))
            return CGRect(
                x: 0,
                y: (bounds.height - height) / 2,
                width: bounds.width,
                height: height,
            )
        }
        
        private let image: UIImage
        private let sourceAlpha: CGFloat
        
        init(
            image: UIImage,
            sourceImageView: UIImageView,
            sourceWrapperView: UIView,
        ) {
            self.image = image
            self.imageView = UIImageView(image: image)
            self.sourceImageView = sourceImageView
            self.sourceWrapperView = sourceWrapperView
            self.sourceAlpha = sourceWrapperView.alpha
            super.init(nibName: nil, bundle: nil)
            modalPresentationStyle = .overFullScreen
            transitioningDelegate = self
        }
        
        required init?(coder: NSCoder) {
            fatalError("Storyboard is not supported")
        }
        
        deinit {
            MixinLogger.debug(category: "InscriptionPreview", message: "Deinitialized")
        }
        
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            
            backgroundView.effect = nil
            view.addSubview(backgroundView)
            backgroundView.snp.makeEdgesEqualToSuperview()
            
            closeButton.setImage(R.image.ic_title_close(), for: .normal)
            closeButton.overrideUserInterfaceStyle = .dark
            closeButton.tintColor = R.color.icon_tint()
            closeButton.alpha = 0
            closeButton.addTarget(self, action: #selector(closePreview(_:)), for: .touchUpInside)
            view.addSubview(closeButton)
            closeButton.snp.makeConstraints { make in
                make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
                make.leading.equalToSuperview().offset(10)
                make.width.height.equalTo(44)
            }
            
            view.addSubview(imageView)
            imageView.layer.masksToBounds = true
            let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(closePreview(_:)))
            let swipeRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(closePreview(_:)))
            swipeRecognizer.direction = .down
            imageView.addGestureRecognizer(tapRecognizer)
            imageView.addGestureRecognizer(swipeRecognizer)
            imageView.isUserInteractionEnabled = true
        }
        
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if !isAnimatingTransition {
                imageView.frame = expandedImageFrame
            }
        }
        
        func animationController(
            forPresented presented: UIViewController,
            presenting: UIViewController,
            source: UIViewController,
        ) -> UIViewControllerAnimatedTransitioning? {
            ImagePreviewAnimator(isPresenting: true, sourceAlpha: sourceAlpha)
        }
        
        func animationController(
            forDismissed dismissed: UIViewController,
        ) -> UIViewControllerAnimatedTransitioning? {
            ImagePreviewAnimator(isPresenting: false, sourceAlpha: sourceAlpha)
        }
        
        @objc private func closePreview(_ sender: Any) {
            guard !isBeingPresented, !isBeingDismissed else {
                return
            }
            dismiss(animated: true)
        }
        
    }
    
    private final class ImagePreviewAnimator: NSObject, UIViewControllerAnimatedTransitioning {
        
        private let isPresenting: Bool
        private let sourceAlpha: CGFloat
        
        init(isPresenting: Bool, sourceAlpha: CGFloat) {
            self.isPresenting = isPresenting
            self.sourceAlpha = sourceAlpha
            super.init()
        }
        
        func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
            0.3
        }
        
        func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
            let key: UITransitionContextViewControllerKey = isPresenting ? .to : .from
            guard let controller = transitionContext.viewController(forKey: key) as? ImagePreviewViewController else {
                transitionContext.completeTransition(false)
                return
            }
            controller.isAnimatingTransition = true
            let preview = controller.view!
            if isPresenting {
                preview.frame = transitionContext.finalFrame(for: controller)
                transitionContext.containerView.addSubview(preview)
            }
            preview.layoutIfNeeded()
            let sourceFrame = controller.sourceImageView.map {
                $0.convert($0.bounds, to: preview)
            }
            let sourceCornerRadius = controller.sourceWrapperView?.layer.cornerRadius ?? 0
            if isPresenting {
                controller.backgroundView.effect = nil
                controller.closeButton.alpha = 0
                controller.imageView.frame = sourceFrame ?? controller.expandedImageFrame
                controller.imageView.layer.cornerRadius = sourceCornerRadius
            }
            controller.sourceWrapperView?.alpha = 0
            UIView.animate(withDuration: transitionDuration(using: transitionContext)) {
                controller.backgroundView.effect = self.isPresenting ? UIBlurEffect(style: .dark) : nil
                controller.closeButton.alpha = self.isPresenting ? 1 : 0
                controller.imageView.frame = self.isPresenting
                    ? controller.expandedImageFrame
                    : sourceFrame ?? controller.imageView.frame
                controller.imageView.layer.cornerRadius = self.isPresenting ? 0 : sourceCornerRadius
                if !self.isPresenting && sourceFrame == nil {
                    controller.imageView.alpha = 0
                }
            } completion: { _ in
                let completed = !transitionContext.transitionWasCancelled
                let previewRemainsVisible = self.isPresenting == completed
                if previewRemainsVisible {
                    controller.backgroundView.effect = UIBlurEffect(style: .dark)
                    controller.closeButton.alpha = 1
                    controller.imageView.frame = controller.expandedImageFrame
                    controller.imageView.layer.cornerRadius = 0
                    controller.imageView.alpha = 1
                } else {
                    controller.sourceWrapperView?.alpha = self.sourceAlpha
                    preview.removeFromSuperview()
                }
                controller.isAnimatingTransition = false
                transitionContext.completeTransition(completed)
            }
        }
        
    }
    
}
