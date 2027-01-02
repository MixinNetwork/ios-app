import UIKit

final class GalleryWindow: Window {
    
    let galleryViewController: GalleryViewController
    
    init(windowScene: UIWindowScene, session: SignedInSession) {
        galleryViewController = GalleryViewController(session: session)
        super.init(windowScene: windowScene)
        updateUserInterfaceStyle(client: session.client)
        backgroundColor = .clear
        rootViewController = galleryViewController
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
