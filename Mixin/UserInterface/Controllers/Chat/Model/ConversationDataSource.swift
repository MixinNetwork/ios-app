import MixinClient
import UIKit
import AVKit
import SDWebImage
import CoreServices
import MessagingEngine
import MixinStorage

class ConversationDataSource {
    
    enum UserInfoKey {
        static let unreadMessageCount = "unread_count"
        static let mentionedMessageIds = "mention_ids"
    }
    
    static let newMessageOutOfVisibleBoundsNotification = Notification.Name("one.mixin.messenger.ConversationDataSource.MessageOutOfBounds")
    
    let client: MixinClient
    let queue = DispatchQueue(label: "one.mixin.ios.conversation.datasource")
    
    var ownerUser: UserItem?
    var firstUnreadMessageId: String?
    var focusIndexPath: IndexPath?
    var selectedViewModels = [String: MessageViewModel]() // Key is message id
    
    weak var tableView: ConversationTableView?
    
    private let numberOfMessagesOnPaging = 100
    private let numberOfMessagesOnReloading = 35
    private var eventTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var pendingRead: Task<Void, Never>?
    private let factory: MessageViewModelFactory
    
    private(set) var conversation: ConversationItem {
        didSet {
            category = conversation.category == ConversationCategory.contact.rawValue ? .contact : .group
        }
    }
    private(set) var dates = [String]()
    private(set) var loadedMessageIds = SafeSet<String>()
    private(set) var didLoadInitialPage = false
    private(set) var didLoadLatestMessage = false
    private(set) var category: Category
    private(set) var canEditExpiration: Bool
    
    private var highlight: Highlight?
    private var viewModels = [String: [MessageViewModel]]()
    private var didLoadEarliestMessage = false
    private var isLoadingAbove = false
    private var isLoadingBelow = false
    private var canInsertUnreadHint = true
    private var messageProcessingIsCancelled = false
    private var pendingPinningUpdateMessageId: String?
    
    var layoutSize: CGSize {
        DispatchQueue.syncOnMain {
            guard
                let scene = UIApplication.shared.firstWindowScene,
                let window = scene.keyWindow
            else {
                return CGSize(width: 320, height: 568)
            }
            var size = window.bounds.size
            if scene.interfaceOrientation.isLandscape {
                swap(&size.width, &size.height)
            }
            return size
        }
    }
    
    var conversationId: String {
        return conversation.conversationId
    }
    
    var lastIndexPath: IndexPath? {
        let section = dates.count - 1
        guard section >= 0, let rowCount = viewModels(for: section)?.count else {
            return nil
        }
        return IndexPath(row: rowCount - 1, section: section)
    }
    
    var visibleMessageIds: [String] {
        let ids = tableView?.indexPathsForVisibleRows?
            .compactMap(viewModel(for:))
            .map({ $0.message.messageId })
        return ids ?? []
    }
    
    private var visiblePositions: [ConversationViewController.Position] {
        guard let tableView, let indexPaths = tableView.indexPathsForVisibleRows else {
            return []
        }
        return indexPaths.sorted().compactMap { indexPath in
            guard let message = viewModel(for: indexPath)?.message else {
                return nil
            }
            let rect = tableView.rectForRow(at: indexPath)
            let offset = tableView.contentInset.top + tableView.contentOffset.y - rect.origin.y
            return ConversationViewController.Position(messageId: message.messageId, offset: offset)
        }
    }
    
    // MARK: - Interface
    init(
        client: MixinClient,
        messageFonts: MessageFontSet,
        conversation: ConversationItem,
        highlight: Highlight?,
        ownerUser: UserItem?,
    ) {
        self.client = client
        factory = MessageViewModelFactory(client: client, messageFonts: messageFonts)
        self.conversation = conversation
        self.highlight = highlight
        self.ownerUser = ownerUser
        self.category = conversation.category == ConversationCategory.contact.rawValue ? .contact : .group
        self.canEditExpiration = conversation.category == ConversationCategory.contact.rawValue
        factory.delegate = self
    }
    
    deinit {
        eventTask?.cancel()
        lifecycleTask?.cancel()
    }
    
    private typealias InitialPage = (
        rows: [MessageItem],
        didLoadEarliestMessage: Bool,
        didLoadLatestMessage: Bool,
        initialMessageId: String?,
        unread: (firstID: String?, count: Int),
        mentions: [String],
    )
    
    func initData(completion: @escaping () -> Void) {
        let id = conversationId
        let count = numberOfMessagesOnReloading
        let userID = client.userID
        let position = ConversationViewController.positions[id]?.messageId
        let targets = [highlight?.messageId].compactMap { $0 }
        // Subscribe before reading, so that changes made after the read are buffered.
        let events = client.eventsSync()
        let loadedSync: Bool
        do {
            let page = try client.readChatSync { db in
                try Self.fetchInitialPage(
                    in: db,
                    conversationID: id,
                    userID: userID,
                    targets: targets,
                    position: position,
                    limit: count,
                )
            }
            applyInitialPage(
                page,
                restoring: nil,
                prepareBeforeReload: nil,
                completion: completion,
                animatedReloading: false,
            )
            loadedSync = true
        } catch {
            if !MixinClientError.isLifecycleInterruption(error) {
                client.logs.general.error(category: "Chat", message: "\(error)")
            }
            loadedSync = false
        }
        eventTask?.cancel()
        eventTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else {
                return
            }
            self?.refreshExpirationPermission()
            if !loadedSync {
                self?.reload(
                    initialMessageId: nil,
                    prepareBeforeReload: nil,
                    completion: completion,
                    animatedReloading: false,
                )
            }
            for await event in events {
                guard !Task.isCancelled else {
                    return
                }
                self?.receive(event)
            }
        }
        lifecycleTask?.cancel()
        lifecycleTask = Task { @MainActor [weak self, client] in
            for await event in await client.lifecycleEvents() {
                guard !Task.isCancelled else {
                    return
                }
                switch event {
                case .didResumeAccess:
                    self?.reloadKeepingPosition()
                default:
                    break
                }
            }
        }
    }
    
    func cancelMessageProcessing() {
        messageProcessingIsCancelled = true
        pendingRead?.cancel()
        eventTask?.cancel()
        lifecycleTask?.cancel()
    }
    
    func reload(
        initialMessageId: String?,
        prepareBeforeReload: (() -> Void)?,
        completion: (() -> Void)?,
        animatedReloading: Bool,
    ) {
        let id = conversationId
        let count = numberOfMessagesOnReloading
        let userID = client.userID
        if initialMessageId != nil {
            ConversationViewController.positions[id] = nil
        }
        let position = ConversationViewController.positions[id]?.messageId
        let targets = [initialMessageId ?? highlight?.messageId].compactMap { $0 }
        schedule { client in
            try await client.readChat { db in
                try Self.fetchInitialPage(
                    in: db,
                    conversationID: id,
                    userID: userID,
                    targets: targets,
                    position: position,
                    limit: count,
                )
            }
        } apply: { [self] result in
            guard let result else {
                DispatchQueue.main.async {
                    completion?()
                }
                return
            }
            applyInitialPage(
                result,
                restoring: nil,
                prepareBeforeReload: prepareBeforeReload,
                completion: completion,
                animatedReloading: animatedReloading,
            )
        }
    }
    
    /// Reloads messages changed by other processes. Messages on screen stay where they are, unless
    /// it's already at the bottom, then it shows the first unread message or the latest one.
    func reloadKeepingPosition() {
        guard didLoadInitialPage, let tableView else {
            reload(
                initialMessageId: nil,
                prepareBeforeReload: nil,
                completion: nil,
                animatedReloading: false,
            )
            return
        }
        let visibleHeight = tableView.bounds.height - tableView.adjustedContentInset.bottom
        let isAtBottom = tableView.bottomDistance <= visibleHeight + 1
        if didLoadLatestMessage && isAtBottom {
            // The highlighted message has been left behind, don't go back to it
            highlight = nil
            reload(
                initialMessageId: nil,
                prepareBeforeReload: nil,
                completion: nil,
                animatedReloading: false,
            )
            return
        }
        let id = conversationId
        let count = numberOfMessagesOnReloading
        let userID = client.userID
        let hints = [MessageItem.encryptionHintMessageId, MessageItem.disappearingMessageHintID]
        // Some of them may have expired or been deleted, the first one available becomes the anchor
        let positions = visiblePositions.filter { !hints.contains($0.messageId) }
        // Paging with the messages being replaced would leave a gap
        isLoadingAbove = true
        isLoadingBelow = true
        schedule { client in
            try await client.readChat { db in
                try Self.fetchInitialPage(
                    in: db,
                    conversationID: id,
                    userID: userID,
                    targets: positions.map(\.messageId),
                    position: nil,
                    limit: count,
                )
            }
        } apply: { [self] result in
            guard var page = result else {
                DispatchQueue.main.async {
                    self.isLoadingAbove = false
                    self.isLoadingBelow = false
                }
                return
            }
            let loadedIDs = Set(page.rows.map(\.messageId))
            // It may have been scrolled during the read
            let currentPositions = DispatchQueue.main.sync {
                self.visiblePositions
            }
            let position = (currentPositions + positions).first { loadedIDs.contains($0.messageId) }
            if let position {
                page.initialMessageId = position.messageId
            }
            applyInitialPage(
                page,
                restoring: position,
                prepareBeforeReload: {
                    self.isLoadingAbove = false
                    self.isLoadingBelow = false
                },
                completion: nil,
                animatedReloading: false,
            )
        }
    }
    
    private static func fetchInitialPage(
        in db: UserStore.Chat,
        conversationID: String,
        userID: String,
        targets: [String],
        position: String?,
        limit: Int,
    ) throws -> InitialPage {
        let hints = [MessageItem.encryptionHintMessageId, MessageItem.disappearingMessageHintID]
        let unread = try db.unread(conversationID: conversationID, userID: userID)
        let mentions = try db.unreadMentions(conversationID: conversationID)
        for anchor in targets + [unread.firstID, position].compactMap({ $0 }) {
            if hints.contains(anchor) {
                let rows = try db.messages(
                    MessageItem.self,
                    conversationID: conversationID,
                    anchorID: nil,
                    older: false,
                    limit: limit,
                    categories: [],
                )
                return (rows, true, rows.count < limit, position, unread, mentions)
            }
            if let page = try db.window(MessageItem.self, conversationID: conversationID, around: anchor, limit: limit) {
                let focus = anchor == unread.firstID && !targets.contains(anchor) ? nil : anchor
                return (page.0, page.1, page.2, focus, unread, mentions)
            }
        }
        let rows = try db.messages(
            MessageItem.self,
            conversationID: conversationID,
            anchorID: nil,
            older: true,
            limit: limit,
            categories: [],
        )
        return (rows, rows.count < limit, true, nil, unread, mentions)
    }
    
    private func applyInitialPage(
        _ page: InitialPage,
        restoring restoredPosition: ConversationViewController.Position?,
        prepareBeforeReload: (() -> Void)?,
        completion: (() -> Void)?,
        animatedReloading: Bool,
    ) {
        let (rows, didLoadEarliestMessage, didLoadLatestMessage, initialMessageId, unread, mentions) = page
        var messages = rows
        canInsertUnreadHint = true
        firstUnreadMessageId = unread.firstID
        let unreadMessagesCount = unread.count
        var unreadMentionMessageIds = mentions
        loadedMessageIds = SafeSet<String>(messages.map({ $0.messageId }))
        if messages.count > 0, highlight == nil, let firstUnreadMessageId = self.firstUnreadMessageId, let firstUnreadIndex = messages.firstIndex(where: { $0.messageId == firstUnreadMessageId }) {
            let firstUnreadMessge = messages[firstUnreadIndex]
            let hint = MessageItem(category: MessageCategory.extUnread.rawValue, conversationId: conversationId, createdAt: firstUnreadMessge.createdAt)
            messages.insert(hint, at: firstUnreadIndex)
            self.firstUnreadMessageId = nil
            canInsertUnreadHint = false
        }
        var (dates, viewModels) = factory.viewModels(with: messages, fits: layoutSize.width)
        if didLoadEarliestMessage {
            let hints = conversationHintViewModels(fits: layoutSize.width)
            if !hints.isEmpty {
                let date: String
                if let firstDate = dates.first {
                    date = firstDate
                } else {
                    date = DateFormatter.yyyymmdd.string(from: Date())
                    dates.append(date)
                }
                viewModels[date, default: []].insert(contentsOf: hints, at: 0)
            }
        }
        var initialIndexPath: IndexPath?
        var offset: CGFloat = 0
        
        if let initialMessageId = initialMessageId {
            initialIndexPath = firstIndexPath(ofDates: dates, viewModels: viewModels, where: { $0.messageId == initialMessageId })
            if let restoredPosition, initialMessageId == restoredPosition.messageId {
                offset = restoredPosition.offset
            } else if let position = ConversationViewController.positions[conversationId], initialMessageId == position.messageId, highlight == nil {
                offset = position.offset
            } else {
                offset -= ConversationDateHeaderView.height
            }
        } else if let unreadHintIndexPath = firstIndexPath(ofDates: dates, viewModels: viewModels, where: { $0.category == MessageCategory.extUnread.rawValue }) {
            if unreadHintIndexPath.section == 0,
               let precedingViewModels = viewModels[dates[0]]?.prefix(unreadHintIndexPath.row),
               !precedingViewModels.isEmpty,
               precedingViewModels.allSatisfy({ $0.message.category == MessageCategory.extEncryption.rawValue })
            {
                initialIndexPath = IndexPath(row: 0, section: 0)
            } else {
                initialIndexPath = unreadHintIndexPath
            }
            offset -= ConversationDateHeaderView.height
        }
        DispatchQueue.syncOnMain {
            guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                return
            }
            prepareBeforeReload?()
            self.dates = dates
            self.viewModels = viewModels
            tableView.reloadData()
            self.didLoadEarliestMessage = didLoadEarliestMessage
            self.didLoadLatestMessage = didLoadLatestMessage
            let scrolling: () -> Void = {
                if let initialIndexPath = initialIndexPath {
                    self.focusIndexPath = initialIndexPath
                    if tableView.contentSize.height > self.layoutSize.height {
                        let rect = tableView.rectForRow(at: initialIndexPath)
                        let y = rect.origin.y + offset - tableView.contentInset.top
                        tableView.setContentOffsetYSafely(y)
                    }
                } else {
                    self.focusIndexPath = self.lastIndexPath
                    tableView.scrollToBottom(animated: false)
                }
            }
            if animatedReloading {
                UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseOut, animations: scrolling, completion: nil)
            } else {
                scrolling()
            }
            if restoredPosition != nil || ConversationViewController.positions[self.conversationId] != nil {
                var userInfo = [String: Any]()
                if !tableView.visibleCells.contains(where: { $0 is UnreadHintMessageCell }) {
                    userInfo[Self.UserInfoKey.unreadMessageCount] = unreadMessagesCount
                }
                unreadMentionMessageIds.removeAll(where: self.visibleMessageIds.contains)
                if !unreadMentionMessageIds.isEmpty {
                    userInfo[Self.UserInfoKey.mentionedMessageIds] = unreadMentionMessageIds
                }
                NotificationCenter.default.post(name: Self.newMessageOutOfVisibleBoundsNotification,
                                                object: self,
                                                userInfo: userInfo)
            }
            ConversationViewController.positions[self.conversationId] = nil
            self.didLoadInitialPage = true
            if UIApplication.shared.applicationState == .active {
                self.markConversationRead(id: self.conversationId)
            }
            selectTableViewRowsWithPreviousSelection()
            completion?()
        }
    }
    
    func markConversationRead(id: String) {
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client] in
            try await client.withMessaging { engine in
                try await engine.markConversationRead(conversationID: id)
            }
        }
    }
    
    func scrollToFirstUnreadMessageOrBottom() {
        guard let tableView = tableView else {
            return
        }
        if didLoadLatestMessage {
            if let firstUnreadMessageId = firstUnreadMessageId, let indexPath = indexPath(where: { $0.messageId == firstUnreadMessageId }) {
                tableView.scrollToRow(at: indexPath, at: .top, animated: true)
                self.firstUnreadMessageId = nil
            } else {
                tableView.scrollToBottom(animated: true)
            }
        } else {
            scrollToBottomAndReload(initialMessageId: firstUnreadMessageId, completion: nil)
        }
    }
    
    func scrollToTopAndReload(initialMessageId: String, completion: (() -> Void)?) {
        guard !self.messageProcessingIsCancelled else {
            return
        }
        didLoadEarliestMessage = true
        didLoadLatestMessage = true
        tableView?.setContentOffset(.zero, animated: true)
        ConversationViewController.positions[conversationId] = nil
        reload(
            initialMessageId: initialMessageId,
            prepareBeforeReload: nil,
            completion: completion,
            animatedReloading: false,
        )
    }
    
    func scrollToBottomAndReload(initialMessageId: String?, completion: (() -> Void)?) {
        guard !self.messageProcessingIsCancelled else {
            return
        }
        didLoadEarliestMessage = true
        didLoadLatestMessage = true
        highlight = nil
        ConversationViewController.positions[conversationId] = nil
        reload(
            initialMessageId: initialMessageId,
            prepareBeforeReload: { self.tableView?.bounds.origin.y = 0 },
            completion: completion,
            animatedReloading: true,
        )
    }
    
    func loadMoreAboveIfNeeded() {
        guard !isLoadingAbove, !didLoadEarliestMessage else {
            return
        }
        isLoadingAbove = true
        let requiredCount = self.numberOfMessagesOnPaging
        let conversationId = self.conversationId
        let layoutWidth = self.layoutSize.width
        guard let date = dates.first, let anchor = viewModels[date]?.first?.message.messageId else {
            isLoadingAbove = false
            return
        }
        schedule { client in
            try await client.messages.fetchItems(
                conversationID: conversationId,
                anchorID: anchor,
                older: true,
                limit: requiredCount,
                categories: [],
            )
        } apply: { [self] rows in
            guard var messages = rows else {
                DispatchQueue.main.async {
                    self.isLoadingAbove = false
                }
                return
            }
            let didLoadEarliestMessage = messages.count < requiredCount
            self.didLoadEarliestMessage = didLoadEarliestMessage
            messages = messages.filter{ !self.loadedMessageIds.contains($0.messageId) }
            self.loadedMessageIds.formUnion(messages.map({ $0.messageId }))
            var (dates, viewModels) = self.factory.viewModels(with: messages, fits: layoutWidth)
            if didLoadEarliestMessage {
                let hints = self.conversationHintViewModels(fits: layoutWidth)
                messages.insert(contentsOf: hints.map(\.message), at: 0)
                if let firstDate = dates.first {
                    viewModels[firstDate]?.insert(contentsOf: hints, at: 0)
                } else if let firstDate = self.dates.first {
                    dates = [firstDate]
                    viewModels[firstDate] = hints
                }
            }
            let bottomDistance = DispatchQueue.main.sync {
                self.tableView?.bottomDistance ?? 0
            }
            if let lastDate = dates.last, let viewModelsBeforeInsertion = self.viewModels[lastDate] {
                let messagesBeforeInsertion = Array(viewModelsBeforeInsertion.prefix(2)).map({ $0.message })
                let messagesForTheDate = Array(messages.suffix(2)) + messagesBeforeInsertion
                let styles = Array(0..<messagesForTheDate.count).map{
                    self.factory.style(forIndex: $0, messages: messagesForTheDate)
                }
                viewModels[lastDate]?.last?.style = styles[styles.count - messagesBeforeInsertion.count - 1]
                DispatchQueue.main.sync {
                    guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                        return
                    }
                    if let viewModel = self.viewModels[lastDate]?.first {
                        viewModel.style = styles[styles.count - messagesBeforeInsertion.count]
                        if let indexPath = self.indexPath(where: { $0.messageId == viewModel.message.messageId }), let cell = tableView.cellForRow(at: indexPath) as? MessageCell {
                            cell.render(viewModel: viewModel)
                            UIView.performWithoutAnimation {
                                tableView.beginUpdates()
                                tableView.endUpdates()
                            }
                        }
                    }
                }
            }
            DispatchQueue.main.sync {
                guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                    return
                }
                for date in dates.reversed() {
                    let newViewModels = viewModels[date]!
                    if self.viewModels[date] == nil {
                        self.dates.insert(date, at: 0)
                        self.viewModels[date] = newViewModels
                    } else {
                        self.viewModels[date]!.insert(contentsOf: newViewModels, at: 0)
                    }
                }
                tableView.reloadData()
                let y = tableView.contentSize.height - bottomDistance
                tableView.setContentOffsetYSafely(y)
                self.selectTableViewRowsWithPreviousSelection()
                self.isLoadingAbove = false
            }
        }
    }
    
    func loadMoreBelowIfNeeded() {
        guard !isLoadingBelow, !didLoadLatestMessage else {
            return
        }
        isLoadingBelow = true
        let conversationId = self.conversationId
        let requiredCount = self.numberOfMessagesOnPaging
        let layoutWidth = self.layoutSize.width
        var didLoadLatestMessage = false
        guard let date = dates.last, let anchor = viewModels[date]?.last?.message.messageId else {
            isLoadingBelow = false
            return
        }
        schedule { client in
            try await client.messages.fetchItems(
                conversationID: conversationId,
                anchorID: anchor,
                older: false,
                limit: requiredCount,
                categories: [],
            )
        } apply: { [self] rows in
            guard var messages = rows else {
                DispatchQueue.main.async {
                    self.isLoadingBelow = false
                }
                return
            }
            didLoadLatestMessage = messages.count < requiredCount
            messages = messages.filter{ !self.loadedMessageIds.contains($0.messageId) }
            self.loadedMessageIds.formUnion(messages.map({ $0.messageId }))
            if self.canInsertUnreadHint, let firstUnreadMessageId = self.firstUnreadMessageId, let index = messages.firstIndex(where: { $0.messageId == firstUnreadMessageId }) {
                let firstUnreadMessage = messages[index]
                let hint = MessageItem(category: MessageCategory.extUnread.rawValue, conversationId: conversationId, createdAt: firstUnreadMessage.createdAt)
                messages.insert(hint, at: index)
                self.canInsertUnreadHint = false
            }
            let (dates, viewModels) = self.factory.viewModels(with: messages, fits: layoutWidth)
            if let firstDate = dates.first, let messagesBeforeAppend = self.viewModels[firstDate]?.suffix(2).map({ $0.message }) {
                let messagesForTheDate = messagesBeforeAppend + messages.prefix(2)
                let styles = Array(0..<messagesForTheDate.count).map {
                    self.factory.style(forIndex: $0, messages: messagesForTheDate)
                }
                viewModels[firstDate]?.first?.style = styles[messagesBeforeAppend.count]
                DispatchQueue.main.sync {
                    guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                        return
                    }
                    if let viewModel = self.viewModels[firstDate]?.last {
                        viewModel.style = styles[messagesBeforeAppend.count - 1]
                        if let indexPath = self.indexPath(where: { $0.messageId == viewModel.message.messageId }), let cell = tableView.cellForRow(at: indexPath) as? MessageCell {
                            cell.render(viewModel: viewModel)
                            tableView.beginUpdates()
                            tableView.endUpdates()
                        }
                    }
                }
            }
            DispatchQueue.main.sync {
                guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                    return
                }
                for date in dates {
                    let newViewModels = viewModels[date]!
                    if self.viewModels[date] == nil {
                        self.dates.append(date)
                        self.viewModels[date] = newViewModels
                    } else {
                        self.viewModels[date]!.append(contentsOf: newViewModels)
                    }
                }
                if !viewModels.isEmpty {
                    tableView.reloadData()
                }
                self.selectTableViewRowsWithPreviousSelection()
                self.didLoadLatestMessage = didLoadLatestMessage
                self.isLoadingBelow = false
            }
        }
    }
    
    func removeViewModel(at indexPath: IndexPath) -> (didRemoveRow: Bool, didRemoveSection: Bool) {
        var didRemoveRow = false
        var didRemoveSection = false
        let date = dates[indexPath.section]
        if let viewModel = viewModels[date]?.remove(at: indexPath.row) {
            didRemoveRow = true
            loadedMessageIds.remove(viewModel.message.messageId)
        }
        if let viewModels = viewModels[date], viewModels.isEmpty {
            if let index = dates.firstIndex(of: date) {
                didRemoveSection = true
                dates.remove(at: index)
            }
            self.viewModels[date] = nil
        }
        if let viewModels = self.viewModels[date] {
            let indexBeforeDeletedMessage = indexPath.row - 1
            let indexAfterDeletedMessage = indexPath.row
            if indexBeforeDeletedMessage >= 0 {
                let style = factory.style(forIndex: indexBeforeDeletedMessage, viewModels: viewModels)
                self.viewModels[date]?[indexBeforeDeletedMessage].style = style
            }
            if indexAfterDeletedMessage < viewModels.count {
                let style = factory.style(forIndex: indexAfterDeletedMessage, viewModels: viewModels)
                self.viewModels[date]?[indexAfterDeletedMessage].style = style
            }
        }
        return (didRemoveRow, didRemoveSection)
    }
    
    func viewModels(for section: Int) -> [MessageViewModel]? {
        guard section < dates.count else {
            return nil
        }
        let date = dates[section]
        return viewModels[date]
    }
    
    func viewModel(for indexPath: IndexPath) -> MessageViewModel? {
        guard let viewModels = viewModels(for: indexPath.section), indexPath.row < viewModels.count else {
            return nil
        }
        return viewModels[indexPath.row]
    }
    
    func indexPath(where predicate: (MessageItem) -> Bool) -> IndexPath? {
        return firstIndexPath(ofDates: dates, viewModels: viewModels, where: predicate)
    }
    
    func refreshConversationHints() {
        queue.async { [weak self] in
            guard let self, self.didLoadEarliestMessage, !self.messageProcessingIsCancelled else {
                return
            }
            let hints = self.conversationHintViewModels(fits: self.layoutSize.width)
            DispatchQueue.syncOnMain {
                guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                    return
                }
                let firstDate = self.dates.first ?? DateFormatter.yyyymmdd.string(from: Date())
                let hintIDs = [MessageItem.encryptionHintMessageId, MessageItem.disappearingMessageHintID]
                let currentHints = self.viewModels[firstDate, default: []].prefix {
                    hintIDs.contains($0.message.messageId)
                }
                if currentHints.count == hints.count,
                   zip(currentHints, hints).allSatisfy({
                       $0.message.messageId == $1.message.messageId
                           && $0.message.content == $1.message.content
                           && $0.message.expireIn == $1.message.expireIn
                   })
                {
                    return
                }
                let anchorIndexPath = tableView.indexPathsForVisibleRows?.sorted().first {
                    guard let message = self.viewModel(for: $0)?.message else {
                        return false
                    }
                    return !hintIDs.contains(message.messageId)
                }
                let anchorID = anchorIndexPath.flatMap { self.viewModel(for: $0)?.message.messageId }
                let anchorOffset = anchorIndexPath.map { tableView.rectForRow(at: $0).minY - tableView.contentOffset.y }
                let focusedMessageID = self.focusIndexPath.flatMap { self.viewModel(for: $0)?.message.messageId }
                self.viewModels[firstDate]?.removeAll { hintIDs.contains($0.message.messageId) }
                self.viewModels[firstDate, default: []].insert(contentsOf: hints, at: 0)
                if self.dates.isEmpty {
                    self.dates.append(firstDate)
                }
                if self.viewModels[firstDate]?.isEmpty == true {
                    self.viewModels[firstDate] = nil
                    self.dates.removeFirst()
                }
                if let focusedMessageID {
                    self.focusIndexPath = self.indexPath(where: { $0.messageId == focusedMessageID }) ?? self.lastIndexPath
                }
                tableView.reloadData()
                if let anchorID, let anchorOffset,
                   let indexPath = self.indexPath(where: { $0.messageId == anchorID })
                {
                    tableView.setContentOffsetYSafely(tableView.rectForRow(at: indexPath).minY - anchorOffset)
                }
                self.selectTableViewRowsWithPreviousSelection()
            }
        }
    }
    
    func postponeMessagePinningUpdate(with messageId: String) {
        pendingPinningUpdateMessageId = messageId
    }
    
    func performPendingMessagePinningUpdate() {
        guard let id = pendingPinningUpdateMessageId else {
            return
        }
        updateMessage(messageId: id)
        pendingPinningUpdateMessageId = nil
    }
    
}

// MARK: - Callback
extension ConversationDataSource {
    
    private func receive(_ event: MessagingEvent) {
        switch event {
        case let .messageInserted(messageID, id, _) where id == conversationId:
            schedule { client in
                try await client.messages.fetchItem(id: messageID)
            } apply: { [weak self] item in
                if let message = item ?? nil {
                    self?.insert(message)
                }
            }
        case let .messageRedecrypted(messageID, id, _) where id == conversationId:
            updateMessage(messageId: messageID)
        case let .messageRecalled(messageID, id, _) where id == conversationId:
            schedule { [weak self] client in
                let quotingIDs = await MainActor.run { [weak self] in
                    guard let self else {
                        return [String]()
                    }
                    return self.dates.flatMap { date in
                        (self.viewModels[date] ?? [])
                            .map(\.message)
                            .filter { $0.quoteMessageId == messageID }
                            .map(\.messageId)
                    }
                }
                let ids = [messageID] + quotingIDs
                return try await client.readChat { db in
                    try ids.compactMap { try db.message(MessageItem.self, id: $0) }
                }
            } apply: { [self] items in
                guard let messages = items, !messages.isEmpty else {
                    return
                }
                DispatchQueue.main.sync {
                    guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                        return
                    }
                    var didUpdate = false
                    for message in messages {
                        guard let indexPath = self.indexPath(where: { $0.messageId == message.messageId }) else {
                            continue
                        }
                        let date = DateFormatter.yyyymmdd.string(fromRFC3339: message.createdAt) ?? ""
                        if let style = self.viewModels[date]?[indexPath.row].style {
                            let viewModel = self.factory.viewModel(withMessage: message, style: style, fits: self.layoutSize.width)
                            self.viewModels[date]?[indexPath.row] = viewModel
                            didUpdate = true
                        }
                    }
                    if didUpdate {
                        tableView.reloadData()
                        self.selectTableViewRowsWithPreviousSelection()
                    }
                }
            }
        case let .messageStatusUpdated(id, status):
            updateMessageStatus(messageId: id, status: status)
        case let .mentionsMarkedRead(ids):
            for id in ids {
                updateMessageMentionStatus(messageId: id, status: .mentionRead)
            }
        case let .messageMediaStatusUpdated(id, conversation, status, _) where conversation == conversationId:
            updateMessageMediaStatus(messageId: id, mediaStatus: status)
            if status == .done {
                updateMessage(messageId: id)
            }
        case let .messagesPinned(id, ids, _) where id == conversationId,
             let .messagesUnpinned(id, ids) where id == conversationId:
            for id in ids where id != pendingPinningUpdateMessageId {
                updateMessage(messageId: id)
            }
        case let .inscriptionSynced(_, messageID?, _):
            updateMessage(messageId: messageID)
        case let .groupParticipantsChanged(id) where id == conversationId:
            refreshExpirationPermission()
        case let .conversationStatusChanged(id, status) where id == conversationId:
            conversation.status = status.rawValue
        default:
            break
        }
    }
    
    func update(conversation: ConversationItem) {
        self.conversation = conversation
        refreshExpirationPermission()
        refreshConversationHints()
    }
    
    private func insert(_ message: MessageItem) {
        if message.category == MessageCategory.systemConversation.rawValue,
           message.actionName == SystemConversationAction.expire.rawValue
        {
            refreshConversationHints()
        }
        guard !loadedMessageIds.contains(message.messageId) else {
            return
        }
        let messageIsSentByMe = message.userId == client.userID
        if !messageIsSentByMe && message.status == MessageStatus.delivered.rawValue {
            DispatchQueue.syncOnMain {
                guard UIApplication.shared.applicationState == .active else {
                    return
                }
                self.markConversationRead(id: message.conversationId)
            }
        }
        if didLoadLatestMessage {
            addMessageAndDisplay(message: message)
        } else if messageIsSentByMe {
            DispatchQueue.main.sync {
                self.scrollToBottomAndReload(initialMessageId: nil, completion: nil)
            }
        } else {
            postNewMessageOutOfBoundsNotification(message: message)
        }
    }
    
    private func updateMessageMediaStatus(messageId: String, mediaStatus: MediaStatus) {
        guard
            let indexPath = indexPath(where: { $0.messageId == messageId })
        else {
            return
        }
        let viewModel = self.viewModel(for: indexPath)
        let cell = tableView?.cellForRow(at: indexPath)
        if let viewModel = viewModel as? AttachmentLoadingViewModel {
            viewModel.mediaStatus = mediaStatus.rawValue
            if let cell = cell as? (PhotoRepresentableMessageCell & AttachmentExpirationHintingMessageCell) {
                cell.updateOperationButtonAndExpiredHintLabel()
            } else if let cell = cell as? AttachmentLoadingMessageCell {
                cell.updateOperationButtonStyle()
            }
        } else {
            viewModel?.message.mediaStatus = mediaStatus.rawValue
        }
        if let cell = cell as? AudioMessageCell {
            cell.updateUnreadStyle()
        }
    }
    
    private func updateMessageStatus(messageId: String, status: MessageStatus) {
        guard let indexPath = indexPath(where: { $0.messageId == messageId }), let viewModel = viewModel(for: indexPath) as? DetailInfoMessageViewModel else {
            return
        }
        viewModel.status = status.rawValue
        if let cell = tableView?.cellForRow(at: indexPath) as? DetailInfoMessageCell {
            cell.updateStatusImageView()
        }
    }
    
    private func updateMessageMentionStatus(messageId: String, status: MessageMentionStatus) {
        guard let indexPath = indexPath(where: { $0.messageId == messageId }) else {
            return
        }
        guard let message = viewModel(for: indexPath)?.message else {
            return
        }
        message.hasMentionRead = status == .mentionRead
    }
    
    private func updateMessage(messageId: String) {
        schedule { client in
            try await client.messages.fetchItem(id: messageId)
        } apply: { [self] item in
            guard let message = item ?? nil,
                  let indexPath = self.indexPath(where: { $0.messageId == messageId }) else {
                return
            }
            
            if message.status == MessageStatus.delivered.rawValue && message.userId != self.client.userID {
                DispatchQueue.syncOnMain {
                    guard UIApplication.shared.applicationState == .active else {
                        return
                    }
                    self.markConversationRead(id: message.conversationId)
                }
            }
            
            DispatchQueue.main.sync {
                guard let tableView = self.tableView, !self.messageProcessingIsCancelled else {
                    return
                }
                let date = DateFormatter.yyyymmdd.string(fromRFC3339: message.createdAt) ?? ""
                if let style = self.viewModels[date]?[indexPath.row].style {
                    let viewModel = self.factory.viewModel(withMessage: message, style: style, fits: self.layoutSize.width)
                    self.viewModels[date]?[indexPath.row] = viewModel
                    tableView.reloadData()
                    self.selectTableViewRowsWithPreviousSelection()
                }
            }
        }
    }
    
}

// MARK: - MessageViewModelFactoryDelegate
extension ConversationDataSource: MessageViewModelFactoryDelegate {
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, showUsernameForMessageIfNeeded message: MessageItem) -> Bool {
        message.userId != client.userID && (category == .group || conversation.ownerId != message.userId)
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, isMessageForwardedByBot message: MessageItem) -> Bool {
        isMessageForwardedByBot(message)
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, updateViewModelForPresentation viewModel: MessageViewModel) {
        if let viewModel = viewModel as? TextMessageViewModel, let keyword = highlight?.keyword {
            viewModel.highlight(keyword: keyword)
        } else if let viewModel = viewModel as? PhotoMessageViewModel, let keyword = highlight?.keyword {
            viewModel.highlight(keyword: keyword)
        }
    }
    
    func messageViewModelFactoryCanEditExpiration(_ factory: MessageViewModelFactory) -> Bool {
        canEditExpiration
    }
    
}

// MARK: - Private works
extension ConversationDataSource {
    
    // Serialize reads and enqueue the results in the same order as the engine events.
    // Release the database snapshot before doing layout or waiting for UIKit.
    private func schedule<T>(
        _ read: @escaping (MixinClient) async throws -> T,
        apply: @escaping (T?) -> Void,
    ) {
        pendingRead = Task { [weak self, pendingRead, client] in
            await pendingRead?.value
            guard !Task.isCancelled else {
                return
            }
            let result: T?
            do {
                result = try await read(client)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "Conversation", message: "\(error)")
                }
                result = nil
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.messageProcessingIsCancelled else {
                    return
                }
                apply(result)
            }
            self?.queue.async(execute: work)
        }
    }
    
    private func refreshExpirationPermission() {
        guard category == .group else {
            return
        }
        let id = conversationId
        schedule { client in
            try await client.participants.isAdmin(conversationID: id, userID: client.userID)
        } apply: { [weak self] result in
            guard let self, let canEdit = result else {
                return
            }
            DispatchQueue.syncOnMain {
                guard !self.messageProcessingIsCancelled, self.canEditExpiration != canEdit else {
                    return
                }
                self.canEditExpiration = canEdit
                var indexPaths: [IndexPath] = []
                for (section, date) in self.dates.enumerated() {
                    for (row, viewModel) in self.viewModels[date, default: []].enumerated() {
                        guard let viewModel = viewModel as? ExpirationDurationMessageViewModel else {
                            continue
                        }
                        viewModel.update(canEditExpiration: canEdit)
                        indexPaths.append(IndexPath(row: row, section: section))
                    }
                }
                if !indexPaths.isEmpty {
                    self.tableView?.reloadRows(at: indexPaths, with: .none)
                    self.selectTableViewRowsWithPreviousSelection()
                }
            }
        }
    }
    
    private func conversationHintViewModels(fits width: CGFloat) -> [MessageViewModel] {
        var hints: [MessageViewModel] = []
        if category == .group || !(ownerUser?.isBot ?? conversation.ownerIsBot) {
            let message = MessageItem.encryptionHintMessage(conversationId: conversationId)
            hints.append(EncryptionHintViewModel(message: message, fonts: factory.messageFonts.current))
        }
        if conversation.isExpirationResolved {
            let message = MessageItem.disappearingMessageHint(
                conversationID: conversationId,
                expireIn: conversation.expireIn,
            )
            hints.append(ExpirationDurationMessageViewModel(
                userID: client.userID,
                message: message,
                fonts: factory.messageFonts.current,
                kind: .conversationHint(isGroup: category == .group),
                canEditExpiration: canEditExpiration,
            ))
        }
        for hint in hints {
            hint.layout(width: width, style: .bottomSeparator)
        }
        return hints
    }
    
    private func firstIndexPath(ofDates dates: [String], viewModels: [String: [MessageViewModel]], where predicate: (MessageItem) -> Bool) -> IndexPath? {
        for (section, date) in dates.enumerated() {
            let viewModels = viewModels[date]!
            for (row, viewModel) in viewModels.enumerated() {
                if predicate(viewModel.message) {
                    return IndexPath(row: row, section: section)
                }
            }
        }
        return nil
    }
    
    private func indexPaths(passing test: (MessageItem) -> Bool) -> [IndexPath] {
        var indexPaths = [IndexPath]()
        for (section, date) in dates.enumerated() {
            let viewModels = self.viewModels[date]!
            for (row, viewModel) in viewModels.enumerated() {
                if test(viewModel.message) {
                    let indexPath = IndexPath(row: row, section: section)
                    indexPaths.append(indexPath)
                }
            }
        }
        return indexPaths
    }
    
    private func selectTableViewRowsWithPreviousSelection() {
        guard let tableView = tableView else {
            return
        }
        for indexPath in indexPaths(passing: { selectedViewModels[$0.messageId] != nil }) {
            tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
        }
    }
    
    private func isMessageForwardedByBot(_ message: MessageItem) -> Bool {
        if let ownerUser = ownerUser {
            return ownerUser.isBot
                && message.userId != client.userID
                && message.userId != ownerUser.userId
        } else {
            return false
        }
    }
    
    private func addMessageAndDisplay(message: MessageItem) {
        let messageIsSentByMe = message.userId == client.userID
        let date = DateFormatter.yyyymmdd.string(fromRFC3339: message.createdAt) ?? ""
        let shouldRemoveAllHighlights = messageIsSentByMe && highlight != nil
        if shouldRemoveAllHighlights {
            highlight = nil
        }
        let style = factory.style(forIndex: 0, messages: [message])
        let viewModel = factory.viewModel(withMessage: message, style: style, fits: layoutSize.width)
        DispatchQueue.main.sync {
            guard let tableView = self.tableView, tableView.dataSource != nil, !self.messageProcessingIsCancelled else {
                return
            }
            // A reload may have replaced the displayed messages while the new cell was being laid out.
            var sectionViewModels = self.viewModels[date] ?? []
            guard !sectionViewModels.contains(where: { $0.message.messageId == message.messageId }) else {
                return
            }
            guard self.didLoadLatestMessage else {
                if messageIsSentByMe {
                    self.scrollToBottomAndReload(initialMessageId: nil, completion: nil)
                } else {
                    self.postNewMessageOutOfBoundsNotification(message: message)
                }
                return
            }
            let lastIndexPathBeforeInsertion = self.lastIndexPath
            let existingSection = self.dates.firstIndex(of: date)
            let section = existingSection ?? self.dates.firstIndex(where: { $0 > date }) ?? self.dates.count
            let row = sectionViewModels.firstIndex(where: { $0.message.createdAt > message.createdAt }) ?? sectionViewModels.count
            let isLastCell = row == sectionViewModels.count && (existingSection != nil || section == self.dates.count)
            sectionViewModels.insert(viewModel, at: row)
            for index in max(0, row - 1)...min(row + 1, sectionViewModels.count - 1) {
                let model = sectionViewModels[index]
                let style = self.factory.style(forIndex: index, viewModels: sectionViewModels)
                if model.style != style {
                    model.style = style
                    if index != row {
                        let previousIndexPath = IndexPath(row: index < row ? index : index - 1, section: section)
                        (tableView.cellForRow(at: previousIndexPath) as? MessageCell)?.render(viewModel: model)
                    }
                }
            }
            tableView.indexPathsForSelectedRows?.forEach({ (indexPath) in
                tableView.deselectRow(at: indexPath, animated: false)
            })
            if shouldRemoveAllHighlights {
                self.viewModels.values.flatMap({ $0 }).forEach {
                    ($0 as? TextMessageViewModel)?.removeHighlights()
                }
                if let visibleIndexPaths = tableView.indexPathsForVisibleRows {
                    tableView.reloadRows(at: visibleIndexPaths, with: .none)
                }
            }
            let lastMessageIsVisibleBeforeInsertion: Bool
            if let lastIndexPathBeforeInsertion = lastIndexPathBeforeInsertion, let visibleIndexPaths = tableView.indexPathsForVisibleRows, visibleIndexPaths.contains(lastIndexPathBeforeInsertion) {
                lastMessageIsVisibleBeforeInsertion = true
            } else {
                lastMessageIsVisibleBeforeInsertion = false
            }
            UIView.setAnimationsEnabled(false)
            tableView.beginUpdates()
            let indexPath = IndexPath(row: row, section: section)
            self.viewModels[date] = sectionViewModels
            self.loadedMessageIds.insert(message.messageId)
            if existingSection == nil {
                self.dates.insert(date, at: section)
                tableView.insertSections(IndexSet(integer: section), with: .none)
            } else {
                tableView.insertRows(at: [indexPath], with: .none)
            }
            tableView.endUpdates()
            if tableView.tableFooterView != nil && messageIsSentByMe {
                tableView.tableFooterView = nil
            }
            UIView.setAnimationsEnabled(true)
            let shouldScrollToNewMessage = !tableView.isTracking
                && !tableView.isDecelerating
                && isLastCell
                && (lastMessageIsVisibleBeforeInsertion || messageIsSentByMe)
                && !(message.category == MessageCategory.messagePin.rawValue && messageIsSentByMe)
            if shouldScrollToNewMessage {
                if tableView.tableFooterView == nil {
                    tableView.scrollToRow(at: indexPath, at: .bottom, animated: true)
                } else {
                    tableView.scrollToBottom(animated: false)
                }
            } else {
                postNewMessageOutOfBoundsNotification(message: message)
            }
            selectTableViewRowsWithPreviousSelection()
        }
    }
    
    func postNewMessageOutOfBoundsNotification(message: MessageItem) {
        var userInfo: [String: Any] = [UserInfoKey.unreadMessageCount: 1]
        if message.category != MessageCategory.messagePin.rawValue, message.mentions?[client.identityNumber] != nil {
            userInfo[UserInfoKey.mentionedMessageIds] = [message.messageId]
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.newMessageOutOfVisibleBoundsNotification,
                                            object: self,
                                            userInfo: userInfo)
        }
    }
    
}

// MARK: - Embedded class
extension ConversationDataSource {
    
    enum Category {
        case group
        case contact
    }
    
    struct Highlight {
        let keyword: String
        let messageId: String
    }
    
}

extension MessageItem {
    
    static let encryptionHintMessageId = "encryption_hint"
    static let disappearingMessageHintID = "disappearing_message_hint"
    
    static func encryptionHintMessage(conversationId: String) -> MessageItem {
        let message = MessageItem(messageId: encryptionHintMessageId,
                                  conversationId: conversationId,
                                  userId: "",
                                  category: MessageCategory.extEncryption.rawValue,
                                  content: R.string.localizable.message_e2ee(),
                                  status: MessageStatus.read.rawValue,
                                  createdAt: "")
        return message
    }
    
    static func disappearingMessageHint(conversationID: String, expireIn: Int64) -> MessageItem {
        let message = MessageItem(
            messageId: disappearingMessageHintID,
            conversationId: conversationID,
            userId: "",
            category: MessageCategory.extEncryption.rawValue,
            content: "",
            status: MessageStatus.read.rawValue,
            createdAt: "",
        )
        message.expireIn = expireIn
        return message
    }
    
}
