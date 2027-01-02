import UIKit
import MixinClient

class ConversationCircleEditorViewController: UITableViewController {
    
    private let footerReuseId = "footer"
    
    private lazy var editNameController = AlertEditorController(presentingViewController: self)
    private lazy var hintFooterView: UIView = {
        let view = R.nib.circlesTableFooterView(withOwner: nil)!
        view.label.text = R.string.localizable.circle_info()
        view.buttonTopConstraint.constant = -80
        view.showsHintLabel = true
        view.button.snp.makeConstraints { (make) in
            make.centerX.equalToSuperview()
            make.top.equalTo(view.contentView.snp.bottom)
        }
        view.button.setTitle(R.string.localizable.add_circle(), for: .normal)
        view.button.addTarget(self, action: #selector(addCircle(_:)), for: .touchUpInside)
        return view
    }()
    
    private let client: MixinClient
    private let conversationID: String
    private let ownerID: String?
    
    private var subordinateCircles: [UserStore.Circles.Summary]
    private var otherCircles: [UserStore.Circles.Summary] = []
    private var loadTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    
    init(
        client: MixinClient,
        name: String,
        conversationID: String,
        ownerID: String?,
        subordinateCircles: [UserStore.Circles.Summary],
    ) {
        self.client = client
        self.conversationID = conversationID
        self.ownerID = ownerID
        self.subordinateCircles = subordinateCircles
        super.init(style: .grouped)
        title = R.string.localizable.circle_title(name)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        loadTask?.cancel()
        eventsTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_title_add(),
            target: self,
            action: #selector(addCircle(_:))
        )
        let tableHeaderView = UIView()
        tableHeaderView.backgroundColor = .background
        tableHeaderView.frame.size.height = 15
        tableView.backgroundColor = .background
        tableView.tableHeaderView = tableHeaderView
        tableView.tableFooterView = UIView()
        tableView.rowHeight = 80
        tableView.separatorStyle = .none
        tableView.register(R.nib.circleCell)
        tableView.register(ConversationCircleEditorFooterView.self,
                           forHeaderFooterViewReuseIdentifier: footerReuseId)
        eventsTask = Task { [weak self, events = client.eventsSync()] in
            for await event in events {
                switch event {
                case .circleUpdated, .circleDeleted, .circleConversationsChanged:
                    self?.reloadData()
                default:
                    break
                }
            }
        }
        reloadData()
    }
    
    private func reloadData() {
        loadTask?.cancel()
        loadTask = Task { [weak self, client, conversationID, ownerID] in
            do {
                let circles = try await client.circles.summaries(conversationID: conversationID, userID: ownerID)
                guard let self, !Task.isCancelled else {
                    return
                }
                subordinateCircles = circles.filter(\.containsConversation)
                otherCircles = circles.filter { !$0.containsConversation }
                tableView.tableFooterView = nil
                tableView.reloadData()
                tableView.layoutIfNeeded()
                if circles.isEmpty {
                    hintFooterView.frame.size.height = 300
                    tableView.tableFooterView = hintFooterView
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    @objc func addCircle(_ sender: Any) {
        let addCircle = R.string.localizable.add_circle()
        let add = R.string.localizable.add()
        editNameController.present(title: addCircle, actionTitle: add) { (alert) in
            guard let name = alert.textFields?.first?.text else {
                return
            }
            self.performAddCircle(name: name)
        }
    }
    
    private func performAddCircle(name: String) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let response = try await client.http.createCircle(name: name)
                try Task.checkCancellation()
                let circle = Circle(circleID: response.circleID, name: response.name, createdAt: response.createdAt)
                try await client.circles.save(circle)
                await updateMembership(circleID: circle.circleID, adding: true, hud: hud)
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
    }
    
    private func updateMembership(circleID: String, adding: Bool, hud: Hud) async {
        do {
            let memberships = try await client.http.updateCircleMembership(
                circleID: circleID,
                conversationID: conversationID,
                userID: ownerID,
                adding: adding,
            )
            try Task.checkCancellation()
            if adding {
                try await client.circles.saveMemberships(
                    memberships.map { ($0.circleID, $0.conversationID, $0.userID, $0.createdAt) },
                )
            } else {
                try await client.circles.removeMembership(
                    circleID: circleID,
                    conversationID: conversationID,
                    userID: ownerID,
                )
            }
            reloadData()
            hud.set(style: .notification, text: R.string.localizable.saved())
        } catch {
            hud.set(style: .error, text: error.localizedDescription)
        }
        hud.scheduleAutoHidden()
    }
    
}

extension ConversationCircleEditorViewController {
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 {
            return subordinateCircles.count
        } else {
            return otherCircles.count
        }
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.circle, for: indexPath)!
        let circle: UserStore.Circles.Summary
        if indexPath.section == 0 {
            circle = subordinateCircles[indexPath.row]
            cell.circleEditingStyle = .delete
        } else {
            circle = otherCircles[indexPath.row]
            cell.circleEditingStyle = .insert
        }
        cell.setImagePatternColor(id: circle.circleID)
        cell.titleLabel.text = circle.name
        cell.subtitleLabel.text = R.string.localizable.circle_subtitle_count(circle.conversationCount)
        cell.delegate = self
        cell.rightView.isHidden = true
        return cell
    }
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        2
    }
    
}

extension ConversationCircleEditorViewController {
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        .leastNormalMagnitude
    }
    
    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        if section == 0 && !subordinateCircles.isEmpty && !otherCircles.isEmpty {
            return 40
        } else {
            return .leastNormalMagnitude
        }
    }
    
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        nil
    }
    
    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        if section == 0 && !subordinateCircles.isEmpty && !otherCircles.isEmpty {
            let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: footerReuseId) as! ConversationCircleEditorFooterView
            return view
        } else {
            return nil
        }
    }
    
}

extension ConversationCircleEditorViewController: CircleCellDelegate {
    
    func circleCellDidSelectEditingButton(_ cell: CircleCell) {
        guard let indexPath = tableView.indexPath(for: cell) else {
            return
        }
        let adding = indexPath.section != 0
        let circle = adding ? otherCircles[indexPath.row] : subordinateCircles[indexPath.row]
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            await updateMembership(circleID: circle.circleID, adding: adding, hud: hud)
        }
    }
    
}
