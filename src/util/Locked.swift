import Foundation

final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    // os_unfair_lock: a single atomic on the uncontended path, no ObjC dispatch. Callers hold the lock for
    // short in-memory work only; contention is rare.
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()

    init(_ value: Value) { self.value = value }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    @discardableResult
    @inline(__always)
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return body(&value)
    }
}
