import UIKit
import MixinFoundation
import MixinClient

final class MessageExpirationDurationViewController: SettingsTableViewController {
    
    private let rows = Option.allCases.map { option in
        SettingsRow(title: option.title, accessory: .none)
    }
    
    private let conversation: ConversationItem
    private let client: MixinClient
    private var canEdit: Bool
    
    private lazy var section = SettingsRadioSection(rows: rows)
    private lazy var dataSource = SettingsDataSource(sections: [section])
    
    private var currentExpireIn: Int64
    
    init(client: MixinClient, conversation: ConversationItem) {
        self.client = client
        self.conversation = conversation
        self.currentExpireIn = conversation.expireIn
        self.canEdit = !conversation.isGroup()
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.disappearing_message()
        tableView.allowsSelection = canEdit && conversation.isExpirationResolved
        tableView.tableHeaderView = R.nib.expiredMessageTableHeaderView(withOwner: nil)
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        reloadExpirationOptions()
        
        let id = conversation.conversationId
        Task {
            do {
                if conversation.isGroup() {
                    canEdit = try await client.participants.isAdmin(conversationID: id, userID: client.userID)
                    reloadExpirationOptions()
                }
                guard conversation.status != ConversationStatus.success.rawValue, !conversation.isExpirationResolved else {
                    return
                }
                let remote: Result<ConversationResponse, Error>
                do {
                    remote = .success(try await client.http.conversations(id: id))
                } catch {
                    remote = .failure(error)
                }
                let local = try await client.conversations.fetch(id: id)
                if let local, local.status == ConversationStatus.success.rawValue {
                    conversation.expireIn = local.expireIn ?? 0
                    conversation.status = local.status
                } else if !conversation.isExpirationResolved {
                    do {
                        conversation.expireIn = try remote.get().expireIn
                    } catch HTTPClient.HTTPClientError.response(.notFound) {
                        conversation.expireIn = ConversationItem.defaultExpirationDuration
                        conversation.status = ConversationStatus.start.rawValue
                    }
                }
                conversation.isExpirationResolved = true
                reloadExpirationOptions()
                await client.didResolveExpiration(conversationID: id, expireIn: conversation.expireIn)
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let headerView = tableView.tableHeaderView, tableView.bounds.width > 0 else {
            return
        }
        let sizeToFit = CGSize(width: tableView.bounds.width, height: UIView.layoutFittingExpandedSize.height)
        let headerSize = headerView.sizeThatFits(sizeToFit)
        guard headerView.frame.size != headerSize else {
            return
        }
        headerView.frame.size = headerSize
        tableView.tableHeaderView = headerView
    }
    
}

extension MessageExpirationDurationViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        let isEnabled = canEdit && conversation.isExpirationResolved
        cell.isUserInteractionEnabled = isEnabled
        cell.contentView.alpha = isEnabled ? 1 : 0.5
        if isEnabled {
            cell.accessibilityTraits.remove(.notEnabled)
        } else {
            cell.accessibilityTraits.insert(.notEnabled)
        }
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard canEdit, conversation.isExpirationResolved else {
            return
        }
        let option = Option.allCases[indexPath.row]
        if let expireIn = option.expireIn {
            update(expireIn: expireIn)
        } else {
            let picker = CustomMessageExpirationDurationPickerViewController(
                expireIn: currentExpireIn,
                onPick: update(expireIn:),
            )
            present(picker, animated: true)
        }
    }
    
}

extension MessageExpirationDurationViewController {
    
    enum Option: CaseIterable {
        
        case off
        case oneDay
        case oneWeek
        case oneMonth
        case custom
        
        var expireIn: Int64? {
            switch self {
            case .off:
                0
            case .oneDay:
                Int64(TimeInterval.day)
            case .oneWeek:
                Int64(TimeInterval.week)
            case .oneMonth:
                Int64(TimeInterval.month)
            case .custom:
                nil
            }
        }
        
        var title: String {
            if let expireIn {
                ExpiredMessageDurationFormatter.string(from: expireIn)
            } else {
                R.string.localizable.custom_time()
            }
        }
        
        init(expireIn: Int64) {
            self = Self.allCases.first(where: { $0.expireIn == expireIn }) ?? .custom
        }
        
    }
    
    private func reloadExpirationOptions() {
        tableView.allowsSelection = canEdit && conversation.isExpirationResolved
        if conversation.isExpirationResolved {
            currentExpireIn = conversation.expireIn
            setAccessory(.checkmark, forRowWith: currentExpireIn)
        }
        tableView.reloadData()
    }
    
    private func setAccessory(_ accessory: SettingsRow.Accessory, forRowWith expireIn: Int64) {
        let option = Option(expireIn: expireIn)
        guard let index = Option.allCases.firstIndex(of: option) else {
            assertionFailure("No way an option not included in allCases")
            return
        }
        switch option {
        case .custom:
            rows[index].subtitle = .text(ExpiredMessageDurationFormatter.string(from: expireIn))
        default:
            if let index = Option.allCases.firstIndex(of: .custom) {
                rows[index].subtitle = nil
            }
        }
        section.setAccessory(accessory, forRowAt: index)
    }
    
    private func update(expireIn: Int64) {
        guard canEdit, conversation.isExpirationResolved, expireIn != currentExpireIn else {
            return
        }
        tableView.isUserInteractionEnabled = false
        setAccessory(.busy, forRowWith: expireIn)
        let conversationID = conversation.conversationId
        Task {
            defer {
                setAccessory(.checkmark, forRowWith: currentExpireIn)
                tableView.isUserInteractionEnabled = true
            }
            do {
                if !conversation.isGroup() {
                    let local = try await client.conversations.fetch(id: conversationID)
                    if local?.status != ConversationStatus.success.rawValue {
                        let request = CreateConversationRequest(
                            conversationID: conversationID,
                            name: nil,
                            category: ConversationCategory.contact.rawValue,
                            participants: [ParticipantRequest(userID: conversation.ownerId, role: "")],
                            randomID: nil,
                        )
                        let response = try await client.http.conversations(request)
                        try await client.withMessaging { try await $0.saveConversation(response) }
                        conversation.status = ConversationStatus.success.rawValue
                        conversation.expireIn = response.expireIn
                        currentExpireIn = response.expireIn
                    }
                }
                try await client.http.updateExpiration(conversationID: conversationID, duration: expireIn)
                try Task.checkCancellation()
                try await client.withMessaging {
                    try await $0.updateExpiration(conversationID: conversationID, expireIn: expireIn)
                }
                conversation.expireIn = expireIn
                currentExpireIn = expireIn
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
}
