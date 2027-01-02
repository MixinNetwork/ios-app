import UIKit
import MixinFoundation
import WebKit
import MixinClient

final class ClipSwitcher {
    
    static let maxNumber = 6
    
    var isMaximumLimitReached: Bool {
        clips.count >= Self.maxNumber
    }
    
    private let session: SignedInSession
    private let encoder = JSONEncoder.default
    
    private(set) var clips: [Clip] = []
    private(set) weak var fullscreenSwitcherIfLoaded: ClipSwitcherViewController?
    
    private lazy var fullscreenSwitcher: ClipSwitcherViewController = {
        let storyboard = UIStoryboard(name: "Home", bundle: nil)
        let controller = storyboard.instantiateViewController(identifier: "clip_switcher") { coder in
            ClipSwitcherViewController(session: self.session, coder: coder)
        }
        self.fullscreenSwitcherIfLoaded = controller
        return controller
    }()
    
    private var minimizedController: MinimizedClipSwitcherViewController? {
        let container = UIApplication.shared.homeContainerViewController
        return container?.minimizedClipSwitcherViewController
    }
    
    init(session: SignedInSession) {
        self.session = session
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateSerializedClip(_:)),
                                               name: Clip.propertiesDidUpdateNotification,
                                               object: nil)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    func loadClipsFromPreviousSession() {
        clips = session.client.userDefaults.user[.clips].compactMap { (data) -> Clip? in
            try? JSONDecoder.default.decode(Clip.self, from: data)
        }
        if !clips.isEmpty, let controller = minimizedController {
            controller.replaceClips(with: clips)
            controller.panningController.placeViewNextToLastOverlayOrTopRight()
        }
    }
    
    func appendClip(with controller: MixinWebViewController) {
        guard !clips.contains(where: { $0.controllerIfLoaded == controller }) else {
            return
        }
        let clip = if let app = controller.context.appEnvironment?.app {
            Clip(
                url: controller.webView.url ?? URL(string: app.homeUri) ?? .blank,
                controller: controller
            )
        } else {
            Clip(
                url: controller.webView.url ?? .blank,
                controller: controller
            )
        }
        minimizedController?.appendClip(clip, animated: true)
        clips.append(clip)
        
        let config = WKSnapshotConfiguration()
        config.rect = controller.webView.frame
        config.snapshotWidth = NSNumber(value: Int(controller.webView.frame.width))
        controller.webView.takeSnapshot(with: config) { (image, error) in
            clip.thumbnail = image
        }
        
        if clips.count == session.client.userDefaults.user[.clips].count + 1, let encoded = try? encoder.encode(clip) {
            session.client.userDefaults.user[.clips].append(encoded)
        } else {
            updateAllSerializedClips()
        }
    }
    
    func removeClip(at index: Int) {
        minimizedController?.removeClip(at: index, animated: true)
        clips.remove(at: index)
        if index < session.client.userDefaults.user[.clips].count {
            session.client.userDefaults.user[.clips].remove(at: index)
        } else {
            updateAllSerializedClips()
        }
        
        // Remove the clip immediately will release the unretained clip ASAP,
        // as well as the webview associated with it, or the clip will be released
        // on next time of full screen switcher's showing
        fullscreenSwitcherIfLoaded?.clips = clips
    }
    
    func replaceClips(with clips: [Clip]) {
        minimizedController?.replaceClips(with: clips)
        self.clips = clips
        updateAllSerializedClips()
        fullscreenSwitcherIfLoaded?.clips = clips
    }
    
    func hideFullscreenSwitcher() {
        fullscreenSwitcher.hide()
    }
    
    @objc func showFullscreenSwitcher() {
        fullscreenSwitcher.clips = clips
        fullscreenSwitcher.show()
    }
    
    func reloadWebViews() {
        for clip in clips {
            clip.controllerIfLoaded?.reloadWebView()
        }
    }
    
    @objc private func updateSerializedClip(_ notification: Notification) {
        guard let clip = notification.object as? Clip else {
            return
        }
        if let index = clips.firstIndex(where: { $0 == clip }), index < session.client.userDefaults.user[.clips].count, let encoded = try? encoder.encode(clip) {
            session.client.userDefaults.user[.clips][index] = encoded
        } else {
            updateAllSerializedClips()
        }
    }
    
    private func updateAllSerializedClips() {
        session.client.userDefaults.user[.clips] = clips.compactMap { (clip) -> Data? in
            try? JSONEncoder.default.encode(clip)
        }
    }
    
}
