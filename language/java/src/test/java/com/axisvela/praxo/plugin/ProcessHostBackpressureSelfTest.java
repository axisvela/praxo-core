package com.axisvela.praxo.plugin;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Path;
import java.time.Duration;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

public final class ProcessHostBackpressureSelfTest {
    public static void main(String[] args) throws Exception {
        requestWriteIsBounded();
        cancelWriteCannotDelayTermination();
        startupWriteIsBounded();
        System.out.println("process host backpressure ok");
    }

    private static ProcessHost.Config config(String mode) {
        ProcessHost.Config config = new ProcessHost.Config("backpressure",
                System.getenv().getOrDefault("PYTHON", "python"));
        config.args = List.of(Path.of("tests/fixtures/process_plugin.py").toAbsolutePath().toString(),
                mode);
        config.startTimeout = Duration.ofSeconds(5);
        config.invokeTimeout = Duration.ofMillis(200);
        return config;
    }

    private static void requestWriteIsBounded() throws Exception {
        try (ProcessHost host = new ProcessHost(config("unread"))) {
            host.start();
            Process process = process(host);
            timedOut(host, process, () -> host.invoke("tool", "large", new byte[2 << 20]));
        }
    }

    private static void cancelWriteCannotDelayTermination() throws Exception {
        try (ProcessHost host = new ProcessHost(config("block"))) {
            host.start();
            Process process = process(host);
            var field = ProcessHost.class.getDeclaredField("stdin");
            field.setAccessible(true);
            OutputStream stream = (OutputStream) field.get(host);
            CountDownLatch attempted = new CountDownLatch(1);
            CountDownLatch released = new CountDownLatch(1);
            field.set(host, new OutputStream() {
                private int writes;

                @Override
                public void write(int value) throws IOException {
                    stream.write(value);
                }

                @Override
                public void write(byte[] value) throws IOException {
                    if (++writes == 1) {
                        stream.write(value);
                        return;
                    }
                    attempted.countDown();
                    try {
                        stream.write(new byte[2 << 20]);
                    } finally {
                        released.countDown();
                    }
                }

                @Override
                public void flush() throws IOException {
                    stream.flush();
                }
            });
            timedOut(host, process, () -> host.invoke("tool", "block", new byte[0]));
            check(attempted.await(3, TimeUnit.SECONDS), "cancel was not attempted");
            check(released.await(3, TimeUnit.SECONDS), "blocked cancel writer was not released");
        }
    }

    private static void startupWriteIsBounded() throws Exception {
        ProcessHost.Config config = config("startup");
        config.pluginId = "x".repeat(2 << 20);
        config.startTimeout = Duration.ofMillis(200);
        try (ProcessHost host = new ProcessHost(config)) {
            FutureTask<Throwable> task = task(host::start);
            try {
                checkTimeout(task.get(5, TimeUnit.SECONDS));
                check(!host.isActive(), "startup timeout left host active");
            } catch (TimeoutException error) {
                Process process = process(host);
                if (process != null) {
                    process.destroyForcibly();
                }
                throw new AssertionError("startup write exceeded watchdog", error);
            }
        }
    }

    private static void timedOut(ProcessHost host, Process process, Action action) throws Exception {
        FutureTask<Throwable> task = task(action);
        try {
            checkTimeout(task.get(5, TimeUnit.SECONDS));
            check(!host.isActive(), "timeout left host active");
            check(!process.isAlive(), "timeout left child alive");
        } catch (TimeoutException error) {
            process.destroyForcibly();
            throw new AssertionError("timeout exceeded backpressure watchdog", error);
        }
    }

    @FunctionalInterface
    private interface Action {
        void run() throws Exception;
    }

    private static FutureTask<Throwable> task(Action action) {
        FutureTask<Throwable> task = new FutureTask<>(() -> {
            try {
                action.run();
                return new AssertionError("expected timeout");
            } catch (Throwable error) {
                return error;
            }
        });
        Thread.ofVirtual().start(task);
        return task;
    }

    private static Process process(ProcessHost host) throws Exception {
        var field = ProcessHost.class.getDeclaredField("process");
        field.setAccessible(true);
        return (Process) field.get(host);
    }

    private static void checkTimeout(Throwable error) {
        check(error instanceof ProcessHost.CallError call && call.code().equals("TIMEOUT"),
                "expected TIMEOUT: " + error);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
