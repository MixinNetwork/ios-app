import UIKit

protocol SharedMediaContentViewController: AnyObject {
    var conversationId: String! { get set }
}

class SharedMediaViewController: UIViewController {
    
    @IBOutlet weak var containerView: UIView!
    @IBOutlet weak var segmentedControl: SegmentedControl!
    
    private var session: SignedInSession!
    private var conversationId: String!
    
    private lazy var mediaViewController = SharedMediaMediaViewController.instance(session: session)
    private lazy var audioViewController = SharedMediaAudioTableViewController(
        client: session.client,
        chatPlayer: session.audioMessagePlayer,
    )
    private lazy var dataViewController = SharedMediaDataTableViewController(
        client: session.client,
        messageFonts: session.messageFonts,
    )
    private lazy var postViewController = SharedMediaPostTableViewController(session: session)
    
    private var contentViewController: UIViewController?
    
    static func instance(session: SignedInSession, conversationID: String) -> SharedMediaViewController {
        let controller = R.storyboard.chat.shared_media()!
        controller.session = session
        controller.conversationId = conversationID
        return controller
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        segmentedControl.itemTitles = [
            R.string.localizable.media(),
            R.string.localizable.audio(),
            R.string.localizable.post(),
            R.string.localizable.file()
        ]
        load(child: mediaViewController)
    }
    
    @IBAction func changeSegmentAction(_ sender: Any) {
        switch segmentedControl.selectedSegmentIndex {
        case 0:
            load(child: mediaViewController)
        case 1:
            load(child: audioViewController)
        case 2:
            load(child: postViewController)
        default:
            load(child: dataViewController)
        }
    }
    
    private func load(child: UIViewController & SharedMediaContentViewController) {
        if let current = contentViewController {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        child.conversationId = conversationId
        addChild(child)
        containerView.addSubview(child.view)
        child.view.snp.makeEdgesEqualToSuperview()
        child.didMove(toParent: self)
        contentViewController = child
    }
    
}
