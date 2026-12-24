import UIKit
import MixinFoundation
import MixinClient

final class OutputsViewController: UITableViewController {
    
    private let session: SignedInSession
    private let kernelAssetID: String?
    private let pageCount = 50
    
    private var outputs: [Output] = []
    private var isLoading = false
    private var didLoadEarliestOutput = false
    
    init(session: SignedInSession, kernelAssetID: String?) {
        self.session = session
        self.kernelAssetID = kernelAssetID
        super.init(style: .plain)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Outputs"
        navigationItem.rightBarButtonItem = .button(
            title: "Force Sync",
            target: self,
            action: #selector(resync(_:))
        )
        tableView.backgroundColor = .background
        tableView.register(R.nib.outputCell)
        loadMoreOutputsIfNeeded()
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.output, for: indexPath)!
        let output = outputs[indexPath.row]
        cell.load(output: output, showAssetID: kernelAssetID == nil)
        return cell
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        outputs.count
    }
    
    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard outputs.count - indexPath.row < 5 else {
            return
        }
        loadMoreOutputsIfNeeded()
    }
    
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let output = outputs[indexPath.row]
        let copyAction = UIContextualAction(style: .normal, title: R.string.localizable.copy(), handler: { _, _, completion in
            let json: String?
            if let data = try? JSONEncoder.default.encode(output) {
                json = String(data: data, encoding: .utf8)
            } else {
                json = nil
            }
            if let json {
                UIPasteboard.general.string = json
                showAutoHiddenHud(style: .notification, text: R.string.localizable.done())
            } else {
                showAutoHiddenHud(style: .error, text: "Unable to encode")
            }
            completion(true)
        })
        copyAction.backgroundColor = .theme
        return UISwipeActionsConfiguration(actions: [copyAction])
    }
    
    private func loadMoreOutputsIfNeeded() {
        guard !isLoading && !didLoadEarliestOutput else {
            return
        }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let page = try await session.client.outputs(
                    asset: kernelAssetID,
                    before: outputs.last?.id,
                    limit: pageCount,
                )
                outputs += page
                tableView.reloadData()
                didLoadEarliestOutput = page.count < pageCount
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    @objc private func resync(_ sender: Any) {
        guard !isLoading else {
            return
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        isLoading = true
        Task { [weak self, kernelAssetID, tasks = session.managedTasks] in
            do {
                let task = ResyncOutputsTask(kernelAssetID: kernelAssetID)
                try await tasks.run(task)
                guard let self else {
                    hud.hide()
                    return
                }
                isLoading = false
                hud.set(style: .notification, text: R.string.localizable.done())
                if kernelAssetID == nil {
                    navigationController?.popViewController(animated: true)
                } else {
                    outputs = []
                    didLoadEarliestOutput = false
                    tableView.reloadData()
                    loadMoreOutputsIfNeeded()
                }
            } catch {
                self?.isLoading = false
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
}
