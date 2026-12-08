package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.ToolResult;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.StreamingModel;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Function;

final class AgentTasks {
    interface Finisher<P, R, T> {
        T finish(P prepared, R result) throws Exception;
    }

    private AgentTasks() {
    }

    static Response generate(Request request, ExecutorService executor,
            AgentOptions options, List<Middleware.ModelMiddleware> middleware) throws Exception {
        Middleware.ModelHandler handler = req -> {
            if (options.onDelta != null
                    && options.model instanceof StreamingModel streaming) {
                return streaming.generateStream(req, options.onDelta);
            }
            return options.model.generate(req);
        };
        for (int index = middleware.size() - 1; index >= 0; index--) {
            handler = middleware.get(index).apply(handler);
        }
        Middleware.ModelHandler finalHandler = handler;
        return await(executor.submit(() -> finalHandler.handle(request)), options.cancellation);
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
                if (Thread.currentThread().isInterrupted()
                        || (token != null && token.isCancelled())) {
                    future.cancel(true);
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
            throw PraxoException.aborted();
        } catch (ExecutionException error) {
            Throwable cause = error.getCause();
            if (cause instanceof Exception exception) {
                throw exception;
            }
            if (cause instanceof Error fatal) {
                throw fatal;
            }
            throw new RuntimeException(cause);
        }
    }

    static <P, T> List<T> parallel(List<P> prepared, int limit,
            ExecutorService executor, CancellationToken token,
            Function<P, ToolResult> execute, Finisher<P, ToolResult, T> finish) throws Exception {
        Semaphore permits = new Semaphore(Math.min(limit, prepared.size()));
        List<Future<ToolResult>> futures = new ArrayList<>();
        List<AtomicBoolean> started = new ArrayList<>();
        AtomicBoolean stopped = new AtomicBoolean();
        try {
            for (P item : prepared) {
                AtomicBoolean began = new AtomicBoolean();
                started.add(began);
                futures.add(executor.submit(() -> {
                    permits.acquire();
                    try {
                        if (stopped.get() || Thread.currentThread().isInterrupted()
                                || (token != null && token.isCancelled())) {
                            throw PraxoException.aborted();
                        }
                        began.set(true);
                        return execute.apply(item);
                    } finally {
                        permits.release();
                    }
                }));
            }
            List<T> out = new ArrayList<>();
            Exception firstError = null;
            for (int index = 0; index < prepared.size(); index++) {
                Future<ToolResult> future = futures.get(index);
                try {
                    out.add(finish.finish(prepared.get(index),
                            await(future, token)));
                } catch (Exception error) {
                    if (firstError == null) {
                        firstError = error;
                        stopped.set(true);
                        for (Future<ToolResult> item : futures) {
                            item.cancel(true);
                        }
                    }
                    if (started.get(index).get() && future.isCancelled()) {
                        try {
                            finish.finish(prepared.get(index),
                                    new ToolResult(null, PraxoException.aborted()));
                        } catch (Exception ignored) {
                        }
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
}
