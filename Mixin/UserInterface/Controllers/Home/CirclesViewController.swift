import UIKit
import MixinClient

final class CirclesViewController: UIViewController {
    
    private weak var tableView: UITableView!
    
    private lazy var tableFooterView: CirclesTableFooterView = {
        let view = R.nib.circlesTableFooterView(withOwner: nil)!
        view.label.text = R.string.localizable.circle_info()
        view.button.snp.makeConstraints { (make) in
            make.top.equalTo(view.contentView.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        return view
    }()
    private lazy var editNameController = AlertEditorController(presentingViewController: self)
    
    private let session: SignedInSession
    
    var onChange: (() -> Void)?
    
    private var unreadCount = 0
    private var userCircles: [UserStore.CircleListItem] = []
    private var currentCircleIndexPath: IndexPath?
    private var loadTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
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
        
        title = R.string.localizable.circles()
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(addCircle(_:))
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(done(_:))
        )
        
        view.backgroundColor = R.color.background()
        let tableView = UITableView(frame: view.bounds)
        tableView.backgroundColor = R.color.background()
        view.addSubview(tableView)
        tableView.snp.makeEdgesEqualToSuperview()
        self.tableView = tableView
        
        tableView.register(R.nib.circleCell)
        tableView.rowHeight = 70
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        eventsTask = Task { [weak self, client = session.client] in
            for await event in await client.events() {
                switch event {
                case .circleUpdated, .circleDeleted, .circleConversationsChanged:
                    self?.reloadCircles()
                default:
                    break
                }
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadCircles()
    }
    
    @objc private func addCircle(_ sender: Any) {
        let addCircle = R.string.localizable.add_circle()
        let add = R.string.localizable.add()
        editNameController.present(title: addCircle, actionTitle: add) { (alert) in
            guard let name = alert.textFields?.first?.text else {
                return
            }
            self.saveCircle(id: nil, name: name)
        }
    }
    
    @objc private func done(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
    private func reloadCircles() {
        loadTask?.cancel()
        loadTask = Task { [weak self, client = session.client] in
            do {
                let (circles, count) = try await client.circles.fetchList()
                guard let self, !Task.isCancelled else {
                    return
                }
                unreadCount = count
                userCircles = circles
                if let id = client.userDefaults.user[.circleID], let row = circles.firstIndex(where: { $0.circleID == id }) {
                    currentCircleIndexPath = IndexPath(row: row, section: Section.user.rawValue)
                } else {
                    currentCircleIndexPath = IndexPath(row: 0, section: Section.embedded.rawValue)
                }
                tableView.reloadData()
                tableFooterView.showsHintLabel = circles.isEmpty
                tableView.tableFooterView = tableFooterView
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}

extension CirclesViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let section = Section(rawValue: section)!
        switch section {
        case .embedded:
            return 1
        case .user:
            return userCircles.count
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.circle, for: indexPath)!
        let section = Section(rawValue: indexPath.section)!
        switch section {
        case .embedded:
            cell.titleLabel.text = R.string.localizable.mixin()
            cell.subtitleLabel.text = R.string.localizable.all_conversations()
            cell.unreadCount = unreadCount
            cell.setImagePatternColor(id: nil)
        case .user:
            let circle = userCircles[indexPath.row]
            cell.titleLabel.text = circle.name
            cell.subtitleLabel.text = R.string.localizable.circle_subtitle_count(circle.conversationCount)
            cell.unreadCount = circle.unreadCount
            cell.setImagePatternColor(id: circle.circleID)
        }
        cell.isCurrent = indexPath == currentCircleIndexPath
        return cell
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
}

extension CirclesViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == Section.user.rawValue
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        UISwipeActionsConfiguration(actions: [deleteAction(forRowAt: indexPath), editAction(forRowAt: indexPath)])
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switchToCircle(at: indexPath)
        presentingViewController?.dismiss(animated: true)
    }
    
}

extension CirclesViewController {
    
    private enum Section: Int, CaseIterable {
        case embedded = 0
        case user
    }
    
    private func tableViewCommitEditAction(action: UIContextualAction, indexPath: IndexPath) {
        let circle = userCircles[indexPath.row]
        let editName = R.string.localizable.edit_circle_name()
        let change = R.string.localizable.change()
        let editConversation = R.string.localizable.edit_conversations()
        let cancel = R.string.localizable.cancel()
        
        let sheet = UIAlertController(title: circle.name, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: editName, style: .default, handler: { (_) in
            self.editNameController.present(title: editName, actionTitle: change, currentText: circle.name) { (alert) in
                guard let name = alert.textFields?.first?.text else {
                    return
                }
                self.saveCircle(id: circle.circleID, name: name)
            }
        }))
        sheet.addAction(UIAlertAction(title: editConversation, style: .default, handler: { (_) in
            self.presentEditor(circleID: circle.circleID, name: circle.name)
        }))
        sheet.addAction(UIAlertAction(title: cancel, style: .cancel, handler: nil))
        
        present(sheet, animated: true, completion: nil)
    }
    
    private func tableViewCommitDeleteAction(action: UIContextualAction, indexPath: IndexPath) {
        let circle = userCircles[indexPath.row]
        let delete = R.string.localizable.delete_circle()
        let cancel = R.string.localizable.cancel()
        let sheet = UIAlertController(title: circle.name, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: delete, style: .destructive, handler: { (_) in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task { [client = self.session.client] in
                do {
                    try await client.http.deleteCircle(id: circle.circleID)
                    try Task.checkCancellation()
                    try await client.circles.delete(id: circle.circleID)
                    self.switchToCircle(at: IndexPath(row: 0, section: Section.embedded.rawValue))
                    self.reloadCircles()
                    hud.set(style: .notification, text: R.string.localizable.deleted())
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                }
                hud.scheduleAutoHidden()
            }
        }))
        sheet.addAction(UIAlertAction(title: cancel, style: .cancel, handler: nil))
        present(sheet, animated: true, completion: nil)
    }
    
    private func saveCircle(id: String?, name: String) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task { [client = session.client] in
            do {
                let response: CircleResponse
                if let id {
                    response = try await client.http.renameCircle(id: id, name: name)
                } else {
                    response = try await client.http.createCircle(name: name)
                }
                try Task.checkCancellation()
                let circle = Circle(circleID: response.circleID, name: response.name, createdAt: response.createdAt)
                try await client.circles.save(circle)
                reloadCircles()
                if id == nil {
                    hud.set(style: .notification, text: R.string.localizable.added())
                    presentEditor(circleID: circle.circleID, name: circle.name)
                } else {
                    if circle.circleID == client.userDefaults.user[.circleID] {
                        client.userDefaults.user[.circleName] = circle.name
                        onChange?()
                    }
                    hud.set(style: .notification, text: R.string.localizable.saved())
                }
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
    private func presentEditor(circleID: String, name: String) {
        let editor = CircleEditorViewController.instance(
            session: session,
            name: name,
            circleID: circleID,
        ) { [weak self] in
            self?.reloadCircles()
            self?.onChange?()
        }
        present(editor, animated: true)
    }
    
    private func switchToCircle(at indexPath: IndexPath) {
        let section = Section(rawValue: indexPath.section)!
        switch section {
        case .embedded:
            session.client.userDefaults.user[.circleID] = nil
            session.client.userDefaults.user[.circleName] = nil
        case .user:
            let circle = userCircles[indexPath.row]
            session.client.userDefaults.user[.circleID] = circle.circleID
            session.client.userDefaults.user[.circleName] = circle.name
        }
        onChange?()
        setRow(at: indexPath, isCurrent: true)
    }
    
    private func setRow(at indexPath: IndexPath, isCurrent: Bool) {
        if let indexPath = currentCircleIndexPath, let cell = tableView.cellForRow(at: indexPath) as? CircleCell {
            cell.isCurrent = false
        }
        if let cell = tableView.cellForRow(at: indexPath) as? CircleCell {
            cell.isCurrent = true
        }
        currentCircleIndexPath = indexPath
    }
    
    private func deleteAction(forRowAt indexPath: IndexPath) -> UIContextualAction {
        UIContextualAction(style: .destructive, title: R.string.localizable.delete()) { [weak self] (action, _, completionHandler: (Bool) -> Void) in
            self?.tableViewCommitDeleteAction(action: action, indexPath: indexPath)
            completionHandler(true)
        }
    }
    
    private func editAction(forRowAt indexPath: IndexPath) -> UIContextualAction {
        let action = UIContextualAction(style: .normal, title: R.string.localizable.edit()) { [weak self] (action, _, completionHandler: (Bool) -> Void) in
            self?.tableViewCommitEditAction(action: action, indexPath: indexPath)
            completionHandler(true)
        }
        action.backgroundColor = .theme
        return action
    }
    
}
