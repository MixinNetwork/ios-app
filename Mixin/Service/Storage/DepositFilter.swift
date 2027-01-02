enum DepositFilter {
    
    // The Safe API can include deposits to other users' addresses.
    static func myDeposits(
        from deposits: [SafePendingDeposit],
        entries: [CompactDepositEntry],
    ) -> [SafePendingDeposit] {
        return deposits.filter { deposit in
            entries.contains(where: { (entry) in
                let isDestinationMatch = entry.destination == deposit.destination
                let isTagMatch = (entry.tag ?? "") == (deposit.tag ?? "")
                return isDestinationMatch && isTagMatch
            })
        }
    }
    
}
