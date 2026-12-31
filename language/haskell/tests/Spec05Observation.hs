module Spec05Observation (runSpec05Observation) where

import Control.Concurrent (forkIO, newEmptyMVar, putMVar, takeMVar, threadDelay, killThread)
import Control.Exception (SomeException, finally, try)
import Control.Monad (unless, void)
import Data.Either (isLeft, isRight)
import Data.IORef
import Data.List (isInfixOf, nub)
import qualified Praxo.Agent as A
import Praxo.Json
import Praxo.Lifecycle
import Praxo.Otel
import Praxo.Otel.Lifecycle
import Spec04Support (agentBase04)

check :: String -> Bool -> IO ()
check label condition = unless condition (fail ("lifecycle-v1: " ++ label))

capture :: (LifecycleObserver -> IO a) -> IO (a, [LifecycleSpan])
capture action = do
    values <- newIORef []
    result <- action (LifecycleObserver (\value -> modifyIORef' values (++ [value])))
    spans <- readIORef values
    pure (result, spans)

base :: A.AgentOptions
base = agentBase04
    (\_ -> pure (Right (A.Response "private-output" [] 0 0)))
    (\_ -> pure (Right JNull))
    (\_ -> pure (Right ()))

run :: A.AgentOptions -> IO (Either A.AgentError A.RunResult)
run options = A.runAgent options [] "private-prompt"

named :: String -> [LifecycleSpan] -> [LifecycleSpan]
named name = filter ((== name) . lifecycleName)

runSpec05Observation :: IO ()
runSpec05Observation = do
    (result, spans) <- capture $ \observer -> withLifecycleObserver observer $
        run base { A.policy = Just (const True) }
    check "native success" (isRight result)
    check "run/action/attempt/policy" (length spans == 4 &&
        all (\name -> length (named name spans) == 1) ["agent.run", "model.generate", "model.attempt", "policy.evaluate"])
    check "positive measured duration" (all (\value -> lifecycleEnd value >= lifecycleStart value) spans &&
        any (\value -> lifecycleEnd value > lifecycleStart value) spans)
    check "unique span identity" (length (nub (map lifecycleId spans)) == length spans)
    let [runSpan] = named "agent.run" spans
        [model] = named "model.generate" spans
        [attempt] = named "model.attempt" spans
    check "native topology" (lifecycleParentId model == lifecycleId runSpan &&
        lifecycleParentId attempt == lifecycleId model && lifecycleActionId attempt == lifecycleActionId model &&
        not (null (lifecycleAttemptId attempt)) && null (lifecycleAttemptId model))
    check "trace inheritance" (all ((== lifecycleTraceId runSpan) . lifecycleTraceId) spans)
    (denied, deniedSpans) <- capture $ \observer -> withLifecycleObserver observer $
        run base { A.policy = Just (const False) }
    check "policy denies without attempt" (isLeft denied && null (named "model.attempt" deniedSpans) &&
        all ((== "policy-denied") . lifecycleResult) deniedSpans)
    (_, retried) <- capture $ \observer -> withLifecycleObserver observer $ run base
        { A.generate = \_ -> do
            _ <- providerAttempt A.errorCode (pure (Left (A.AgentError "PROVIDER_HTTP" "private-body") :: Either A.AgentError A.Response))
            providerAttempt A.errorCode (pure (Right (A.Response "ok" [] 0 0))) }
    check "provider retries are sibling attempts" (length (named "model.attempt" retried) == 2 &&
        length (nub (map lifecycleParentId (named "model.attempt" retried))) == 1 &&
        length (nub (map lifecycleAttemptId (named "model.attempt" retried))) == 2)
    batches <- newIORef (0 :: Int)
    invoked <- newIORef []
    let batch = base { A.generate = \_ -> do
            count <- atomicModifyIORef' batches (\value -> (value + 1, value))
            pure (Right (A.Response "" (if count == 0 then
                [A.ToolCall "1" "first" JNull, A.ToolCall "2" "second" JNull] else []) 0 0))
        , A.invoke = \call -> do
            modifyIORef' invoked (++ [A.toolCallName call])
            pure (if A.toolCallName call == "first" then Left (A.AgentError "TOOL_FAILED" "secret-error") else Right JNull) }
    (batchResult, batchSpans) <- capture $ \observer -> withLifecycleObserver observer (run batch)
    calls <- readIORef invoked
    check "failed batch drains and closes" (isLeft batchResult && calls == ["first", "second"] &&
        length (named "tool.invoke" batchSpans) == 2 && length (named "tool.attempt" batchSpans) == 2)
    (_, scoped) <- capture $ \observer -> withLifecycleObserver observer $
        run batch { A.allowedTools = ["not-allowed"] }
    check "scope denies before dispatch" (null (named "tool.attempt" scoped))
    (timed, timedSpans) <- capture $ \observer -> withLifecycleObserver observer $
        run base { A.deadline = Just 0.001,
            A.generate = \_ -> threadDelay 10000 >> pure (Right (A.Response "" [] 0 0)) }
    check "timeout closes attempt/action/run" (isLeft timed &&
        all ((== "timeout") . lifecycleResult) timedSpans)
    (_, thrown) <- capture $ \observer -> withLifecycleObserver observer $
        (try (run base { A.generate = \_ -> ioError (userError "secret-exception") })
            :: IO (Either SomeException (Either A.AgentError A.RunResult)))
    check "exceptions close scopes" (length thrown == 3 && all ((== "failed") . lifecycleResult) thrown)
    isolated <- withLifecycleObserver (LifecycleObserver (\_ -> ioError (userError "observer"))) (run base)
    check "observer failure isolated" (isRight isolated)
    current <- currentLifecycleSpan
    check "context restored" (current == Nothing)
    cancellationTest
    adapterTests spans
    putStrLn "SPEC05-HASKELL-LIFECYCLE-PASS"

cancellationTest :: IO ()
cancellationTest = do
    values <- newIORef []
    entered <- newEmptyMVar
    done <- newEmptyMVar
    thread <- forkIO $ void (withLifecycleObserver (LifecycleObserver (\value -> modifyIORef' values (++ [value]))) $
        run base { A.generate = \_ -> putMVar entered () >> threadDelay 10000000 >>
            pure (Right (A.Response "" [] 0 0)) }) `finally` putMVar done ()
    takeMVar entered
    killThread thread
    takeMVar done
    spans <- readIORef values
    check "async cancellation closes all" (length spans == 3 && all ((== "cancelled") . lifecycleResult) spans)

adapterTests :: [LifecycleSpan] -> IO ()
adapterTests spans = do
    requests <- newIORef []
    let transport = OtelTransport $ \request -> do
            modifyIORef' requests (++ [request])
            pure (Right (OtelResponse 200 ""))
        parent = "00-1234567890abcdef1234567890abcdef-1234567890abcdef-01"
        link = "00-abcdef1234567890abcdef1234567890-abcdef1234567890-00"
        options = defaultLifecycleOtelOptions { lifecycleRemoteParent = Just parent,
            lifecycleTracestate = Just "vendor=value", lifecycleLinks = [link] }
    Right adapter <- newLifecycleOtel options transport
    mapM_ (observeLifecycle (lifecycleOtelObserver adapter)) spans
    before <- readIORef requests
    check "nonblocking explicit queue" (null before)
    flushed <- flushLifecycleOtel adapter
    sent <- readIORef requests
    check "flush sends OTLP traces and metrics" (isRight flushed && length sent == 2)
    let [traceRequest, metricRequest] = sent
        body = otelBody traceRequest
        metricBody = otelBody metricRequest
    check "default privacy" (not (any (`isInfixOf` body)
        ["private-prompt", "private-output", "secret-error", "praxo.run.id", "praxo.action.id", "praxo.attempt.id"]))
    check "bounded metric identities absent" (not ("praxo.run.id" `isInfixOf` metricBody) &&
        all (`isInfixOf` metricBody) ["praxo.execution.runs", "praxo.execution.run.duration", "praxo.execution.attempts"])
    let Right payload = parseJson body
        exported = asArray (field "spans" (head (asArray (field "scopeSpans" (head (asArray (field "resourceSpans" payload)))))))
        roots = filter ((== JString "agent.run") . field "name") exported
    check "remote parent and trace" (all ((== JString "1234567890abcdef1234567890abcdef") . field "traceId") exported &&
        all ((== JString "1234567890abcdef") . field "parentSpanId") roots)
    check "causal links" (all ((== 1) . length . asArray . field "links") exported)
    check "OTLP span ids unique" (length (nub (map (field "spanId") exported)) == length exported)
    check "strict outgoing propagation" (case lifecyclePropagation adapter (head spans) of Right _ -> True; _ -> False)
    rejected <- newLifecycleOtel options { lifecycleRemoteParent = Just (map upper parent) } transport
    check "reject uppercase W3C" (isLeft rejected)
    zeros <- newLifecycleOtel options { lifecycleRemoteParent = Just ("00-" ++ replicate 32 '0' ++ "-1234567890abcdef-01") } transport
    check "reject zero W3C" (isLeft zeros)
    duplicate <- newLifecycleOtel options { lifecycleTracestate = Just "vendor=1,vendor=2" } transport
    check "reject duplicate tracestate" (isLeft duplicate)
    tooMany <- newLifecycleOtel options { lifecycleLinks = replicate 17 link } transport
    check "bound propagation links" (isLeft tooMany)
    Right bounded <- newLifecycleOtel defaultLifecycleOtelOptions { lifecycleQueueCapacity = 1 } transport
    mapM_ (observeLifecycle (lifecycleOtelObserver bounded)) spans
    stats <- lifecycleOtelStats bounded
    check "bounded queue drops" (lifecycleQueued stats == 1 && lifecycleDropped stats == length spans - 1)
    Right opted <- newLifecycleOtel defaultLifecycleOtelOptions { lifecycleIncludeIds = True } transport
    mapM_ (observeLifecycle (lifecycleOtelObserver opted)) spans
    _ <- flushLifecycleOtel opted
    optedRequests <- readIORef requests
    check "ID opt in" (any (isInfixOf "praxo.run.id" . otelBody) (drop 2 optedRequests))
    Right slow <- newLifecycleOtel defaultLifecycleOtelOptions { lifecycleFlushMicros = 1000 }
        (OtelTransport (\_ -> threadDelay 1000000 >> pure (Right (OtelResponse 200 ""))))
    observeLifecycle (lifecycleOtelObserver slow) (head spans)
    slowResult <- flushLifecycleOtel slow
    check "bounded flush timeout" (isLeft slowResult)
    Right broken <- newLifecycleOtel defaultLifecycleOtelOptions
        (OtelTransport (\_ -> ioError (userError "private-transport")))
    observeLifecycle (lifecycleOtelObserver broken) (head spans)
    brokenResult <- flushLifecycleOtel broken
    check "export exception bounded" (case brokenResult of Left err -> A.errorMessage err == "otel: export failed"; _ -> False)
  where
    upper c | c >= 'a' && c <= 'f' = toEnum (fromEnum c - 32)
            | otherwise = c
