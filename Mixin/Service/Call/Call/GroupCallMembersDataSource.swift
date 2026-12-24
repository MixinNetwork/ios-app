import UIKit
import MixinClient

// Data source of visible members in a group call.

private let debugWithNumerousMembers = false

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
    
    private var indices: [String: Int] // Map user ID to member's index to improve responsiveness
    private var inviteeUserIDs: Set<String>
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
        let indices = allMembers.enumerated().reduce(into: [String: Int]()) { map, enumerated in
            map[enumerated.element.item.userId] = enumerated.offset
        }
        
        self.client = client
        self.membersManager = membersManager
        self.conversationID = conversationID
        self.members = allMembers
        self.indices = indices
        self.inviteeUserIDs = Set(invitees.map(\.userId))
        super.init()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(membersDidChange(_:)),
            name: GroupCallMembersManager.membersDidChangeNotification,
            object: membersManager,
        )
        loadInitialMembers(currentUserIncluded: currentUser != nil)
    }
    
    deinit {
        loadTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
    private func loadInitialMembers(currentUserIncluded: Bool) {
        let client = self.client
        let membersManager = self.membersManager
        let conversationID = self.conversationID
        loadTask = Task { @MainActor [weak self] in
            var ids = await membersManager.requestMemberIDs(forConversationWith: conversationID)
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
            for item in items {
                let member = Member(item: item, status: nil, isConnected: false)
                if item.userId == client.userID {
                    self.insertSelfMemberIfNeeded(member)
                } else {
                    self.addMember(member, onConflict: .discard)
                }
            }
        }
    }
    
    private func insertSelfMemberIfNeeded(_ member: Member) {
        guard indices[member.item.userId] == nil else {
            return
        }
        members.insert(member, at: 0)
        indices = members.enumerated().reduce(into: [:]) { map, enumerated in
            map[enumerated.element.item.userId] = enumerated.offset
        }
        if let collectionView {
            let indexPath = indexPathForMember(at: 0)
            collectionView.insertItems(at: [indexPath])
        }
    }
    
}

// MARK: - Member Access
extension GroupCallMembersDataSource {
    
    /// Returns true on overwritten or appending, false on no operation.
    @discardableResult
    func addMember(_ member: Member, onConflict resolve: ConflictResolve) -> Bool {
        if let index = indices[member.item.userId] {
            switch resolve {
            case .overwrite:
                members[index] = member
                if let cell = cellForMember(at: index) {
                    cell.connectingView.isHidden = member.isConnected
                    cell.status = member.status
                }
                if member.isConnected {
                    inviteeUserIDs.remove(member.item.userId)
                }
                return true
            case .discard:
                return false
            }
        } else {
            let index = members.count
            members.append(member)
            indices[member.item.userId] = index
            if let collectionView {
                let indexPath = indexPathForMember(at: index)
                collectionView.insertItems(at: [indexPath])
            }
            if member.isConnected {
                inviteeUserIDs.remove(member.item.userId)
            }
            return true
        }
    }
    
    func removeMember(with userID: String, onlyIfNotConnected: Bool) {
        guard let indexToDelete = indices[userID] else {
            return
        }
        guard !members[indexToDelete].isConnected || !onlyIfNotConnected else {
            return
        }
        let indexPath = indexPathForMember(at: indexToDelete)
        indices[userID] = nil
        members.remove(at: indexToDelete)
        indices = indices.mapValues { index in
            if index > indexToDelete {
                index - 1
            } else {
                index
            }
        }
        collectionView?.deleteItems(at: [indexPath])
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
        guard let index = indices[userID] else {
            return
        }
        guard index >= 0 && index < members.count else {
            client.logs.call.error(category: "GroupCallMembersDataSource", message: "Invalid index for: \(userID)")
            assertionFailure()
            return
        }
        let member = members[index]
        assert(member.item.userId == userID)
        member.status = isTrackDisabled ? .isTrackDisabled : nil
        if let cell = cellForMember(at: index) {
            cell.status = member.status
        }
    }
    
    func setMember(with userID: String, isConnected: Bool) {
        guard let index = indices[userID] else {
            client.logs.call.warning(category: "GroupCallMembersDataSource", message: "Reports absent member connected: \(userID)")
            let client = self.client
            Task { @MainActor [weak self] in
                guard let item = try? await client.users.fetchItem(id: userID) else {
                    return
                }
                let member = Member(item: item, status: nil, isConnected: isConnected)
                self?.addMember(member, onConflict: .overwrite)
            }
            return
        }
        guard index >= 0 && index < members.count else {
            client.logs.call.error(category: "GroupCallMembersDataSource", message: "Invalid index for: \(userID)")
            assertionFailure()
            return
        }
        let member = members[index]
        assert(member.item.userId == userID)
        member.isConnected = isConnected
        if let cell = cellForMember(at: index) {
            cell.connectingView.isHidden = isConnected
        }
        if member.isConnected {
            inviteeUserIDs.remove(member.item.userId)
        }
    }
    
    func member(at indexPath: IndexPath) -> Member? {
        guard indexPath.item > 0 else {
            // Add member button
            return nil
        }
        let index: Int
        if debugWithNumerousMembers {
            index = (indexPath.item - 1) % members.count
        } else {
            index = indexPath.item - 1
        }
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
            let member = Member(item: item, status: nil, isConnected: false)
            return addMember(member, onConflict: .discard) ? item.userId : nil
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
    
    enum ConflictResolve {
        case overwrite
        case discard
    }
    
}

// MARK: - UICollectionViewDataSource
extension GroupCallMembersDataSource: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        assert(collectionView == self.collectionView)
        if debugWithNumerousMembers {
            return (members.count * 10) + 1
        } else {
            return members.count + 1
        }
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
