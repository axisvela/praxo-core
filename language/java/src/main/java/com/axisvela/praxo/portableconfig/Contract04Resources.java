package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.CancellationToken;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

final class Contract04Resources {
    interface Open { Object run() throws Exception; }
    interface Close { void run(Object value) throws Exception; }
    private record Outcome(Object value, Throwable error) {}
    private final List<Lease> entries = new ArrayList<>();
    private final long cleanupTimeoutMs;
    private List<Contract04.Diagnostic> released;

    private static final class Lease {
        final CompletableFuture<Outcome> acquired = new CompletableFuture<>();
        final Close close;
        final List<String> path;
        private CompletableFuture<Void> closing;
        Lease(Open open, Close close, List<String> path) {
            this.close = close; this.path = List.copyOf(path);
            Thread.ofVirtual().start(() -> {
                try { acquired.complete(new Outcome(open.run(), null)); }
                catch (Contract04.PartialResourceError error) { acquired.complete(new Outcome(error.resource(), error)); }
                catch (Throwable error) { acquired.complete(new Outcome(null, error)); }
            });
        }
        synchronized CompletableFuture<Void> release() {
            if (closing == null) {
                closing = new CompletableFuture<>();
                Thread.ofVirtual().start(() -> {
                    try {
                        Outcome result = acquired.join();
                        if (result.value != null) close.run(result.value);
                        closing.complete(null);
                    } catch (Throwable error) { closing.completeExceptionally(error); }
                });
            }
            return closing;
        }
    }

    Contract04Resources(long cleanupTimeoutMs) { this.cleanupTimeoutMs = cleanupTimeoutMs; }

    Object acquire(Open open, Close close, List<String> path, long timeoutMs, CancellationToken cancellation) throws Exception {
        if (cancellation.isCancelled()) throw new InterruptedException("preparation cancelled");
        Lease lease = new Lease(open, close, path);
        entries.add(lease);
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        for (;;) {
            if (cancellation.isCancelled()) throw new InterruptedException("preparation cancelled");
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) throw new TimeoutException();
            try {
                Outcome result = lease.acquired.get(Math.min(remaining, TimeUnit.MILLISECONDS.toNanos(10)), TimeUnit.NANOSECONDS);
                if (result.error != null) throw new IllegalStateException("resource preparation failed");
                return result.value;
            } catch (TimeoutException error) {
                if (deadline - System.nanoTime() <= 0) throw error;
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
                throw error;
            }
        }
    }

    synchronized List<Contract04.Diagnostic> release() {
        if (released != null) return released;
        List<Contract04.Diagnostic> diagnostics = new ArrayList<>();
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(cleanupTimeoutMs);
        boolean interrupted = Thread.interrupted();
        for (int i = entries.size() - 1; i >= 0; i--) {
            Lease lease = entries.get(i);
            CompletableFuture<Void> closing = lease.release();
            try {
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0 && !closing.isDone()) throw new TimeoutException();
                closing.get(Math.max(1, remaining), TimeUnit.NANOSECONDS);
            } catch (InterruptedException error) {
                interrupted = true;
                diagnostics.add(new Contract04.Diagnostic("binding", "CONFIG_CLEANUP_INCOMPLETE", lease.path));
            } catch (TimeoutException error) {
                diagnostics.add(new Contract04.Diagnostic("binding", "CONFIG_CLEANUP_INCOMPLETE", lease.path));
            } catch (ExecutionException error) {
                diagnostics.add(new Contract04.Diagnostic("binding", "CONFIG_CLEANUP_FAILED", lease.path));
            }
        }
        released = List.copyOf(diagnostics);
        if (interrupted) Thread.currentThread().interrupt();
        return released;
    }
}
