import Cocoa

class Throttler {
    private let delayInNanoseconds: UInt64
    private var slot = ThrottleSlot<() -> Void>()

    init(delayInMs: Int) {
        self.delayInNanoseconds = UInt64(delayInMs) * 1_000_000
    }

    func throttleOrProceed(_ block: @escaping () -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        switch slot.offer(block, nowNs: DispatchTime.now().uptimeNanoseconds, delayNs: delayInNanoseconds) {
            case .runNow: block()
            case .coalesce: break
            case .scheduleTail(let remainingNs):
                let generation = slot.tailGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(Int(remainingNs))) { [self] in
                    slot.takeTail(nowNs: DispatchTime.now().uptimeNanoseconds, generation: generation)?()
                }
        }
    }

    /// See `ThrottleSlot.reset`. For a throttle scoped to one switcher session rather than to AltTab's
    /// lifetime.
    func reset() {
        dispatchPrecondition(condition: .onQueue(.main))
        slot.reset()
    }
}

class ThrottlerWithKey {
    private let delayInNanoseconds: UInt64
    private let map = Locked<[String: ThrottleSlot<() -> Void>]>([:])

    init(delayInMs: Int) {
        self.delayInNanoseconds = UInt64(delayInMs) * 1_000_000
    }

    /// Drops the key's slot. A tail already queued for it then finds no slot and runs nothing, unless the key
    /// is offered again before that tail is due: the new slot restarts its generations at 0, so the old tail
    /// can match one and run the new slot's pending work early, once.
    func removeEntry(withKey key: String) {
        map.withLock { $0[key] = nil }
    }

    /// Without a `queue`, the caller is on main and the block runs there.
    func throttleOrProceed(key: String, queue: LabeledOperationQueue? = nil, priority: Operation.QueuePriority = .normal, _ block: @escaping () -> Void) {
        if queue == nil { dispatchPrecondition(condition: .onQueue(.main)) }
        let (decision, generation) = map.withLock { map in
            (map[key, default: ThrottleSlot()].offer(block, nowNs: DispatchTime.now().uptimeNanoseconds, delayNs: delayInNanoseconds),
             map[key]!.tailGeneration)
        }
        switch decision {
            case .runNow: run(block, queue, priority)
            case .coalesce: break
            case .scheduleTail(let remaining): scheduleTail(key, generation, remaining, queue, priority)
        }
    }

    private func scheduleTail(_ key: String, _ generation: UInt64, _ remaining: UInt64, _ queue: LabeledOperationQueue?, _ priority: Operation.QueuePriority) {
        let tailBlock = {
            let latest = self.map.withLock { $0[key]?.takeTail(nowNs: DispatchTime.now().uptimeNanoseconds, generation: generation) }
            latest?()
        }
        let deadline = DispatchTime.now() + .nanoseconds(Int(remaining))
        guard let queue else { return DispatchQueue.main.asyncAfter(deadline: deadline, execute: tailBlock) }
        queue.strongUnderlyingQueue.asyncAfter(deadline: deadline) { self.run(tailBlock, queue, priority) }
    }

    private func run(_ block: @escaping () -> Void, _ queue: LabeledOperationQueue?, _ priority: Operation.QueuePriority) {
        guard let queue else { return block() }
        let op = BlockOperation(block: block)
        op.queuePriority = priority
        queue.addOperation(op)
    }
}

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
