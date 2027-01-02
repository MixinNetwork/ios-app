import UIKit
import MixinClient

// Data source of visible members in a group call.

@MainActor
final class GroupCallMembersDataSource: NSObject {
    
    static let membersCountDidChangeNotification = Notification.Name("one.mixin.messenger.GroupCallMembersDataSource.MembersCountDidChange")
    
    var collectionView: UICollectionView? {
        willSet {
            collectionView?.dataSource = nil
        }
        didSet {
            guard let collectionView else {
                return
            }
            collectionView.dataSource = self
            collectionView.reloadData()
        }
    }
    
    private(set) var members: [Member] {
        didSet {
            if members.count != oldValue.count {
                NotificationCenter.default.post(name: Self.membersCountDidChangeNotification, object: self)
            }
        }
    }
    
    private let client: MixinClient
    private let membersManager: GroupCallMembersManager
    private let conversationID: String
    
    private var inviteeUserIDs: Set<String>
    private var connectedUserIDs: Set<String> = []
    private var disabledTrackUserIDs: Set<String> = []
    private var removedUserIDs: Set<String> = []
    private var userFetchTasks: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    private var loadTask: Task<Void, Never>?
    
    init(
        client: MixinClient,
        membersManager: GroupCallMembersManager,
        conversationID: String,
        currentUser: UserItem?,
        inviters: [UserItem],
        invitees: [UserItem],
    ) {
        var initialItems: [UserItem] = []
        var seen: Set<String> = []
        if let currentUser {
            initialItems.append(currentUser)
            seen.insert(currentUser.userId)
        }
        for inviter in inviters where seen.insert(inviter.userId).inserted {
            initialItems.append(inviter)
        }
        for invitee in invitees where seen.insert(invitee.userId).inserted {
            initialItems.append(invitee)
        }
        
        let allMembers = initialItems.map { item in
            Member(item: item, status: nil, isConnected: false)
        }
        let cachedMemberIDs = membersManager.memberIDs(forConversationWith: conversationID)
        
        self.client = client
        self.membersManager = membersManager
        self.conversationID = conversationID
        self.members = allMembers
        self.inviteeUserIDs = Set(invitees.map(\.userId))
        super.init()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(membersDidChange(_:)),
            name: GroupCallMembersManager.membersDidChangeNotification,
            object: membersManager,
        )
        loadInitialMembers(
            currentUserIncluded: currentUser != nil,
            cachedMemberIDs: cachedMemberIDs,
        )
    }
    
    deinit {
        loadTask?.cancel()
        for entry in userFetchTasks.values {
            entry.task.cancel()
        }
        NotificationCenter.default.removeObserver(self)
    }
    
    private func loadInitialMembers(
        currentUserIncluded: Bool,
        cachedMemberIDs: [String],
    ) {
        let client = self.client
        let membersManager = self.membersManager
        let conversationID = self.conversationID
        loadTask = Task { @MainActor [weak self] in
            var ids = cachedMemberIDs.isEmpty
                ? await membersManager.requestMemberIDs(forConversationWith: conversationID)
                : cachedMemberIDs
            if !currentUserIncluded && !ids.contains(client.userID) {
                ids.insert(client.userID, at: 0)
            }
            guard let self, !Task.isCancelled else {
                return
            }
            var items = (try? await client.users.fetchItems(ids: ids)) ?? []
            if !currentUserIncluded,
               !items.contains(where: { $0.userId == client.userID })
            {
                let account = await client.account
                let me = UserItem.createUser(
                    userId: account.userID,
                    fullName: account.fullName,
                    identityNumber: account.identityNumber,
                    avatarUrl: account.avatarURL,
                    appId: nil,
                    membership: account.userMembership,
                )
                items.insert(me, at: 0)
            }
            guard !Task.isCancelled else {
                return
            }
            let latestInCallIDs = Set(membersManager.memberIDs(forConversationWith: conversationID))
            for item in items {
                let userID = item.userId
                if self.removedUserIDs.contains(userID) {
                    continue
                }
                if userID != client.userID,
                   !self.inviteeUserIDs.contains(userID),
                   !self.connectedUserIDs.contains(userID),
                   !latestInCallIDs.isEmpty,
                   !latestInCallIDs.contains(userID)
                {
                    continue
                }
                self.addMember(item)
            }
        }
    }
    
    private func fetchAndInsertMemberIfNeeded(userID: String) {
        guard userFetchTasks[userID] == nil else {
            return
        }
        let taskID = UUID()
        let client = self.client
        let task = Task { @MainActor [weak self] in
            defer {
                if self?.userFetchTasks[userID]?.id == taskID {
                    self?.userFetchTasks.removeValue(forKey: userID)
                }
            }
            guard let item = try? await client.users.fetchItem(id: userID) else {
                return
            }
            guard let self, !Task.isCancelled, !self.removedUserIDs.contains(userID) else {
                return
            }
            self.addMember(item)
        }
        userFetchTasks[userID] = (taskID, task)
    }
    
}

// MARK: - Member Access
extension GroupCallMembersDataSource {
    
    /// Returns `false` if the user is already a member.
    @discardableResult
    func addMember(_ item: UserItem) -> Bool {
        let userID = item.userId
        removedUserIDs.remove(userID)
        guard !members.contains(where: { $0.item.userId == userID }) else {
            return false
        }
        // These may be reported before the user is loaded from database
        let isConnected = connectedUserIDs.contains(userID)
        let isTrackDisabled = disabledTrackUserIDs.contains(userID)
        let member = Member(
            item: item,
            status: isTrackDisabled ? .isTrackDisabled : nil,
            isConnected: isConnected,
        )
        let insertionIndex = userID == client.userID ? 0 : members.count
        members.insert(member, at: insertionIndex)
        if let collectionView {
            let indexPath = indexPathForMember(at: insertionIndex)
            collectionView.insertItems(at: [indexPath])
        }
        if isConnected {
            inviteeUserIDs.remove(userID)
        }
        return true
    }
    
    func removeMember(with userID: String, onlyIfNotConnected: Bool) {
        if let indexToDelete = members.firstIndex(where: { $0.item.userId == userID }) {
            guard !members[indexToDelete].isConnected || !onlyIfNotConnected else {
                return
            }
            removedUserIDs.insert(userID)
            connectedUserIDs.remove(userID)
            disabledTrackUserIDs.remove(userID)
            userFetchTasks.removeValue(forKey: userID)?.task.cancel()
            let indexPath = indexPathForMember(at: indexToDelete)
            members.remove(at: indexToDelete)
            collectionView?.deleteItems(at: [indexPath])
        } else if !onlyIfNotConnected || !connectedUserIDs.contains(userID) {
            removedUserIDs.insert(userID)
            connectedUserIDs.remove(userID)
            disabledTrackUserIDs.remove(userID)
            userFetchTasks.removeValue(forKey: userID)?.task.cancel()
        }
    }
    
    func updateMembers(with audioLevels: [String: Double]) {
        for (index, member) in members.enumerated() {
            let oldStatus = member.status
            let audioLevel = audioLevels[member.item.userId] ?? 0
            member.update(with: audioLevel)
            if member.status != oldStatus {
                let indexPath = indexPathForMember(at: index)
                if let cell = collectionView?.cellForItem(at: indexPath) as? CallMemberCell {
                    cell.status = member.status
                }
            }
        }
    }
    
    func setMember(with userID: String, isTrackDisabled: Bool) {
        if isTrackDisabled {
            disabledTrackUserIDs.insert(userID)
        } else {
            disabledTrackUserIDs.remove(userID)
        }
        guard let index = members.firstIndex(where: { $0.item.userId == userID }) else {
            return
        }
        let member = members[index]
        member.status = isTrackDisabled ? .isTrackDisabled : nil
        if let cell = cellForMember(at: index) {
            cell.status = member.status
        }
    }
    
    func setMember(with userID: String, isConnected: Bool) {
        if isConnected {
            removedUserIDs.remove(userID)
            connectedUserIDs.insert(userID)
            inviteeUserIDs.remove(userID)
        } else {
            connectedUserIDs.remove(userID)
        }
        guard let index = members.firstIndex(where: { $0.item.userId == userID }) else {
            client.logs.call.warning(category: "GroupCallMembersDataSource", message: "Reports absent member connected: \(userID)")
            fetchAndInsertMemberIfNeeded(userID: userID)
            return
        }
        let member = members[index]
        member.isConnected = isConnected
        if let cell = cellForMember(at: index) {
            cell.connectingView.isHidden = isConnected
        }
    }
    
    func member(at indexPath: IndexPath) -> Member? {
        guard indexPath.item > 0 else {
            // Add member button
            return nil
        }
        let index = indexPath.item - 1
        if index < members.count {
            return members[index]
        } else {
            return nil
        }
    }
    
}

// MARK: - Invitee Access
extension GroupCallMembersDataSource {
    
    func reportInviting(with userItems: [UserItem]) {
        let insertedUserIDs: [String] = userItems.compactMap { item in
            addMember(item) ? item.userId : nil
        }
        inviteeUserIDs.formUnion(insertedUserIDs)
    }
    
    func reportStopInviting(with userID: String) {
        inviteeUserIDs.remove(userID)
        removeMember(with: userID, onlyIfNotConnected: true)
    }
    
}

// MARK: - Definitions
extension GroupCallMembersDataSource {
    
    final class Member {
        
        enum Status {
            case isSpeaking
            case isTrackDisabled
        }
        
        let item: UserItem
        
        var status: Status?
        var isConnected: Bool
        
        init(item: UserItem, status: Status?, isConnected: Bool) {
            self.item = item
            self.status = status
            self.isConnected = isConnected
        }
        
        func update(with audioLevel: Double) {
            switch status {
            case .isTrackDisabled:
                break
            case .isSpeaking, .none:
                if audioLevel > 0.01 {
                    status = .isSpeaking
                } else {
                    status = nil
                }
            }
        }
        
    }
    
}

// MARK: - UICollectionViewDataSource
extension GroupCallMembersDataSource: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        assert(collectionView == self.collectionView)
        return members.count + 1
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        assert(collectionView == self.collectionView)
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.call_member, for: indexPath)!
        if indexPath.item == 0 {
            cell.avatarWrapperView.backgroundColor = R.color.button_background_secondary()
            cell.avatarImageView.imageView.contentMode = .center
            cell.avatarImageView.image = R.image.ic_title_add()
            cell.connectingView.isHidden = true
            cell.label.text = R.string.localizable.add()
        } else {
            cell.avatarWrapperView.backgroundColor = .background
            cell.avatarImageView.imageView.contentMode = .scaleAspectFill
            if let member = self.member(at: indexPath) {
                cell.avatarImageView.setImage(with: member.item)
                cell.connectingView.isHidden = member.isConnected
                cell.label.text = member.item.fullName
                cell.status = member.status
            }
        }
        cell.hasBiggerLayout = false
        return cell
    }
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        assert(collectionView == self.collectionView) // Set self.collectionView = x instead of x.dataSource = self
        return 1
    }
    
}

// MARK: - Private Works
extension GroupCallMembersDataSource {
    
    @objc private func membersDidChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let conversationID = userInfo[GroupCallMembersManager.UserInfoKey.conversationID] as? String,
              conversationID == self.conversationID,
              let inCallIDs = userInfo[GroupCallMembersManager.UserInfoKey.userIDs] as? [String]
        else {
            return
        }
        let memberIDs = members.map(\.item.userId)
        let idsToRemove = memberIDs.filter { id in
            !inCallIDs.contains(id) && !inviteeUserIDs.contains(id) && id != client.userID
        }
        guard !idsToRemove.isEmpty else {
            return
        }
        client.logs.call.info(category: "GroupCallMembersDataSource", message: "Removing members by manager change: \(idsToRemove)")
        for id in idsToRemove {
            removeMember(with: id, onlyIfNotConnected: false)
        }
    }
    
    private func indexPathForMember(at index: Int) -> IndexPath {
        IndexPath(row: index + 1, section: 0) // 1 for add button
    }
    
    private func cellForMember(at index: Int) -> CallMemberCell? {
        guard let collectionView else {
            return nil
        }
        let indexPath = indexPathForMember(at: index)
        let cell = collectionView.cellForItem(at: indexPath)
        return cell as? CallMemberCell
    }
    
}
