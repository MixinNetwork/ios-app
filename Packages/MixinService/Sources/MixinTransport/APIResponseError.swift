import Foundation

public struct APIResponseError: Error, Sendable, Equatable, Decodable {
    
    public static let invalidRequestBody = Self(status: 202, code: 400)
    public static let unauthorized = Self(status: 202, code: 401)
    public static let forbidden = Self(status: 202, code: 403)
    public static let notFound = Self(status: 202, code: 404)
    public static let tooManyRequests = Self(status: 202, code: 429)
    
    public static let internalServerError = Self(status: 500, code: 500)
    public static let blazeServerError = Self(status: 500, code: 7000)
    public static let blazeOperationTimedOut = Self(status: 500, code: 7001)
    
    public static let invalidRequestData = Self(status: 202, code: 10002)
    public static let failedToDeliverSMS = Self(status: 202, code: 10003)
    public static let invalidCaptchaToken = Self(status: 202, code: 10004)
    public static let requiresCaptcha = Self(status: 202, code: 10005)
    public static let requiresUpdate = Self(status: 202, code: 10006)
    public static let addressGenerating = Self(status: 202, code: 10104)
    public static let notRegisteredToSafe = Self(status: 202, code: 10404)
    public static let noAvailableQuote = Self(status: 202, code: 10611)
    public static let invalidQuoteAmount = Self(status: 202, code: 10614)
    public static let tokenPairNotSupported = Self(status: 202, code: 10615)
    public static let tooManyAlerts = Self(status: 202, code: 10621)
    public static let tooManyAlertsForAsset = Self(status: 202, code: 10622)
    public static let simulationFailed = Self(status: 202, code: 10631)
    public static let tooManyWallets = Self(status: 202, code: 10632)
    public static let unsupportedWatchAddress = Self(status: 202, code: 10633)
    public static let perpsOrderMarginTooLow = Self(status: 202, code: 10650)
    public static let alreadyHadPosition = Self(status: 202, code: 10651)
    public static let exceedsMaxRemovableMargin = Self(status: 202, code: 10653)
    public static let perpsOrderSizeTooLow = Self(status: 202, code: 10654)
    public static let perpPositionSizeExceedsLeverageLimit = Self(status: 202, code: 10655)
    public static let referralCodeNotFound = Self(status: 202, code: 10730)
    public static let alreadyBondedReferralCode = Self(status: 202, code: 10731)
    public static let referringSelf = Self(status: 202, code: 10732)
    public static let inviterPlanExpired = Self(status: 202, code: 10737)
    
    public static let invalidPhoneNumber = Self(status: 202, code: 20110)
    public static let invalidPhoneVerificationCode = Self(status: 202, code: 20113)
    public static let expiredPhoneVerificationCode = Self(status: 202, code: 20114)
    public static let invalidQRCode = Self(status: 202, code: 20115)
    public static let groupChatIsFull = Self(status: 202, code: 20116)
    public static let insufficientBalance = Self(status: 202, code: 20117)
    public static let malformedPin = Self(status: 202, code: 20118)
    public static let incorrectPIN = Self(status: 202, code: 20119)
    public static let transferAmountTooSmall = Self(status: 202, code: 20120)
    public static let expiredAuthorizationCode = Self(status: 202, code: 20121)
    public static let phoneNumberInUse = Self(status: 202, code: 20122)
    public static let insufficientFee = Self(status: 202, code: 20124)
    public static let transferIsAlreadyPaid = Self(status: 202, code: 20125)
    public static let tooManyStickers = Self(status: 202, code: 20126)
    public static let withdrawAmountTooSmall = Self(status: 202, code: 20127)
    public static let tooManyFriends = Self(status: 202, code: 20128)
    public static let sendingVerificationCodeTooFrequently = Self(status: 202, code: 20129)
    public static let invalidEmergencyContact = Self(status: 202, code: 20130)
    public static let malformedWithdrawalMemo = Self(status: 202, code: 20131)
    public static let sharedAppReachLimit = Self(status: 202, code: 20132)
    public static let circleConversationReachLimit = Self(status: 202, code: 20133)
    public static let withdrawFeeTooSmall = Self(status: 202, code: 20135)
    public static let withdrawSuspended = Self(status: 202, code: 20137)
    public static let invalidConversationChecksum = Self(status: 202, code: 20140)
    public static let transferToDeactivatedUser = Self(status: 202, code: 20160)
    
    public static let chainNotInSync = Self(status: 202, code: 30100)
    public static let malformedAddress = Self(status: 202, code: 30102)
    public static let insufficientPool = Self(status: 202, code: 30103)
    
    public static let roomFull = Self(status: 202, code: 5002000)
    public static let peerNotFound = Self(status: 202, code: 5002001)
    public static let peerClosed = Self(status: 202, code: 5002002)
    public static let trackNotFound = Self(status: 202, code: 5002003)
    public static let invalidTransition = Self(status: 500, code: 5003002)
    
    public let status: Int
    public let code: Int
    public let description: String?
    public let extra: JSONValue?
    
    public var isUnauthorized: Bool {
        code == 401
    }
    
    private init(status: Int, code: Int) {
        self.init(status: status, code: code, description: nil, extra: nil)
    }
    
    public init(
        status: Int,
        code: Int,
        description: String?,
        extra: JSONValue?,
    ) {
        self.status = status
        self.code = code
        self.description = description
        self.extra = extra
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try container.decode(Int.self, forKey: .status)
        self.code = try container.decode(Int.self, forKey: .code)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.extra = try? container.decodeIfPresent(JSONValue.self, forKey: .extra)
    }
    
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.status == rhs.status && lhs.code == rhs.code
    }
    
    private enum CodingKeys: String, CodingKey {
        case status
        case code
        case description
        case extra
    }
    
}
