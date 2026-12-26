module praxo.contract04.config_lifecycle;

import core.thread : Thread;
import core.time : Duration, MonoTime, msecs, seconds;

import praxo.mcp : McpClient, McpTransport;
import praxo.contract04.config_schema : Contract04Diagnostic;
import praxo.contract04.config_types : Contract04Closable,
    Contract04ConfigException, Contract04PartialResourceException;

immutable string CONTRACT04_CLEANUP_FAILED = "CONFIG_CLEANUP_FAILED";
immutable string CONTRACT04_CLEANUP_INCOMPLETE = "CONFIG_CLEANUP_INCOMPLETE";

private enum string CLEANUP_MESSAGE = "candidate resource cleanup did not complete successfully";

private class Contract04TimeoutException : Exception {
    this(string message = "cleanup timed out") {
        super(message);
    }
}

private void defaultCloseResource(Object resource) {
    if (resource is null) return;
    if (auto closable = cast(Contract04Closable) resource) {
        closable.close();
        return;
    }
    if (auto client = cast(McpClient) resource) {
        client.close();
        return;
    }
    if (auto transport = cast(McpTransport) resource) {
        transport.close();
        return;
    }
}

private class OwnedLease {
    Duration cleanupTimeout;
    void delegate(Object) customClose;
    Object resource;
    Throwable openError;
    Throwable closeError;
    bool openFinished = false;
    bool releaseRequested = false;
    bool closeStarted = false;
    bool closeFinished = false;

    this(Duration cleanupTimeout, void delegate(Object) customClose) {
        this.cleanupTimeout = cleanupTimeout;
        this.customClose = customClose;
    }

    void startCloseIfReadyLocked() {
        if (!releaseRequested || !openFinished || closeStarted) return;
        closeStarted = true;
        auto self = this;
        auto t = new Thread(delegate void() {
            try {
                auto target = self.resource;
                if (target !is null) {
                    if (self.customClose !is null) self.customClose(target);
                    else defaultCloseResource(target);
                }
            } catch (Throwable error) {
                synchronized (self) {
                    self.closeError = error;
                }
            }
            synchronized (self) {
                self.closeFinished = true;
            }
        });
        t.isDaemon = true;
        t.start();
    }

    void finishOpen(Object value, Throwable error) {
        synchronized (this) {
            if (error is null && value is null) {
                error = new Exception("open returned no owned resource");
            }
            resource = value;
            openError = error;
            openFinished = true;
            if (openError !is null) releaseRequested = true;
            startCloseIfReadyLocked();
        }
    }

    void requestRelease() {
        synchronized (this) {
            releaseRequested = true;
            startCloseIfReadyLocked();
        }
    }

    void releaseBounded() {
        requestRelease();
        auto deadline = MonoTime.currTime + cleanupTimeout;
        while (true) {
            synchronized (this) {
                if (closeFinished) {
                    if (closeError !is null) throw closeError;
                    return;
                }
                if (!openFinished && MonoTime.currTime >= deadline) {
                    throw new Contract04TimeoutException();
                }
            }
            if (MonoTime.currTime >= deadline) throw new Contract04TimeoutException();
            Thread.sleep(2.msecs);
        }
    }
}

private struct LifetimeEntry {
    string[] path;
    void delegate() closer;
    bool attempted = false;
}

class Contract04ResourceLifetime {
    Duration cleanupTimeout;
    private LifetimeEntry[] entries;
    private bool releasing = false;
    private bool released = false;
    private Contract04Diagnostic[] releaseCache;

    this(Duration cleanupTimeout = 1.seconds) {
        if (cleanupTimeout <= Duration.zero) {
            throw new Exception("cleanupTimeout must be positive");
        }
        this.cleanupTimeout = cleanupTimeout;
    }

    void own(string[] path, void delegate() closer) {
        synchronized (this) {
            if (releasing) {
                throw new Exception("candidate cleanup has already started");
            }
            LifetimeEntry entry;
            entry.path = path.dup;
            entry.closer = closer;
            entries ~= entry;
        }
    }

    Object openOwned(string[] path, Duration openTimeout, Object delegate() open,
            void delegate(Object) close = null, string failureStage = "binding",
            string failureCode = "CONFIG_BINDING_UNRESOLVED") {
        if (openTimeout <= Duration.zero) {
            throw new Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path.dup,
                    "candidate preparation bounds are unavailable")
            ]);
        }
        auto lease = new OwnedLease(cleanupTimeout, close);
        own(path, () => lease.releaseBounded());
        auto t = new Thread(delegate void() {
            Object value;
            Throwable error;
            try {
                value = open();
            } catch (Contract04PartialResourceException partial) {
                value = partial.resource;
                error = partial;
            } catch (Throwable failure) {
                error = failure;
            }
            lease.finishOpen(value, error);
        });
        t.isDaemon = true;
        t.start();

        auto deadline = MonoTime.currTime + openTimeout;
        bool finished = false;
        while (MonoTime.currTime < deadline) {
            synchronized (lease) {
                if (lease.openFinished) {
                    finished = true;
                    break;
                }
            }
            Thread.sleep(2.msecs);
        }
        if (!finished) {
            synchronized (lease) {
                finished = lease.openFinished;
            }
        }
        if (!finished) {
            lease.requestRelease();
            throw new Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path.dup,
                    "candidate resource preparation timed out")
            ]);
        }
        Object resource;
        Throwable openError;
        synchronized (lease) {
            resource = lease.resource;
            openError = lease.openError;
        }
        if (openError !is null || resource is null) {
            lease.requestRelease();
            throw new Contract04ConfigException([
                Contract04Diagnostic(failureStage, failureCode, path.dup,
                    "candidate resource preparation failed")
            ]);
        }
        return resource;
    }

    Contract04Diagnostic[] release() {
        synchronized (this) {
            if (released) return releaseCache.dup;
            releasing = true;
            released = true;
        }
        Contract04Diagnostic[] diagnostics;
        for (long i = cast(long) entries.length - 1; i >= 0; i--) {
            LifetimeEntry entry = entries[cast(size_t) i];
            bool already;
            synchronized (this) {
                already = entries[cast(size_t) i].attempted;
                entries[cast(size_t) i].attempted = true;
            }
            if (already) continue;
            auto sharedDone = new SharedFlag;
            auto worker = new Thread(delegate void() {
                try {
                    entry.closer();
                } catch (Contract04TimeoutException timeout) {
                    sharedDone.record(timeout, true);
                    return;
                } catch (Throwable error) {
                    sharedDone.record(error, false);
                    return;
                }
                sharedDone.record(null, false);
            });
            worker.isDaemon = true;
            worker.start();
            auto deadline = MonoTime.currTime + cleanupTimeout;
            while (MonoTime.currTime < deadline) {
                if (sharedDone.isDone()) break;
                Thread.sleep(2.msecs);
            }
            if (!sharedDone.isDone()) {
                diagnostics ~= Contract04Diagnostic("binding",
                    CONTRACT04_CLEANUP_INCOMPLETE, entry.path.dup, CLEANUP_MESSAGE);
            } else if (sharedDone.isTimeout()) {
                diagnostics ~= Contract04Diagnostic("binding",
                    CONTRACT04_CLEANUP_INCOMPLETE, entry.path.dup, CLEANUP_MESSAGE);
            } else if (sharedDone.hasError()) {
                diagnostics ~= Contract04Diagnostic("binding",
                    CONTRACT04_CLEANUP_FAILED, entry.path.dup, CLEANUP_MESSAGE);
            }
        }
        synchronized (this) {
            releaseCache = diagnostics.dup;
            return releaseCache.dup;
        }
    }
}

private class SharedFlag {
    private bool done = false;
    private bool timeout = false;
    private bool hasErr = false;

    void record(Throwable error, bool isTimeout) {
        synchronized (this) {
            hasErr = error !is null;
            timeout = isTimeout;
            done = true;
        }
    }

    bool isDone() {
        synchronized (this) {
            return done;
        }
    }

    bool isTimeout() {
        synchronized (this) {
            return timeout;
        }
    }

    bool hasError() {
        synchronized (this) {
            return hasErr;
        }
    }
}
