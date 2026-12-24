import UIKit
import MixinClient

enum AdvertisementBannerActionHandler {
    
    @MainActor
    static func perform(
        _ action: AdvertisementBanner.Action,
        for banner: AppBanner,
        source: String,
        session: SignedInSession,
    ) {
        let url: URL
        switch action {
        case .background:
            guard
                let action = banner.actionURL,
                let actionURL = URL(string: action)
            else {
                return
            }
            url = actionURL
        case .button(let index):
            guard
                let actions = banner.actions,
                actions.indices.contains(index),
                let actionURL = URL(string: actions[index].action)
            else {
                return
            }
            url = actionURL
        }
        if !session.urlRouter.open(url, from: .other) {
            UIApplication.shared.homeNavigationController?.pushWebViewController(
                context: .init(conversationID: "", initialURL: url)
            )
        }
        if !banner.trackingKey.isEmpty {
            EventReporting.report(
                eventName: banner.trackingKey,
                tags: [
                    "placement": banner.placement.rawValue,
                    "source": source
                ]
            )
        }
    }
    
    @MainActor
    static func dismiss(_ banner: AppBanner, client: MixinClient) {
        client.userDefaults.wallet.modify(.closedBannerIDs) {
            $0.append(banner.bannerID)
        }
    }
    
}
