import UIKit
import AVFoundation.AVFAudio
import MixinClient

class CallViewController: ResizablePopupViewController {
    
    @IBOutlet weak var contentView: UIView!
    @IBOutlet weak var minimizeButton: UIButton!
    @IBOutlet weak var settingsButton: UIButton! // Preserved
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var subtitleButton: UIButton!
    @IBOutlet weak var membersWrapperView: UIView!
    @IBOutlet weak var membersCollectionView: UICollectionView!
    @IBOutlet weak var membersCollectionLayout: UICollectionViewFlowLayout!
    @IBOutlet weak var membersCountLabel: UILabel!
    @IBOutlet weak var trayView: UIView!
    @IBOutlet weak var muteSwitch: UIButton!
    @IBOutlet weak var speakerSwitch: UIButton!
    @IBOutlet weak var hangUpStackView: UIStackView!
    @IBOutlet weak var hangUpButton: UIButton!
    @IBOutlet weak var acceptStackView: UIStackView!
    @IBOutlet weak var acceptButton: UIButton!
    @IBOutlet weak var muteStackView: UIStackView!
    @IBOutlet weak var speakerStackView: UIStackView!
    @IBOutlet weak var statusLabel: UILabel!
    
    @IBOutlet weak var hideContentViewConstraint: NSLayoutConstraint!
    @IBOutlet weak var showContentViewConstraint: NSLayoutConstraint!
    @IBOutlet weak var contentViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var collectionViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var hangUpButtonLeadingConstraint: NSLayoutConstraint!
    @IBOutlet weak var hangUpButtonCenterXConstraint: NSLayoutConstraint!
    @IBOutlet weak var acceptButtonTrailingConstraint: NSLayoutConstraint!
    @IBOutlet weak var acceptButtonCenterXConstraint: NSLayoutConstraint!
    @IBOutlet weak var trayContentViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var membersCountBottomConstraint: NSLayoutConstraint!
    @IBOutlet weak var trayContentViewBottomConstraint: NSLayoutConstraint!
    
    override var preferredStatusBarStyle: UIStatusBarStyle {
        if presenter?.isInterfaceMinimized ?? true {
            super.preferredStatusBarStyle
        } else {
            .lightContent
        }
    }
    
    override var resizableScrollView: UIScrollView? {
        membersCollectionView
    }
    
    override var automaticallyAdjustsResizableScrollViewBottomInset: Bool {
        false
    }
    
    weak var presenter: CallPresenter?
    
    var members: [UserItem] = []
    
    var membersCountText: String? {
        if let call = call as? GroupCall {
            let count = call.membersDataSource.members.count
            return R.string.localizable.title_participants_count(count)
        } else {
            return nil
        }
    }
    
    private let membersCountBottomMargin: CGFloat = 32
    private let numberOfGroupCallMembersPerRow: CGFloat = 4
    
    private lazy var resizeRecognizerDelegate = PopupResizeGestureCoordinator(scrollView: resizableScrollView)
    
    private weak var call: Call?
    private weak var timer: Timer?
    
    private var isShowingContentView = false
    
    // Call signaling may take a while. In order to achieve best responsiveness, whenever user
    // taps hang up button, this var will be set to true, thus any further state update of the
    // call will be ignored, the interface will always be disconnecting.
    private var isDisconnecting = false
    
    private var membersCountFont: UIFont {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        return UIFontMetrics.default.scaledFont(for: font)
    }
    
    init(presenter: CallPresenter) {
        self.presenter = presenter
        let nib = R.nib.callView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        resizeRecognizer.delegate = resizeRecognizerDelegate
        view.addGestureRecognizer(resizeRecognizer)
        view.layer.cornerRadius = 0
        view.layer.maskedCorners = []
        for button in [hangUpButton, acceptButton, muteSwitch, speakerSwitch] {
            button!.imageView?.contentMode = .center
        }
        contentView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        contentView.layer.cornerRadius = 13
        hideContentViewConstraint.priority = .defaultHigh
        showContentViewConstraint.priority = .defaultLow
        let statusFont = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        statusLabel.setFont(scaledFor: statusFont, adjustForContentSize: true)
        UIView.performWithoutAnimation(subtitleButton.layoutIfNeeded) // Remove the animation by setText:
        collectionViewHeightConstraint.constant = calculatedCollectionViewHeight(size: .expanded)
        membersCollectionView.register(R.nib.callMemberCell)
        membersCollectionView.dataSource = self
        membersCollectionView.delegate = self
        membersCollectionLayout.headerReferenceSize = .zero
        membersCollectionLayout.footerReferenceSize = .zero
        membersCollectionLayout.minimumInteritemSpacing = 0
        membersCountLabel.font = membersCountFont
        membersCountLabel.adjustsFontForContentSizeCategory = true
        trayView.layer.shadowColor = UIColor.black.withAlphaComponent(0.2).cgColor
        trayView.layer.shadowOpacity = 1
        trayView.layer.shadowRadius = 10
        trayView.layer.shadowOffset = CGSize(width: 0, height: 2)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateSpeakerSwitch),
                                               name: CallPresenter.audioOutputDidChangeNotification,
                                               object: presenter)
        updateSpeakerSwitch()
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let labelHeight: CGFloat = ceil(CallMemberCell.labelFont.lineHeight)
        if call is PeerCall {
            let itemSize = CGSize(width: CallMemberCell.Layout.bigger.avatarWrapperWidth,
                                  height: CallMemberCell.Layout.bigger.avatarWrapperWidth + labelHeight + CallMemberCell.Layout.bigger.labelTopMargin)
            membersCollectionLayout.itemSize = itemSize
            membersCollectionLayout.minimumLineSpacing = 0
            let horizontalInset = floor((view.bounds.width - itemSize.width) / 2)
            membersCollectionLayout.sectionInset = UIEdgeInsets(top: 88, left: horizontalInset, bottom: 0, right: horizontalInset)
        } else {
            var horizontalInset = view.bounds.width - numberOfGroupCallMembersPerRow * CallMemberCell.Layout.normal.avatarWrapperWidth
            horizontalInset /= 2 + 2 * numberOfGroupCallMembersPerRow
            horizontalInset = floor(horizontalInset)
            let verticalInset = round(horizontalInset * 2)
            let itemSize = CGSize(width: CallMemberCell.Layout.normal.avatarWrapperWidth + horizontalInset * 2,
                                  height: CallMemberCell.Layout.normal.avatarWrapperWidth + labelHeight + CallMemberCell.Layout.normal.labelTopMargin)
            membersCollectionLayout.itemSize = itemSize
            membersCollectionLayout.minimumLineSpacing = 16
            membersCollectionLayout.sectionInset = UIEdgeInsets(top: verticalInset, left: horizontalInset, bottom: verticalInset, right: horizontalInset)
        }
        updateCollectionViewBottomInset()
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        trayContentViewBottomConstraint.constant = calculatedTrayContentViewBottomMargin
        view.layoutIfNeeded()
    }
    
    override func viewWillResize() {
        let height = calculatedCollectionViewHeight(size: .expanded)
        collectionViewHeightConstraint.constant = round(height)
        UIView.performWithoutAnimation(view.layoutIfNeeded)
    }
    
    override func viewDidResize(to size: Size) {
        if collectionViewHeightConstraint.constant != membersWrapperView.bounds.height {
            collectionViewHeightConstraint.constant = membersWrapperView.bounds.height
        }
    }
    
    override func preferredContentHeight(forSize size: Size) -> CGFloat {
        let totalHeight = presentingViewController?.view.bounds.height ?? view.window?.bounds.height ?? UIScreen.main.bounds.height
        let maxHeight = totalHeight - view.windowSafeAreaInsets.top
        switch size {
        case .expanded, .unavailable:
            return maxHeight
        case .compressed:
            switch ScreenHeight.current {
            case .short, .medium:
                return round(maxHeight * 0.8) + 14
            case .long, .extraLong:
                return round(maxHeight * 0.6) + 14
            }
        }
    }
    
    override func updatePreferredContentSizeHeight(size: Size) {
        contentViewHeightConstraint.constant = preferredContentHeight(forSize: size)
        updateMembersCountPosition()
        view.layoutIfNeeded()
    }
    
    func showContentViewIfNeeded(animated: Bool) {
        guard !isShowingContentView else {
            return
        }
        view.window?.endEditing(true)
        isShowingContentView = true
        hideContentViewConstraint.priority = .defaultLow
        showContentViewConstraint.priority = .defaultHigh
        let layout = {
            self.view.layoutIfNeeded()
            self.view.backgroundColor = .black.withAlphaComponent(0.4)
        }
        if animated {
            UIView.animate(withDuration: 0.5,
                           delay: 0,
                           options: .overdampedCurve,
                           animations: layout)
        } else {
            layout()
        }
        if let call = self.call as? GroupCall {
            call.beginSpeakingStatusPolling()
        }
    }
    
    func hideContentView(completion: (() -> Void)?) {
        isShowingContentView = false
        hideContentViewConstraint.priority = .defaultHigh
        showContentViewConstraint.priority = .defaultLow
        UIView.animate(withDuration: 0.5, delay: 0, options: .overdampedCurve) {
            self.view.layoutIfNeeded()
            self.view.backgroundColor = .black.withAlphaComponent(0)
        } completion: { [weak self] _ in
            if let call = self?.call as? GroupCall {
                call.endSpeakingStatusPolling()
            }
            completion?()
        }
    }
    
    func disableConnectionDurationTimer() {
        setConnectionDurationTimerEnabled(false)
    }
    
    func reload(call: Call?) {
        let notificationCenter = NotificationCenter.default
        if let call = self.call {
            notificationCenter.removeObserver(self, name: Call.mutenessDidChangeNotification, object: call)
            notificationCenter.removeObserver(self, name: Call.stateDidChangeNotification, object: call)
            if let call = call as? GroupCall {
                notificationCenter.removeObserver(self, name: GroupCallMembersDataSource.membersCountDidChangeNotification, object: call.membersDataSource)
            }
        }
        self.call = call
        
        guard let call = call else {
            isDisconnecting = false
            return
        }
        notificationCenter.addObserver(self,
                                       selector: #selector(callMutenessDidChange),
                                       name: Call.mutenessDidChangeNotification,
                                       object: call)
        notificationCenter.addObserver(self,
                                       selector: #selector(callStateDidChange(_:)),
                                       name: Call.stateDidChangeNotification,
                                       object: call)
        isDisconnecting = call.state == .disconnecting
        if let call = call as? PeerCall {
            titleLabel.text = R.string.localizable.call()
            if let user = call.remoteUser {
                members = [user]
            } else {
                let item = UserItem.createUser(
                    userId: call.remoteUserId,
                    fullName: call.remoteUsername,
                    identityNumber: "",
                    avatarUrl: "",
                    appId: nil,
                    membership: nil
                )
                members = [item]
            }
            membersCollectionView.dataSource = self
            membersCollectionView.reloadData()
        } else if let call = call as? GroupCall {
            notificationCenter.addObserver(self,
                                           selector: #selector(updateMembersCountLabel),
                                           name: GroupCallMembersDataSource.membersCountDidChangeNotification,
                                           object: call.membersDataSource)
            titleLabel.text = call.conversationName
            membersCollectionView.isHidden = false
            call.membersDataSource.collectionView = membersCollectionView
            call.beginSpeakingStatusPolling()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        updateMembersCountLabel()
        updateViews()
        muteSwitch.isSelected = call.isMuted
    }
    
    func setAcceptButtonHidden(_ hidden: Bool) {
        acceptStackView.alpha = hidden ? 0 : 1
        if hidden {
            hangUpButtonLeadingConstraint.priority = .defaultLow
            hangUpButtonCenterXConstraint.priority = .defaultHigh
        } else {
            hangUpButtonLeadingConstraint.priority = .defaultHigh
            hangUpButtonCenterXConstraint.priority = .defaultLow
        }
    }
    
    func setConnectionButtonsEnabled(_ enabled: Bool) {
        acceptButton.isEnabled = enabled
        hangUpButton.isEnabled = enabled
    }
    
    func setFunctionSwitchesHidden(_ hidden: Bool) {
        let alpha: CGFloat = hidden ? 0 : 1
        muteStackView.alpha = alpha
        speakerStackView.alpha = alpha
    }
    
    func learnMoreAboutEncryption() {
        guard let navigationController = UIApplication.shared.homeNavigationController else {
            return
        }
        self.minimize {
            navigationController.pushWebViewController(
                context: .init(conversationID: "", initialURL: .aboutEncryption),
            )
        }
    }
    
    @IBAction func minimizeAction(_ sender: Any) {
        minimize(completion: nil)
    }
    
    @IBAction func addMemberAction(_ sender: Any) {
        
    }
    
    @IBAction func showEncryptionHintAction(_ sender: Any) {
        let alert = UIAlertController(title: R.string.localizable.call_encryption_title(),
                                      message: R.string.localizable.call_encryption_description(),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.learn_more(), style: .default, handler: { [weak self] _ in
            self?.learnMoreAboutEncryption()
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @IBAction func hangUpAction(_ sender: Any) {
        guard let call = call else {
            return
        }
        isDisconnecting = true
        updateViews()
        presenter?.requestEndCall(with: call.uuid)
    }
    
    @IBAction func acceptAction(_ sender: Any) {
        guard let call = call else {
            return
        }
        presenter?.requestAnswerCall(with: call.uuid)
    }
    
    @IBAction func setMuteAction(_ sender: Any) {
        guard let call = call, let presenter else {
            return
        }
        muteSwitch.isSelected.toggle()
        let isMuted = muteSwitch.isSelected
        Task { @MainActor [weak self, weak presenter] in
            guard let presenter else {
                return
            }
            do {
                try await presenter.requestSetMute(with: call.uuid, muted: isMuted)
            } catch {
                self?.muteSwitch.isSelected = !isMuted
                presenter.client.logs.call.error(category: "CallViewController", message: "Failed to set mute: \(error)")
            }
        }
    }
    
    @IBAction func setSpeakerAction(_ sender: Any) {
        speakerSwitch.isSelected.toggle()
        if speakerSwitch.isSelected {
            presenter?.setAudioOutput(.builtInSpeaker)
        } else {
            presenter?.setAudioOutput(.builtInReceiver)
        }
    }
    
}

extension CallViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        members.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.call_member, for: indexPath)!
        let member = members[indexPath.row]
        if let call = call {
            cell.hasBiggerLayout = call is PeerCall
        }
        cell.avatarImageView.setImage(with: member)
        cell.connectingView.isHidden = true
        cell.label.text = member.fullName
        return cell
    }
    
}

extension CallViewController: UIScrollViewDelegate {
    
    func scrollViewDidScroll(_ scrollView: UIScrollView)  {
        updateMembersCountPosition()
    }
    
}

extension CallViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if let call = call as? PeerCall {
            guard let user = call.remoteUser else {
                return
            }
            minimize {
                UIApplication.shared.homeContainerViewController?.presentUserProfile(user, refresh: true)
            }
        } else if let call = call as? GroupCall {
            if indexPath.item == 0 {
                if call.membersDataSource.members.count < GroupCall.maxNumberOfMembers {
                    guard let client = presenter?.client else {
                        return
                    }
                    let picker = GroupCallMemberPickerViewController(client: client, conversation: call.conversation)
                    picker.appearance = .appendToExistedCall
                    picker.fixedSelections = call.membersDataSource.members.map(\.item)
                    picker.onConfirmation = { members in
                        let inCallUserIDs = call.membersDataSource.members.map(\.item.userId)
                        let filteredMembers = members.filter { member in
                            !inCallUserIDs.contains(member.userId)
                        }
                        if !filteredMembers.isEmpty {
                            call.invite(members: filteredMembers)
                        }
                    }
                    present(picker, animated: true, completion: nil)
                } else {
                    let message = R.string.localizable.group_call_participants_limit_hint(GroupCall.maxNumberOfMembers)
                    alert(message)
                }
            } else if let member = call.membersDataSource.member(at: indexPath) {
                minimize {
                    UIApplication.shared.homeContainerViewController?.presentUserProfile(member.item, refresh: true)
                }
            }
        }
    }
    
}

extension CallViewController {
    
    @objc func updateMembersCountLabel() {
        membersCountLabel.text = membersCountText
        updateMembersCountPosition()
        updateCollectionViewBottomInset()
    }
    
    @objc private func callMutenessDidChange() {
        guard let call = call else {
            return
        }
        muteSwitch.isSelected = call.isMuted
    }
    
    @objc private func updateSpeakerSwitch() {
        guard let presenter else {
            return
        }
        switch presenter.audioOutput {
        case .builtInReceiver:
            speakerSwitch.isSelected = false
            speakerSwitch.isEnabled = true
        case .builtInSpeaker:
            speakerSwitch.isSelected = true
            speakerSwitch.isEnabled = true
        case .other:
            speakerSwitch.isEnabled = false
        }
    }
    
    @objc private func callStateDidChange(_ notification: Notification) {
        guard let call = (notification.object as? Call), call == self.call else {
            return
        }
        updateViews()
        if let call = call as? GroupCall {
            if call.state == .connected {
                call.beginSpeakingStatusPolling()
            } else {
                call.endSpeakingStatusPolling()
            }
        }
    }
    
}

extension CallViewController {
    
    private var calculatedTrayContentViewBottomMargin: CGFloat {
        max(20, view.safeAreaInsets.bottom + 8)
    }
    
    private var calculatedMembersHeight: CGFloat {
        let numberOfItems = membersCollectionView.dataSource?.collectionView(membersCollectionView, numberOfItemsInSection: 0) ?? 0
        let numberOfLines = ceil(CGFloat(numberOfItems) / numberOfGroupCallMembersPerRow)
        return numberOfLines * membersCollectionLayout.itemSize.height
            + max(0, numberOfLines - 1) * membersCollectionLayout.minimumLineSpacing
            + membersCollectionLayout.sectionInset.vertical
    }
    
    private func calculatedCollectionViewHeight(size: Size) -> CGFloat {
        preferredContentHeight(forSize: size)
            - settingsButton.frame.maxY
            - trayContentViewHeightConstraint.constant
            - calculatedTrayContentViewBottomMargin
    }
    
    private func setConnectionDurationTimerEnabled(_ enabled: Bool) {
        timer?.invalidate()
        if enabled {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.updateStatusLabel()
            }
            RunLoop.main.add(timer, forMode: .default)
            self.timer = timer
        }
    }
    
    private func minimize(completion: (() -> Void)?) {
        guard let presenter else {
            return
        }
        if let manager = presenter.screenLockManager,
           !manager.isLastAuthenticationStillValid,
           manager.needsBiometricAuthentication,
           !presenter.isInterfaceMinimized
        {
            manager.performBiometricAuthentication { [weak self] success in
                if success {
                    self?.presenter?.setInterfaceMinimized(true, animated: true, completion: completion)
                }
            }
        } else {
            presenter.setInterfaceMinimized(true, animated: true, completion: completion)
        }
    }
    
    private func updateStatusLabel() {
        guard let call else {
            return
        }
        if isDisconnecting {
            statusLabel.text = Call.State.disconnecting.localizedDescription
        } else {
            statusLabel.text = call.localizedState
        }
        trayView.layoutIfNeeded()
    }
    
    private func updateViews() {
        guard let call else {
            return
        }
        updateStatusLabel()
        if isDisconnecting {
            updateStateViews(state: .disconnecting)
        } else {
            updateStateViews(state: call.state)
        }
    }
    
    private func updateStateViews(state: Call.State) {
        let animationDuration: TimeInterval = 0.3
        switch state {
        case .incoming:
            minimizeButton.isHidden = true
            setFunctionSwitchesHidden(true)
            setAcceptButtonHidden(false)
            setConnectionButtonsEnabled(true)
        case .outgoing:
            minimizeButton.isHidden = false
            setFunctionSwitchesHidden(false)
            setAcceptButtonHidden(true)
            setConnectionButtonsEnabled(true)
        case .connecting:
            minimizeButton.isHidden = false
            UIView.animate(withDuration: animationDuration) {
                self.setFunctionSwitchesHidden(false)
                self.setAcceptButtonHidden(true)
                self.setConnectionButtonsEnabled(true)
                self.view.layoutIfNeeded()
            }
        case .connected:
            minimizeButton.isHidden = false
            UIView.animate(withDuration: animationDuration) {
                self.setAcceptButtonHidden(true)
                self.setFunctionSwitchesHidden(false)
                self.setConnectionButtonsEnabled(true)
                self.view.layoutIfNeeded()
            }
            setConnectionDurationTimerEnabled(true)
        case .restarting:
            break
        case .disconnecting:
            minimizeButton.isHidden = true
            setAcceptButtonHidden(true)
            setConnectionButtonsEnabled(false)
            setConnectionDurationTimerEnabled(false)
        }
    }
    
    private func updateMembersCountPosition() {
        var margin = calculatedCollectionViewHeight(size: size)
            - calculatedMembersHeight
            + membersCollectionView.contentOffset.y
        margin = min(membersCountBottomMargin, margin)
        membersCountBottomConstraint.constant = margin
    }
    
    private func updateCollectionViewBottomInset() {
        let membersCountHeight = membersCountBottomMargin + ceil(membersCountFont.lineHeight)
        if call is GroupCall, membersWrapperView.bounds.height - calculatedMembersHeight < membersCountHeight {
            membersCollectionView.contentInset.bottom = membersCountHeight
        } else {
            membersCollectionView.contentInset.bottom = 0
        }
    }
    
}
