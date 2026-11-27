import Foundation
import LocalAuthentication

/// The system Touch ID prompt. Requests are queued so two prompts never appear at once.
final class Auth {
    static let shared = Auth()
    private var queue: [(String, (Bool) -> Void)] = []
    private var busy = false
    private var lastOK: Date?

    /// Call from the main thread
    func request(_ reason: String, _ done: @escaping (Bool) -> Void) {
        queue.append((reason, done))
        next()
    }

    private func next() {
        guard !busy, !queue.isEmpty else { return }
        let (reason, done) = queue.removeFirst()
        if let t = lastOK, Date().timeIntervalSince(t) < 2 {
            done(true)
            next()
            return
        }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            done(false)
            next()
            return
        }
        busy = true
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async {
                self.busy = false
                if ok { self.lastOK = Date() }
                done(ok)
                self.next()
            }
        }
    }
}
