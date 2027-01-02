import UIKit
import MixinFoundation
import MixinClient

class AttachmentDiagnosticViewController: UIViewController {
    
    private let client: MixinClient
    
    @IBOutlet weak var textView: UITextView!
    
    private var isSearching = true
    private var urls: [URL] = []
    
    private var rightButtonTitle: String? {
        if isSearching || urls.isEmpty {
            return nil
        } else {
            return R.string.localizable.delete() + "(\(urls.count))"
        }
    }
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.clear_cache()
        Task {
            do {
                let client = self.client
                urls = try await Task.detached {
                    var unused: [URL] = []
                    for directory in AttachmentStorageDirectory.allCases {
                        let url = client.attachments.directoryURL(for: directory)
                        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
                            continue
                        }
                        let names = try await client.mediaFilenames(categories: directory.messageCategories.map(\.rawValue))
                        if directory == .videos {
                            let stems = names.map { ($0 as NSString).deletingPathExtension }
                            unused += files.filter { file in
                                !stems.contains { file.lastPathComponent.contains($0) }
                            }
                        } else {
                            let referenced = Set(names)
                            unused += files.filter { !referenced.contains($0.lastPathComponent) }
                        }
                    }
                    return unused
                }.value
                isSearching = false
                if let title = rightButtonTitle {
                    navigationItem.rightBarButtonItem = .button(title: title, target: self, action: #selector(removeFiles(_:)))
                }
                textView.text = urls.map { $0.absoluteString + "\n" }.joined() + "Searching finished. \(urls.count) items found.\n"
            } catch {
                textView.text = error.localizedDescription
            }
        }
    }
    
    @objc private func removeFiles(_ sender: Any) {
        guard !isSearching && !urls.isEmpty else {
            return
        }
        let count = urls.count
        try? urls.forEach(FileManager.default.removeItem(at:))
        urls = []
        textView.text.append("\(count) files removed\n")
        navigationItem.rightBarButtonItem = nil
    }
    
}
