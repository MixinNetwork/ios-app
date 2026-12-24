import UIKit
import GRDB
import MixinClient

final class DatabaseDiagnosticViewController: UIViewController {
    
    private let session: SignedInSession
    
    enum Database: Int {
        case signal
        case user
        case task
        case web3
        case perps
    }
    
    @IBOutlet weak var databaseSwitcher: UISegmentedControl!
    @IBOutlet weak var deleteButton: UIButton!
    @IBOutlet weak var runButton: UIButton!
    @IBOutlet weak var pasteButton: UIButton!
    @IBOutlet weak var inputTextView: UITextView!
    @IBOutlet weak var outputTextView: UITextView!
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.database_access()
        databaseSwitcher.selectedSegmentIndex = 1
        changeDatabase(self)
    }
    
    @IBAction func changeDatabase(_ sender: Any) {
        let db = Database(rawValue: databaseSwitcher.selectedSegmentIndex)!
        inputTextView.text = switch db {
        case .signal:
            "SELECT * FROM identities LIMIT 10"
        case .user:
            "SELECT * FROM users LIMIT 10"
        case .task:
            "SELECT * FROM messages_blaze LIMIT 10"
        case .web3:
            "SELECT * FROM tokens LIMIT 5"
        case .perps:
            "SELECT * FROM positions LIMIT 5"
        }
        deleteButton.isHidden = db != .perps
    }
    
    @IBAction func deleteDatabase(_ sender: Any) {
        guard Database(rawValue: databaseSwitcher.selectedSegmentIndex)! == .perps else {
            return
        }
        outputTextView.text = ""
        let perpsStore = session.perpsStore
        deleteButton.isEnabled = false
        runButton.isEnabled = false
        Task { @MainActor [weak self] in
            defer {
                self?.deleteButton.isEnabled = true
                self?.runButton.isEnabled = true
            }
            do {
                try await perpsStore.reset()
                self?.outputTextView.text = "perps.db reset succeeded"
            } catch {
                self?.outputTextView.text = "\(error)"
            }
        }
    }
    
    @IBAction func run(_ sender: Any) {
        view.window?.endEditing(true)
        runButton.isEnabled = false
        runButton.setTitle("Executing", for: .normal)
        pasteButton.isEnabled = false
        let sql = inputTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedDatabase = Database(rawValue: databaseSwitcher.selectedSegmentIndex)!
        
        @Sendable
        func execute(_ db: GRDB.Database) throws -> String {
            let startTime = CACurrentMediaTime()
            var rows: [String] = []
            let cursor = try Row.fetchCursor(db, sql: sql)
            while let row = try cursor.next() {
                rows.append(row.description)
            }
            let endTime = CACurrentMediaTime()
            return "\(rows.count) rows in \(endTime - startTime)s\n\n" + rows.joined(separator: "\n")
        }
        
        Task {
            defer {
                runButton.isEnabled = true
                runButton.setTitle("Run", for: .normal)
                pasteButton.isEnabled = true
            }
#if !DEBUG
            let prefix = sql.prefix(6).uppercased()
            guard prefix == "SELECT" || prefix == "EXPLAI" else {
                outputTextView.text = "Only queries are supported"
                return
            }
#endif
            do {
                let output: String
                switch selectedDatabase {
                case .web3:
#if DEBUG
                    output = try await session.web3Store.write(execute(_:))
#else
                    output = try await session.web3Store.read(execute(_:))
#endif
                case .perps:
#if DEBUG
                    output = try await session.perpsStore.write(execute(_:))
#else
                    output = try await session.perpsStore.read(execute(_:))
#endif
                case .signal, .user, .task:
                    let database: MixinClient.DiagnosticDatabase = selectedDatabase == .signal
                        ? .signal : (selectedDatabase == .task ? .staging : .user)
                    output = try await session.client.diagnose(database, operation: execute(_:))
                }
                outputTextView.text = output
            } catch {
                outputTextView.text = error.localizedDescription
            }
        }
    }
    
    @IBAction func pasteInput(_ sender: Any) {
        inputTextView.text = UIPasteboard.general.string
    }
    
    @IBAction func copyOutput(_ sender: Any) {
        UIPasteboard.general.string = outputTextView.text
    }
    
    @IBAction func cleanInput(_ sender: Any) {
        inputTextView.text = ""
        outputTextView.text = ""
    }
    
}
