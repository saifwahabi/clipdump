import Foundation

final class BatchPermissionContext {
    private let lock = NSLock()
    private var remainingByCategory: [AIPermissionCategory: Int] = [:]
    private var approvedCategories = Set<AIPermissionCategory>()
    private var remainingShellCount: Int = 0
    private var shellApprovedInBatch: Bool = false

    init(frames: [FrameContext]) {
        for f in frames {
            if let cat = AIPermissionCategory.category(forKind: f.kind) {
                remainingByCategory[cat, default: 0] += 1
            } else if f.kind == "command" || f.kind == "terminal" {
                remainingShellCount += 1
            }
        }
    }

    func isApprovedInBatch(_ category: AIPermissionCategory) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return approvedCategories.contains(category)
    }

    func approveBatch(for category: AIPermissionCategory) {
        lock.lock(); defer { lock.unlock() }
        approvedCategories.insert(category)
    }

    func peekRemaining(for category: AIPermissionCategory) -> Int {
        lock.lock(); defer { lock.unlock() }
        return max(1, remainingByCategory[category] ?? 1)
    }

    func markConsumed(for category: AIPermissionCategory) {
        lock.lock(); defer { lock.unlock() }
        let cur = remainingByCategory[category] ?? 0
        if cur > 0 { remainingByCategory[category] = cur - 1 }
    }

    func isShellApprovedInBatch() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return shellApprovedInBatch
    }

    func approveShellBatch() {
        lock.lock(); defer { lock.unlock() }
        shellApprovedInBatch = true
    }

    func peekShellRemaining() -> Int {
        lock.lock(); defer { lock.unlock() }
        return max(1, remainingShellCount)
    }

    func markShellConsumed() {
        lock.lock(); defer { lock.unlock() }
        if remainingShellCount > 0 { remainingShellCount -= 1 }
    }
}
