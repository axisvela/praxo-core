package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.ExecutionCorrelation;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.policy.Hook;

import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

public final class Contract04Manager {
    public static final class Handle {
        private final String id;
        private Handle(String id) { this.id = id; }
        public String id() { return id; }
    }

    public record Task(String id, String parentId, String status, String output, String error) {}

    private static final class Entry {
        final Contract04Node node;
        final Handle handle;
        final CompletableFuture<Task> done = new CompletableFuture<>();
        Runnable queuedTask;
        Task task;
        Entry(Contract04Node node, Handle handle, String parent) {
            this.node = node; this.handle = handle;
            task = new Task(handle.id, parent, "queued", "", "");
        }
    }

    private final Contract04Node node;
    private final ThreadPoolExecutor executor;
    private final Map<Handle, Entry> tasks = new IdentityHashMap<>();
    private final Handle root = new Handle("root");
    private long sequence;
    private boolean closed;

    public Contract04Manager(Contract04Node node, int workers, int capacity) {
        if (node == null || !node.isRoot() || node.isCancelled() || workers < 1 || workers > 1024
                || capacity < 1 || capacity > 65536) throw Contract04Node.denied("input-denied");
        this.node = node;
        this.executor = new ThreadPoolExecutor(workers, workers, 0, TimeUnit.MILLISECONDS,
                new ArrayBlockingQueue<>(capacity), Thread.ofVirtual().factory(), new ThreadPoolExecutor.AbortPolicy());
    }

    public Handle root() { return root; }

    public Handle launchJSON(Handle parent, byte[] data) {
        Contract04.Launch request = Contract04.parseLaunch(data);
        return launch(parent, request.prompt(), request.tools(), null);
    }

    public synchronized Handle launch(Handle parent, String prompt, List<String> tools, Hook additional) {
        Contract04Node owner = parent == root ? node : tasks.containsKey(parent) ? tasks.get(parent).node : null;
        if (owner == null) throw Contract04Node.denied("parent-denied");
        if (closed) throw Contract04Node.denied("cancelled");
        if (prompt == null) throw Contract04Node.denied("input-denied");
        if (executor.getPoolSize() >= executor.getCorePoolSize() && executor.getQueue().remainingCapacity() == 0) {
            throw Contract04Node.denied("queue-full");
        }
        Contract04Node child = owner.child(tools, additional);
        Handle handle = new Handle("child-" + ++sequence);
        Entry entry = new Entry(child, handle, parent.id);
        tasks.put(handle, entry);
        Runnable queuedTask = ExecutionCorrelation.wrap(
                () -> work(entry, prompt));
        entry.queuedTask = queuedTask;
        executor.execute(queuedTask);
        return handle;
    }

    private void work(Entry entry, String prompt) {
        synchronized (this) {
            if (!"queued".equals(entry.task.status())) return;
            if (entry.node.isCancelled()) {
                finish(entry, "canceled", "", "");
                return;
            }
            entry.task = new Task(entry.handle.id, entry.task.parentId(), "running", "", "");
        }
        try {
            String output = entry.node.run(new Session(entry.handle.id), prompt).output;
            synchronized (this) {
                boolean cancelled = entry.node.isCancelled();
                finish(entry, cancelled ? "canceled" : "completed",
                        cancelled ? "" : output, "");
            }
        } catch (Throwable error) {
            synchronized (this) {
                finish(entry, entry.node.isCancelled() ? "canceled" : "failed", "", "delegation execution failed");
            }
        }
    }

    private void finish(Entry entry, String status, String output, String error) {
        entry.task = new Task(entry.handle.id, entry.task.parentId(), status, output, error);
        entry.done.complete(entry.task);
    }

    public Task waitFor(Handle handle, long timeoutMs) throws Exception {
        if (timeoutMs < 1 || timeoutMs > Integer.MAX_VALUE) throw Contract04Node.denied("input-denied");
        Entry entry;
        synchronized (this) {
            entry = tasks.get(handle);
            if (entry == null) throw Contract04Node.denied("parent-denied");
        }
        return entry.done.get(timeoutMs, TimeUnit.MILLISECONDS);
    }

    public synchronized void cancel(Handle handle) {
        if (handle == root) node.cancel();
        else {
            Entry entry = tasks.get(handle);
            if (entry == null) throw Contract04Node.denied("parent-denied");
            entry.node.cancel();
        }
        for (Entry entry : tasks.values()) {
            if ("queued".equals(entry.task.status()) && entry.node.isCancelled()) {
                if (entry.queuedTask != null) {
                    executor.getQueue().remove(entry.queuedTask);
                }
                finish(entry, "canceled", "", "");
            }
        }
    }

    public boolean close(long timeoutMs) throws InterruptedException {
        if (timeoutMs < 1 || timeoutMs > Integer.MAX_VALUE) throw Contract04Node.denied("input-denied");
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        synchronized (this) {
            closed = true;
            cancel(root);
            executor.shutdown();
        }
        if (!executor.awaitTermination(timeoutMs, TimeUnit.MILLISECONDS)) return false;
        long remaining = deadline - System.nanoTime();
        return node.drain(Math.max(1, TimeUnit.NANOSECONDS.toMillis(remaining)));
    }
}
