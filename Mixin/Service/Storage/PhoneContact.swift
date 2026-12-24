import Contacts
import PhoneNumberKit

final class PhoneContact: NSObject, Sendable {
    
    @objc let fullName: String
    let phoneNumber: String
    
    init(fullName: String, phoneNumber: String) {
        self.fullName = fullName
        self.phoneNumber = phoneNumber
    }
    
    func matches(lowercasedKeyword keyword: String) -> Bool {
        fullName.lowercased().contains(keyword) || phoneNumber.contains(keyword)
    }
    
}

extension PhoneContact {
    
    static var authorizationStatus: CNAuthorizationStatus {
        CNContactStore.authorizationStatus(for: .contacts)
    }
    
    static var hasAccess: Bool {
        let status = authorizationStatus
        if #available(iOS 18, *), status == .limited {
            return true
        }
        return status == .authorized
    }
    
    @concurrent
    static func fetchAll() async throws -> [PhoneContact] {
        try Task.checkCancellation()
        let store = CNContactStore()
        if authorizationStatus == .notDetermined {
            _ = try await store.requestAccess(for: .contacts)
        }
        guard hasAccess else {
            throw CNError(.authorizationDenied)
        }
        
        let request = CNContactFetchRequest(keysToFetch: [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactPhoneNumbersKey as CNKeyDescriptor,
        ])
        let utility = PhoneNumberUtility()
        var contacts: [PhoneContact] = []
        try store.enumerateContacts(with: request) { contact, stop in
            if Task.isCancelled {
                stop.pointee = true
                return
            }
            guard !contact.phoneNumbers.isEmpty else {
                return
            }
            guard let name = CNContactFormatter.string(from: contact, style: .fullName) else {
                return
            }
            
            var seen = Set<String>()
            for phone in contact.phoneNumbers {
                guard let number = try? utility.parse(phone.value.stringValue), number.type == .mobile else {
                    continue
                }
                let formatted = utility.format(number, toType: .e164)
                if seen.insert(formatted).inserted {
                    contacts.append(PhoneContact(fullName: name, phoneNumber: formatted))
                }
            }
        }
        try Task.checkCancellation()
        return contacts
    }
    
}
