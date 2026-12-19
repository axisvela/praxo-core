package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.ToolResult;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.StreamingModel;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import java.util.function.Function;

final class AgentTasks {
    interface Finisher<P, R, T> {
        T finish(P prepared, R result) throws Exception;
    }

    private AgentTasks() {
    }

    static Response generate(Request request, ExecutorService executor,
            AgentOptions options, List<Middleware.ModelMiddleware> middleware) throws Exception {
        Consumer<String> onDelta = options.onDelta;
        if (onDelta != null) {
            Consumer<String> original = onDelta;
            onDelta = delta -> {
                try {
                    original.accept(delta);
                } catch (RuntimeException error) {
                    if (options.legacy) {
                        throw error;
                    }
                    throw Agent.classifyStreamFailure(error);
                }
            };
        }
        final Consumer<String> streamCallback = onDelta;
        Middleware.ModelHandler handler = req -> {
            if (streamCallback != null
                    && options.model instanceof StreamingModel streaming) {
                return streaming.generateStream(req, streamCallback);
            }
            return options.model.generate(req);
        };
        for (int index = middleware.size() - 1; index >= 0; index--) {
            handler = middleware.get(index).apply(handler);
        }
        Middleware.ModelHandler finalHandler = handler;
        return await(executor.submit(ExecutionDeadline.wrap(
                () -> finalHandler.handle(request))), options.cancellation);
    }

    static void close(ExecutorService executor) {
        executor.shutdownNow();
        try {
            executor.awaitTermination(250, TimeUnit.MILLISECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        }
    }

    static <T> T await(Future<T> future, CancellationToken token) throws Exception {
        try {
            while (true) {
                if (future.isDone()) {
                    return getDone(future);
                }
                if (ExecutionDeadline.expired()) {
                    future.cancel(true);
                    throw PraxoException.deadlineExceeded();
                }
                if (Thread.currentThread().isInterrupted()
                        || (token != null && token.isCancelled())) {
                    future.cancel(true);
                    if (!future.isCancelled() && future.isDone()) {
                        return getDone(future);
                    }
                    throw PraxoException.aborted();
                }
                try {
                    return future.get(10, TimeUnit.MILLISECONDS);
                } catch (TimeoutException ignored) {
                }
            }
        } catch (InterruptedException error) {
            future.cancel(true);
            Thread.currentThread().interrupt();
            try {
                if (!future.isCancelled() && future.isDone()) {
                    return getDone(future);
                }
            } catch (Exception ignored) {
            }
            if (ExecutionDeadline.expired()) {
                throw PraxoException.deadlineExceeded();
            }
            throw PraxoException.aborted();
        } catch (ExecutionException error) {
            throw unwrap(error);
        } catch (CancellationException error) {
            if (ExecutionDeadline.expired()) {
                throw PraxoException.deadlineExceeded();
            }
            throw PraxoException.aborted();
        }
    }

    static <P, T> T single(P prepared, ExecutorService executor,
            CancellationToken token, Function<P, ToolResult> execute,
            Finisher<P, ToolResult, T> finish) throws Exception {
        AtomicBoolean began = new AtomicBoolean();
        AtomicReference<ToolResult> outcome = new AtomicReference<>();
        Future<ToolResult> future = executor.submit(ExecutionDeadline.wrap(() -> {
            if (Thread.currentThread().isInterrupted()
                    || ExecutionDeadline.expired()
                    || (token != null && token.isCancelled())) {
                return null;
            }
            began.set(true);
            try {
                ToolResult result = execute.apply(prepared);
                if (result != null) {
                    outcome.set(result);
                }
                return result;
            } catch (Throwable error) {
                ToolResult result = new ToolResult(null, error);
                outcome.set(result);
                return result;
            }
        }));
        boolean finishAttempted = false;
        try {
            ToolResult result = awaitOutcome(future, outcome, token);
            if (result == null) {
                throw PraxoException.aborted();
            }
            finishAttempted = true;
            return finish.finish(prepared, result);
        } catch (Exception error) {
            if (began.get() && !finishAttempted) {
                ToolResult observed = outcome.get();
                if (observed == null) {
                    observed = new ToolResult(null, outcomeUnknown());
                }
                try {
                    finish.finish(prepared, observed);
                } catch (Exception ignored) {
                }
            }
            throw error;
        }
    }

    static <P, T> List<T> parallel(List<P> prepared, int limit,
            ExecutorService executor, CancellationToken token,
            Function<P, ToolResult> execute, Finisher<P, ToolResult, T> finish) throws Exception {
        int count = prepared.size();
        List<T> out = new ArrayList<>();
        if (count == 0) {
            return out;
        }
        Semaphore permits = new Semaphore(Math.max(1, Math.min(limit, count)));
        List<Future<ToolResult>> futures = new ArrayList<>();
        List<AtomicBoolean> started = new ArrayList<>();
        List<AtomicReference<ToolResult>> results = new ArrayList<>();
        AtomicBoolean stopped = new AtomicBoolean();
        try {
            for (int index = 0; index < count; index++) {
                int slot = index;
                AtomicBoolean began = new AtomicBoolean();
                started.add(began);
                AtomicReference<ToolResult> resultRef = new AtomicReference<>();
                results.add(resultRef);
                futures.add(executor.submit(ExecutionDeadline.wrap(() -> {
                    boolean acquired = false;
                    try {
                        permits.acquire();
                        acquired = true;
                        if (stopped.get()
                                || Thread.currentThread().isInterrupted()
                                || ExecutionDeadline.expired()
                                || (token != null && token.isCancelled())) {
                            return null;
                        }
                        began.set(true);
                        ToolResult result = execute.apply(prepared.get(slot));
                        resultRef.set(result);
                        return result;
                    } catch (InterruptedException error) {
                        Thread.currentThread().interrupt();
                        if (began.get()) {
                            resultRef.compareAndSet(null,
                                    new ToolResult(null, error));
                        }
                        return null;
                    } catch (Throwable error) {
                        if (began.get()) {
                            resultRef.compareAndSet(null,
                                    new ToolResult(null, error));
                        }
                        return null;
                    } finally {
                        if (acquired) {
                            permits.release();
                        }
                    }
                })));
            }
            Exception firstError = null;
            for (int index = 0; index < count; index++) {
                P item = prepared.get(index);
                Future<ToolResult> future = futures.get(index);
                AtomicBoolean began = started.get(index);
                AtomicReference<ToolResult> resultRef = results.get(index);
                ToolResult result = null;
                boolean startedItem = began.get();
                try {
                    result = awaitOutcome(future, resultRef, token);
                    startedItem = began.get();
                } catch (Exception error) {
                    future.cancel(true);
                    startedItem = began.get();
                    if (startedItem) {
                        result = resultRef.get();
                        if (result == null) {
                            result = new ToolResult(null, outcomeUnknown());
                        }
                    }
                    if (firstError == null) {
                        firstError = error;
                        stopAndCancel(stopped, futures);
                    } else if (firstError != error) {
                        firstError.addSuppressed(error);
                    }
                }
                if (!startedItem || result == null) {
                    result = resultRef.get();
                    startedItem = began.get();
                    if (!startedItem || result == null) {
                        continue;
                    }
                }
                try {
                    out.add(finish.finish(item, result));
                } catch (Exception error) {
                    if (firstError == null) {
                        firstError = error;
                        stopAndCancel(stopped, futures);
                    } else if (firstError != error) {
                        firstError.addSuppressed(error);
                    }
                }
            }
            if (firstError != null) {
                throw firstError;
            }
            return out;
        } finally {
            stopped.set(true);
            for (Future<ToolResult> future : futures) {
                future.cancel(true);
            }
        }
    }

    private static ToolResult awaitOutcome(Future<ToolResult> future,
            AtomicReference<ToolResult> outcome, CancellationToken token)
            throws Exception {
        ToolResult stored = outcome.get();
        if (stored != null) {
            return stored;
        }
        try {
            ToolResult result = await(future, token);
            if (result != null) {
                return result;
            }
            return outcome.get();
        } catch (Exception error) {
            stored = outcome.get();
            if (stored != null) {
                return stored;
            }
            throw error;
        }
    }

    private static void stopAndCancel(AtomicBoolean stopped,
            List<Future<ToolResult>> futures) {
        stopped.set(true);
        for (Future<ToolResult> future : futures) {
            future.cancel(true);
        }
    }

    private static <T> T getDone(Future<T> future) throws Exception {
        try {
            return future.get();
        } catch (ExecutionException error) {
            throw unwrap(error);
        } catch (CancellationException error) {
            throw PraxoException.aborted();
        }
    }

    private static Exception unwrap(ExecutionException error) {
        Throwable cause = error.getCause();
        if (cause instanceof Exception exception) {
            return exception;
        }
        if (cause instanceof Error fatal) {
            throw fatal;
        }
        return new RuntimeException(cause);
    }

    private static Throwable outcomeUnknown() {
        return new PraxoException(
                "AGENT_ABORTED", "agent: tool execution outcome unknown");
    }
}
