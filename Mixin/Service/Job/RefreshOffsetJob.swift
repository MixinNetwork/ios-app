import Foundation
import MixinServices

class RefreshOffsetJob: BaseJob {

    override func getJobId() -> String {
        return "refresh-offset"
    }

    override func run() throws {
        repeat {
            let generation = ReceiveMessageService.shared.currentStatusOffsetCatchUpGeneration()
            var statusOffset = AppGroupUserDefaults.Crypto.Offset.status
            var reachedEnd = false
            repeat {
                guard LoginManager.shared.isLoggedIn, !MixinService.isStopProcessMessages else {
                    return
                }
                switch MessageAPI.messageStatus(offset: statusOffset) {
                case let .success(blazeMessages):
                    guard !blazeMessages.isEmpty else {
                        reachedEnd = true
                        break
                    }
                    var lastStatusOffset: Int64?
                    for data in blazeMessages {
                        MessageDAO.shared.updateMessageStatus(messageId: data.messageId, status: data.status, from: "messageStatus")
                        if let nanoseconds = ReceiveMessageService.shared.advanceStatusOffsetFromRefresh(data.updatedAt) {
                            lastStatusOffset = nanoseconds
                        }
                    }
                    guard let nextOffset = lastStatusOffset, nextOffset > statusOffset else {
                        reachedEnd = true
                        break
                    }
                    statusOffset = nextOffset
                case let .failure(error):
                    throw error
                }
            } while !reachedEnd
            
            if ReceiveMessageService.shared.finishStatusOffsetCatchUp(generation: generation) {
                return
            }
        } while LoginManager.shared.isLoggedIn && !MixinService.isStopProcessMessages && !isCancelled
    }

}
