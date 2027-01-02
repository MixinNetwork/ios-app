import UIKit
import MixinClient

final class ShareUnavailableViewController: UIViewController {
    
    private let share: StagedShare?
    
    private weak var cancelButton: UIButton!
    
    private var observation: Task<Void, Never>?
    
    /// - Parameter share: The share to be sent when the main app is opened, `nil` if nothing is staged.
    init(share: StagedShare?) {
        self.share = share
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        observation?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        
        let label = UILabel()
        label.text = R.string.localizable.open_main_app_to_finish_sharing()
        label.textAlignment = .center
        label.numberOfLines = 0
        
        let stack = UIStackView(arrangedSubviews: [label])
        stack.axis = .vertical
        stack.spacing = 16
        if share != nil {
            let done = UIButton(type: .system)
            done.setTitle(R.string.localizable.done(), for: .normal)
            done.addAction(UIAction { [weak self] _ in
                self?.parent?.extensionContext?.completeRequest(returningItems: nil)
            }, for: .touchUpInside)
            stack.addArrangedSubview(done)
        }
        let cancel = UIButton(type: .system)
        cancel.setTitle(R.string.localizable.action_cancel(), for: .normal)
        cancel.addAction(UIAction { [weak self] _ in
            self?.cancel()
        }, for: .touchUpInside)
        stack.addArrangedSubview(cancel)
        cancelButton = cancel
        
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        
        if let share {
            observation = Task { [weak self] in
                for await status in share.statusUpdates() {
                    guard let self else {
                        return
                    }
                    switch status {
                    case .staged:
                        break
                    case .accepted:
                        self.cancelButton.isHidden = true
                    case .enqueued, .sent:
                        self.parent?.extensionContext?.completeRequest(returningItems: nil)
                        return
                    case .rejected:
                        self.parent?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
                        return
                    }
                }
            }
        }
    }
    
    private func cancel() {
        if let share {
            guard share.withdraw() else {
                // Too late, the main app is sending it.
                cancelButton.isHidden = true
                return
            }
            observation?.cancel()
        }
        parent?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
    
}
