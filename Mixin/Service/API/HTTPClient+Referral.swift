import MixinClient

extension HTTPClient {
    
    struct ReferralCodeInfo: Decodable, Sendable {
        
        enum CodingKeys: String, CodingKey {
            case code
            case inviteePercent = "invitee_percent"
            case inviterUserID = "inviter_user_id"
        }
        
        let code: String
        let inviteePercent: String
        let inviterUserID: String
        
    }
    
    func referralCodeInfo(code: String) async throws(HTTPClientError) -> ReferralCodeInfo {
        try await request(method: .get, path: "/referral/codes/\(code)/info")
    }
    
    func bindReferral(code: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/referral/bind", body: ["code": code])
    }
    
}
