import Foundation
import MixinClient

// Account-scoped storage for active group call members.
// Members are first retrieved when a conversation opens or KRAKEN_PUBLISH is received,
// then kept in sync with Kraken signals and 30-second peer polling.
// The current user is NOT stored here.

@MainActor
final class GroupCallMembersManager {
    
    enum UserInfoKey {
        static let userIDs = "uids"
        static let conversationID = "cid"
    }
    
    static let membersDidChangeNotification = Notification.Name("one.mixin.messenger.GroupCallMembersManager.MembersDidChange")
    
    private let client: MixinClient
    private let pollingInterval: Duration = .seconds(30)
    
    private var memberIDsByConversation: [String: [String]] = [:]
    private var loadTasks: [String: Task<[String], Never>] = [:]
    private var pollingTasks: [String: Task<Void, Never>] = [:]
    private var isInvalidated = false
    
    init(client: MixinClient) {
        self.client = client
    }
    
    func invalidate() {
        isInvalidated = true
        for task in loadTasks.values {
            task.cancel()
        }
        loadTasks.removeAll()
        for task in pollingTasks.values {
            task.cancel()
        }
        pollingTasks.removeAll()
        memberIDsByConversation.removeAll()
    }
    
    func memberIDs(forConversationWith id: String) -> [String] {
        memberIDsByConversation[id] ?? []
    }
    
    func loadMembers(forConversationWith id: String) {
        guard !isInvalidated else {
            return
        }
        guard memberIDsByConversation[id] == nil else {
            if let existing = memberIDsByConversation[id], !existing.isEmpty {
                beginPolling(forConversationWith: id)
            }
            return
        }
        _ = startLoadTask(forConversationWith: id)
    }
    
    func requestMemberIDs(forConversationWith id: String) async -> [String] {
        guard !isInvalidated else {
            return []
        }
        if let cached = memberIDsByConversation[id] {
            return cached
        }
        let task = startLoadTask(forConversationWith: id)
        return await task.value
    }
    
    func addMember(with userID: String, toConversationWith conversationID: String) {
        guard !isInvalidated, userID != client.userID else {
            return
        }
        client.logs.call.info(category: "GroupCallMembersManager", message: "Add member: \(userID), to: \(conversationID)")
        var ids = memberIDsByConversation[conversationID] ?? []
        if !ids.contains(userID) {
            ids.append(userID)
            memberIDsByConversation[conversationID] = ids
            postMembersDidChange(conversationID: conversationID, userIDs: ids)
        }
        beginPolling(forConversationWith: conversationID)
    }
    
    func removeMember(with userID: String, fromConversationWith conversationID: String) {
        guard !isInvalidated, var members = memberIDsByConversation[conversationID] else {
            return
        }
        client.logs.call.info(category: "GroupCallMembersManager", message: "Remove member: \(userID), from: \(conversationID)")
        let countBefore = members.count
        members.removeAll { $0 == userID }
        if members.count != countBefore {
            memberIDsByConversation[conversationID] = members
            postMembersDidChange(conversationID: conversationID, userIDs: members)
        }
        if members.isEmpty {
            endPolling(forConversationWith: conversationID)
        }
    }
    
    func handleParticipantsChanged(conversationID: String) {
        guard !isInvalidated,
              let members = memberIDsByConversation[conversationID],
              !members.isEmpty
        else {
            return
        }
        let client = self.client
        Task { @MainActor [weak self] in
            do {
                let participant = try await client.participants.fetch(
                    conversationID: conversationID,
                    userID: client.userID,
                )
                guard let self, !self.isInvalidated, participant == nil else {
                    return
                }
                self.memberIDsByConversation[conversationID] = []
                self.endPolling(forConversationWith: conversationID)
                self.postMembersDidChange(conversationID: conversationID, userIDs: [])
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.call.error(category: "GroupCallMembersManager", message: "Failed to check participant: \(error)")
                }
            }
        }
    }
    
    @discardableResult
    private func startLoadTask(forConversationWith id: String) -> Task<[String], Never> {
        if let existing = loadTasks[id] {
            return existing
        }
        let client = self.client
        let task = Task<[String], Never> { @MainActor [weak self] in
            defer {
                self?.loadTasks.removeValue(forKey: id)
            }
            guard let self, !self.isInvalidated else {
                return []
            }
            do {
                let participant = try await client.participants.fetch(
                    conversationID: id,
                    userID: client.userID,
                )
                guard !Task.isCancelled, !self.isInvalidated else {
                    return []
                }
                guard participant != nil else {
                    let previous = self.memberIDsByConversation[id]
                    self.memberIDsByConversation[id] = []
                    self.endPolling(forConversationWith: id)
                    if previous != [] {
                        self.postMembersDidChange(conversationID: id, userIDs: [])
                    }
                    return []
                }
                let peers = try await client.listKrakenPeers(conversationID: id, timeout: .seconds(5))
                guard !Task.isCancelled, !self.isInvalidated else {
                    return []
                }
                let ids = peers.map(\.userID).filter { $0 != client.userID }
                client.logs.call.info(category: "GroupCallMembersManager", message: "\(ids.count) members are loaded for conversation: \(id)")
                self.memberIDsByConversation[id] = ids
                self.postMembersDidChange(conversationID: id, userIDs: ids)
                if !ids.isEmpty {
                    self.beginPolling(forConversationWith: id)
                }
                return ids
            } catch {
                if !Task.isCancelled && !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.call.info(category: "GroupCallMembersManager", message: "Load members failed for conversation: \(id), error: \(error)")
                }
                return self.memberIDsByConversation[id] ?? []
            }
        }
        loadTasks[id] = task
        return task
    }
    
    private func beginPolling(forConversationWith conversationID: String) {
        guard !isInvalidated, pollingTasks[conversationID] == nil else {
            return
        }
        let client = self.client
        let interval = self.pollingInterval
        client.logs.call.info(category: "PeerPolling", message: "Begin polling members for \(conversationID)")
        pollingTasks[conversationID] = Task { @MainActor [weak self] in
            defer {
                self?.pollingTasks.removeValue(forKey: conversationID)
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self, !self.isInvalidated else {
                    return
                }
                do {
                    let peers = try await client.listKrakenPeers(
                        conversationID: conversationID,
                        timeout: .seconds(5),
                    )
                    guard !Task.isCancelled, !self.isInvalidated else {
                        return
                    }
                    let remoteUserIDs = Set(peers.map(\.userID).filter { $0 != client.userID })
                    let localUserIDs = self.memberIDsByConversation[conversationID] ?? []
                    client.logs.call.info(category: "PeerPolling", message: "cid: \(conversationID), remote id: \(remoteUserIDs), local id: \(localUserIDs)")
                    let filtered = localUserIDs.filter(remoteUserIDs.contains)
                    self.memberIDsByConversation[conversationID] = filtered
                    self.postMembersDidChange(conversationID: conversationID, userIDs: filtered)
                    if filtered.isEmpty {
                        client.logs.call.info(category: "PeerPolling", message: "Member polling for \(conversationID) ends")
                        return
                    }
                } catch {
                    if !Task.isCancelled && !MixinClientError.isLifecycleInterruption(error) {
                        client.logs.call.info(category: "PeerPolling", message: "Peer request failed. cid: \(conversationID), error: \(error)")
                    }
                }
            }
        }
    }
    
    private func endPolling(forConversationWith id: String) {
        guard let task = pollingTasks.removeValue(forKey: id) else {
            return
        }
        task.cancel()
        client.logs.call.info(category: "PeerPolling", message: "End polling members for \(id)")
    }
    
    private func postMembersDidChange(conversationID: String, userIDs: [String]) {
        let userInfo: [String: Any] = [
            Self.UserInfoKey.conversationID: conversationID,
            Self.UserInfoKey.userIDs: userIDs,
        ]
        NotificationCenter.default.post(
            name: Self.membersDidChangeNotification,
            object: self,
            userInfo: userInfo,
        )
    }
    
}
