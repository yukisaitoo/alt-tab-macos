import Foundation

struct CaptureDiscoveryKey: Hashable {
    let wid: UInt32
}

/// Caller holds the discovery lock. A snapshot covers the keys present when its request started.
/// Missing late arrivals stay queued for one newer snapshot; missing covered keys are drained, so absent
/// windows cannot keep discovery running without new requests. Capacity includes both generations.
struct CaptureDiscovery<Value> {
    private struct Entry {
        let value: Value
        let prioritized: Bool
    }

    private let capacity: Int
    private var pending = [CaptureDiscoveryKey: Entry]()
    private var covered: Set<CaptureDiscoveryKey>?
    private(set) var generation: UInt64 = 0

    init(capacity: Int) {
        self.capacity = capacity
    }

    /// Returns how many requests were dropped, including a displaced lower-priority request.
    mutating func insert(_ key: CaptureDiscoveryKey, _ value: Value, prioritized: Bool,
                         merge: (Value, Value) -> Value) -> Int {
        if let previous = pending[key] {
            pending[key] = Entry(value: merge(previous.value, value), prioritized: previous.prioritized || prioritized)
            return 0
        }
        var dropped = 0
        if pending.count >= capacity {
            guard prioritized, let victim = pending.first(where: { !$0.value.prioritized })?.key else { return 1 }
            pending[victim] = nil
            dropped = 1
        }
        pending[key] = Entry(value: value, prioritized: prioritized)
        return dropped
    }

    mutating func begin() -> UInt64? {
        guard covered == nil, !pending.isEmpty else { return nil }
        generation &+= 1
        covered = Set(pending.keys)
        return generation
    }

    /// Drains ready requests and covered misses. A timeout finishes with no available windows. A stale
    /// completion returns nil and must not publish its snapshot or finish a newer request.
    mutating func finish(generation: UInt64, contains: (CaptureDiscoveryKey) -> Bool) -> [CaptureDiscoveryKey: Value]? {
        guard generation == self.generation, let covered else { return nil }
        var drained = [CaptureDiscoveryKey: Value]()
        for (key, entry) in pending where covered.contains(key) || contains(key) {
            drained[key] = entry.value
        }
        for key in drained.keys { pending[key] = nil }
        self.covered = nil
        return drained
    }
}

/// **Wids a completed discovery covered but didn't list**, so each refresh that includes one doesn't start a
/// new full discovery for it (an app can mark a window not shareable, and SCShareableContent then never lists
/// it). Remembered for `retryNs`, never for good: a window can be listed later. Caller holds the discovery lock.
struct UnlistedWindows {
    let retryNs: UInt64
    private var retryAt = [UInt32: UInt64]()

    init(retryNs: UInt64) {
        self.retryNs = retryNs
    }

    /// Also drops every expired entry, which bounds the table to the misses of the last `retryNs`.
    mutating func note(_ wids: [UInt32], nowNs: UInt64) {
        retryAt = retryAt.filter { $0.value > nowNs }
        for wid in wids { retryAt[wid] = nowNs + retryNs }
    }

    func contains(_ wid: UInt32, nowNs: UInt64) -> Bool {
        (retryAt[wid] ?? 0) > nowNs
    }
}

/// **The capture requests the quit drain waits for** (`ActiveWindowCaptures.outstandingCount`): every request sent
/// and not answered, and one the watchdog gave up on only until `abandonedCountsForNs` after it did. A late
/// answer to an abandoned request can still come, and a quit before it lands makes macOS show a permission dialog
/// (see `ActiveWindowCaptures`); one that never comes would otherwise make every later quit wait out the whole
/// drain. Caller holds the gate's lock.
struct OutstandingCaptures {
    let abandonedCountsForNs: UInt64
    private var lastId: UInt64 = 0
    private var live = Set<UInt64>()
    private var abandonedAt = [UInt64: UInt64]()

    init(abandonedCountsForNs: UInt64) {
        self.abandonedCountsForNs = abandonedCountsForNs
    }

    mutating func sent() -> UInt64 {
        lastId += 1
        live.insert(lastId)
        return lastId
    }

    /// Also drops the abandoned requests that no longer count, which bounds the table.
    mutating func abandon(_ id: UInt64, nowNs: UInt64) {
        guard live.remove(id) != nil else { return }
        abandonedAt = abandonedAt.filter { $0.value + abandonedCountsForNs > nowNs }
        abandonedAt[id] = nowNs
    }

    /// Safe to call more than once, and after `abandon`.
    mutating func answered(_ id: UInt64) {
        live.remove(id)
        abandonedAt[id] = nil
    }

    func count(nowNs: UInt64) -> Int {
        live.count + abandonedAt.values.filter { $0 + abandonedCountsForNs > nowNs }.count
    }
}
