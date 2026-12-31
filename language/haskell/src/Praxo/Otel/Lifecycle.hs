module Praxo.Otel.Lifecycle
    ( LifecycleOtelOptions(..)
    , defaultLifecycleOtelOptions
    , LifecycleOtel
    , LifecycleOtelStats(..)
    , newLifecycleOtel
    , lifecycleOtelObserver
    , flushLifecycleOtel
    , lifecycleOtelStats
    , lifecyclePropagation
    ) where

import Control.Concurrent.MVar (MVar, newMVar, withMVar)
import Control.Exception (SomeException, try)
import Data.IORef
import Data.List (foldl')
import qualified Data.Map.Strict as Map
import System.Timeout (timeout)
import Praxo.Agent (AgentError(..))
import Praxo.Json
import Praxo.Lifecycle
import Praxo.Otel
import PraxoCorrelation.Propagation (decodeObservation, validateTraceparent, validateTracestate)

data LifecycleOtelOptions = LifecycleOtelOptions
    { lifecycleTracesEndpoint :: String
    , lifecycleMetricsEndpoint :: String
    , lifecycleServiceName :: String
    , lifecycleQueueCapacity :: Int
    , lifecycleFlushMicros :: Int
    , lifecycleIncludeIds :: Bool
    , lifecycleRemoteParent :: Maybe String
    , lifecycleTracestate :: Maybe String
    , lifecycleLinks :: [String]
    } deriving (Eq, Show)

defaultLifecycleOtelOptions :: LifecycleOtelOptions
defaultLifecycleOtelOptions = LifecycleOtelOptions
    "http://127.0.0.1:4318/v1/traces" defaultOtelMetricsEndpoint
    "praxo-core" 256 1000000 False Nothing Nothing []

data LifecycleOtelStats = LifecycleOtelStats
    { lifecycleQueued :: Int
    , lifecycleDropped :: Int
    , lifecycleExported :: Int
    } deriving (Eq, Show)

data LifecycleOtel = LifecycleOtel LifecycleOtelOptions OtelTransport
    (IORef [LifecycleSpan]) (IORef LifecycleOtelStats) (MVar ())

newLifecycleOtel :: LifecycleOtelOptions -> OtelTransport -> IO (Either AgentError LifecycleOtel)
newLifecycleOtel options transport
    | lifecycleQueueCapacity options < 1 || lifecycleQueueCapacity options > 65536
        || lifecycleFlushMicros options < 1 || length (lifecycleLinks options) > 16
        || (lifecycleTracestate options /= Nothing && lifecycleRemoteParent options == Nothing) =
        pure (Left (AgentError "AGENT_INVALID_OPTIONS" "otel: invalid bounded export options"))
    | otherwise = case validate of
        Left _ -> pure (Left (AgentError "AGENT_CORRELATION_INVALID" "otel: invalid observation context"))
        Right () -> do
            queue <- newIORef []
            stats <- newIORef (LifecycleOtelStats 0 0 0)
            lock <- newMVar ()
            pure (Right (LifecycleOtel options transport queue stats lock))
  where
    validate = do
        mapM_ (validateTraceparent . JString) (maybe [] (:[]) (lifecycleRemoteParent options) ++ lifecycleLinks options)
        case lifecycleTracestate options of
            Nothing -> pure ()
            Just value -> do
                _ <- validateTracestate (JString value)
                pure ()
        pure ()

lifecycleOtelObserver :: LifecycleOtel -> LifecycleObserver
lifecycleOtelObserver (LifecycleOtel options _ queue stats _) = LifecycleObserver $ \value -> do
    accepted <- atomicModifyIORef' queue $ \items ->
        if length items >= lifecycleQueueCapacity options
            then (items, False)
            else (value:items, True)
    atomicModifyIORef' stats $ \valueStats ->
        (if accepted then valueStats { lifecycleQueued = lifecycleQueued valueStats + 1 }
            else valueStats { lifecycleDropped = lifecycleDropped valueStats + 1 }, ())

lifecycleOtelStats :: LifecycleOtel -> IO LifecycleOtelStats
lifecycleOtelStats (LifecycleOtel _ _ _ stats _) = readIORef stats

compactId :: String -> String
compactId = filter (/= '-')

spanId :: String -> String
spanId value = drop 16 (compactId value)

traceFor :: LifecycleOtelOptions -> LifecycleSpan -> String
traceFor options value = case lifecycleRemoteParent options of
    Just parent -> asString (field "traceId" (parsedParent parent))
    Nothing -> compactId (lifecycleTraceId value)

parsedParent :: String -> Json
parsedParent = either (const JNull) id . validateTraceparent . JString

lifecyclePropagation :: LifecycleOtel -> LifecycleSpan -> Either AgentError Json
lifecyclePropagation (LifecycleOtel options _ _ _ _) value =
    let flags = maybe "01" (asString . field "flags" . parsedParent) (lifecycleRemoteParent options)
        headers = JObject $
            [("traceparent", JString ("00-" ++ traceFor options value ++ "-" ++ spanId (lifecycleId value) ++ "-" ++ flags))]
            ++ maybe [] (\state -> [("tracestate", JString state)]) (lifecycleTracestate options)
    in case decodeObservation headers of
        Left _ -> Left (AgentError "AGENT_CORRELATION_INVALID" "otel: invalid propagation")
        Right _ -> Right headers

attribute :: String -> String -> Json
attribute key value = JObject [("key", JString key), ("value", JObject [("stringValue", JString value)])]

classification :: LifecycleSpan -> [(String, String)]
classification value =
    [ ("code", if lifecycleCode value `elem` known then lifecycleCode value else if null (lifecycleCode value) then "OK" else "EXECUTION_INTERNAL")
    , ("category", case lifecycleResult value of
        "completed" -> "success"
        "policy-denied" -> "authorization"
        "cancelled" -> "cancelled"
        "timeout" -> "timeout"
        _ -> "execution")
    , ("operation", if lifecycleName value `elem` names then lifecycleName value else "unknown")
    ]
  where
    known = ["AGENT_POLICY_DENIED", "AGENT_TOOL_NOT_ALLOWED", "AGENT_APPROVAL_DENIED",
        "AGENT_CANCELLED", "AGENT_ABORTED", "AGENT_DEADLINE_EXCEEDED", "EXECUTION_TIMEOUT",
        "EXECUTION_INTERNAL", "PROVIDER_HTTP", "PROVIDER_RESPONSE", "AGENT_MAX_STEPS", "AGENT_MAX_TOKENS"]
    names = ["agent.run", "policy.evaluate", "model.generate", "model.attempt", "tool.invoke", "tool.attempt"]

spanJson :: LifecycleOtelOptions -> LifecycleSpan -> Json
spanJson options value = JObject $
    [ ("traceId", JString (traceFor options value))
    , ("spanId", JString (spanId (lifecycleId value)))
    , ("name", JString (lifecycleName value))
    , ("kind", JNumber 1)
    , ("startTimeUnixNano", JString (show (lifecycleStart value)))
    , ("endTimeUnixNano", JString (show (lifecycleEnd value)))
    , ("attributes", JArray (attribute "praxo.outcome" (lifecycleResult value) : attrs))
    , ("status", JObject [("code", JNumber status)])
    , ("links", JArray [JObject [("traceId", field "traceId" parsed), ("spanId", field "spanId" parsed)]
        | parent <- lifecycleLinks options, let parsed = parsedParent parent])
    ] ++ parentField ++ maybe [] (\state -> [("traceState", JString state)]) (lifecycleTracestate options)
  where
    attrs = map (uncurry attribute) (classification value) ++
        if lifecycleIncludeIds options then
            [attribute key identity | (key, identity) <-
                [("praxo.run.id", lifecycleRunId value), ("praxo.action.id", lifecycleActionId value),
                 ("praxo.attempt.id", lifecycleAttemptId value)], not (null identity)]
        else []
    parentField
        | not (null (lifecycleParentId value)) = [("parentSpanId", JString (spanId (lifecycleParentId value)))]
        | Just parent <- lifecycleRemoteParent options = [("parentSpanId", field "spanId" (parsedParent parent))]
        | otherwise = []
    status = case lifecycleResult value of
        "completed" -> 1
        result | result `elem` ["failed", "timeout"] -> 2
        _ -> 0

resource :: LifecycleOtelOptions -> Json
resource options = JObject [("attributes", JArray [attribute "service.name" (take 256 (lifecycleServiceName options))])]

traces :: LifecycleOtelOptions -> [LifecycleSpan] -> Json
traces options values = JObject [("resourceSpans", JArray [JObject
    [("resource", resource options), ("scopeSpans", JArray [JObject
        [("scope", JObject [("name", JString "praxo-core.lifecycle-v1")]),
         ("spans", JArray (map (spanJson options) values))]])]])]

metrics :: LifecycleOtelOptions -> [LifecycleSpan] -> Json
metrics options values = JObject [("resourceMetrics", JArray [JObject
    [("resource", resource options), ("scopeMetrics", JArray [JObject
        [("scope", JObject [("name", JString "praxo-core.lifecycle-v1")]),
         ("metrics", JArray [counter "praxo.execution.runs" runs,
            duration runs, counter "praxo.execution.attempts" attempts])]])]])]
  where
    runs = filter ((== "agent.run") . lifecycleName) values
    attempts = filter ((`elem` ["model.attempt", "tool.attempt"]) . lifecycleName) values
    groups items = Map.toList (foldl' (\acc value -> Map.insertWith (++) (classification value) [value] acc) Map.empty items)
    base labels items =
        [("attributes", JArray (map (uncurry attribute) labels)),
         ("startTimeUnixNano", JString (show (minimum (map lifecycleStart items)))),
         ("timeUnixNano", JString (show (maximum (map lifecycleEnd items))))]
    counter name items = JObject [("name", JString name), ("sum", JObject
        [("aggregationTemporality", JNumber 1), ("isMonotonic", JBool True),
         ("dataPoints", JArray [JObject (base labels group ++ [("asInt", JString (show (length group)))])
            | (labels, group) <- groups items])])]
    duration items = JObject [("name", JString "praxo.execution.run.duration"), ("unit", JString "s"),
        ("histogram", JObject [("aggregationTemporality", JNumber 1),
            ("dataPoints", JArray [JObject (base labels group ++
                [("count", JString (show (length group))),
                 ("sum", JNumber (sum [fromInteger (lifecycleEnd value - lifecycleStart value) / 1000000000 | value <- group])),
                 ("bucketCounts", JArray [JString (show (length group))]), ("explicitBounds", JArray [])])
                | (labels, group) <- groups items])])]

flushLifecycleOtel :: LifecycleOtel -> IO (Either AgentError ())
flushLifecycleOtel (LifecycleOtel options transport queue stats lock) = do
    result <- timeout (lifecycleFlushMicros options) $ withMVar lock $ \_ -> do
        values <- atomicModifyIORef' queue (\items -> ([], reverse items))
        atomicModifyIORef' stats (\value -> (value { lifecycleQueued = lifecycleQueued value - length values }, ()))
        if null values then pure (Right ()) else do
            exported <- try (send (lifecycleTracesEndpoint options) (traces options values)
                >>= \first -> case first of
                    Left err -> pure (Left err)
                    Right () -> send (lifecycleMetricsEndpoint options) (metrics options values))
                :: IO (Either SomeException (Either AgentError ()))
            let outcome = either (const (Left exportError)) id exported
            atomicModifyIORef' stats (\value -> (case outcome of
                Right () -> value { lifecycleExported = lifecycleExported value + length values }
                Left _ -> value { lifecycleDropped = lifecycleDropped value + length values }, ()))
            pure outcome
    pure (maybe (Left (AgentError "OTEL_EXPORT_TIMEOUT" "otel: flush deadline exceeded")) id result)
  where
    exportError = AgentError "OTEL_EXPORT" "otel: export failed"
    send endpoint payload = case encodeJson payload of
        Left _ -> pure (Left exportError)
        Right body -> do
            response <- sendOtel transport (OtelRequest "POST" endpoint [("content-type", "application/json")] body)
            pure $ case response of
                Right value | otelStatus value >= 200 && otelStatus value < 300 -> Right ()
                _ -> Left exportError
