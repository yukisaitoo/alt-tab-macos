/// Issue-order fence for asynchronous snapshots. Only the newest issued query may replace aggregate state;
/// a response does not become newer merely by reaching the apply queue last.
struct QueryIssueOrder: Equatable {
    private(set) var latest: UInt64 = 0

    mutating func issue() -> UInt64 {
        latest &+= 1
        return latest
    }

    func accepts(_ sequence: UInt64) -> Bool { sequence == latest }
}
