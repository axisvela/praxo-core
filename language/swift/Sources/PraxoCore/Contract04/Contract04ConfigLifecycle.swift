import Foundation

public let contract04CleanupFailed = "CONFIG_CLEANUP_FAILED"
public let contract04CleanupIncomplete = "CONFIG_CLEANUP_INCOMPLETE"

private let contract04CleanupMessage =
    "candidate resource cleanup did not complete successfully"

private struct Contract04LeaseTimeout: Error {}

private final class Contract04OpenLease {
    let lock = NSCondition()
    let cleanupTimeout: TimeInterval
    let customClose: ((Any) throws -> Void)?

    var resource: Any?
    var openError: Error?
    var closeError: Error?
    var openFinished = false
    var openDone = false
    var releaseRequested = false
    var closeStarted = false
    var closeDone = false

    init(cleanupTimeout: TimeInterval, customClose: ((Any) throws -> Void)?) {
        self.cleanupTimeout = cleanupTimeout
        self.customClose = customClose
    }

    func startOpen(_ open: @escaping () throws -> Any?) {
        let thread = Thread { [self] in
            var value: Any?
            var failure: Error?
            do {
                value = try open()
            } catch {
                failure = error
            }
            lock.lock()
            if let partial = failure as? Contract04PartialResourceException {
                resource = partial.resource
            } else if failure == nil {
                resource = value
                if value == nil {
                    failure = NSError(domain: "Contract04", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey:
                                                    "open returned no owned resource"])
                }
            }
            openError = failure
            openFinished = true
            openDone = true
            if openError != nil { releaseRequested = true }
            lock.broadcast()
            lock.unlock()
            startCloseIfReady()
        }
        thread.start()
    }

    func requestRelease() {
        lock.lock()
        releaseRequested = true
        lock.unlock()
    }

    func startCloseIfReady() {
        lock.lock()
        guard releaseRequested, openFinished, !closeStarted else {
            lock.unlock()
            return
        }
        closeStarted = true
        let target = resource
        let closer = customClose
        lock.unlock()
        guard let target = target else {
            lock.lock()
            closeDone = true
            lock.broadcast()
            lock.unlock()
            return
        }
        let thread = Thread { [self] in
            var failure: Error?
            do {
                guard let closer = closer else {
                    throw NSError(domain: "Contract04", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey:
                                                "owned resource has no closer"])
                }
                try closer(target)
            } catch {
                failure = error
            }
            lock.lock()
            closeError = failure
            closeDone = true
            lock.broadcast()
            lock.unlock()
        }
        thread.start()
    }

    func releaseBounded() throws {
        requestRelease()
        startCloseIfReady()
        let deadline = Date().addingTimeInterval(cleanupTimeout)
        lock.lock()
        while !closeDone && Date() < deadline {
            _ = lock.wait(until: deadline)
        }
        let finished = closeDone
        let failure = closeError
        lock.unlock()
        if !finished { throw Contract04LeaseTimeout() }
        if let failure = failure { throw failure }
    }
}

public final class Contract04ResourceLifetime {
    public let cleanupTimeout: TimeInterval

    private final class Entry {
        let path: [String]
        let closer: () throws -> Void
        var attempted = false

        init(_ path: [String], _ closer: @escaping () throws -> Void) {
            self.path = path
            self.closer = closer
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var releaseResult: [Contract04Diagnostic]?
    private var releasing = false

    public init(cleanupTimeout: TimeInterval = 1.0) {
        precondition(cleanupTimeout > 0, "cleanupTimeout must be positive")
        self.cleanupTimeout = cleanupTimeout
    }

    public func own(path: [String], closer: @escaping () throws -> Void) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(Entry(path, closer))
    }

    public func openOwned(
        path: [String],
        openTimeout: TimeInterval,
        failureStage: String = "binding",
        failureCode: String = "CONFIG_BINDING_UNRESOLVED",
        open: @escaping () throws -> Any?,
        close: ((Any) throws -> Void)? = nil
    ) throws -> Any {
        if openTimeout <= 0 {
            throw Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path,
                                     "candidate preparation bounds are unavailable")
            ])
        }
        let lease = Contract04OpenLease(cleanupTimeout: cleanupTimeout, customClose: close)
        own(path: path, closer: { try lease.releaseBounded() })
        lease.startOpen(open)

        let deadline = Date().addingTimeInterval(openTimeout)
        lease.lock.lock()
        while !lease.openDone && Date() < deadline {
            _ = lease.lock.wait(until: deadline)
        }
        let finished = lease.openDone
        let failure = lease.openError
        let resource = lease.resource
        lease.lock.unlock()
        if !finished {
            lease.requestRelease()
            lease.startCloseIfReady()
            throw Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path,
                                     "candidate resource preparation timed out")
            ])
        }
        if failure != nil || resource == nil {
            lease.requestRelease()
            lease.startCloseIfReady()
            throw Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path,
                                     "candidate resource preparation failed")
            ])
        }
        return resource!
    }

    public func release() -> [Contract04Diagnostic] {
        lock.lock()
        if let cached = releaseResult {
            let out = cached.map { $0.copy() }
            lock.unlock()
            return out
        }
        if releasing {
            lock.unlock()
            return []
        }
        releasing = true
        let snapshot = entries
        lock.unlock()

        var diagnostics: [Contract04Diagnostic] = []
        for entry in snapshot.reversed() {
            if entry.attempted { continue }
            entry.attempted = true
            do {
                try entry.closer()
            } catch is Contract04LeaseTimeout {
                diagnostics.append(Contract04Diagnostic(
                    "binding", contract04CleanupIncomplete, entry.path,
                    contract04CleanupMessage))
            } catch {
                diagnostics.append(Contract04Diagnostic(
                    "binding", contract04CleanupFailed, entry.path,
                    contract04CleanupMessage))
            }
        }
        lock.lock()
        releaseResult = diagnostics
        let out = diagnostics.map { $0.copy() }
        lock.unlock()
        return out
    }
}
