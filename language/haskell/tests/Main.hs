module Main (main) where

import Control.Concurrent (forkIO, newEmptyMVar, putMVar, takeMVar, threadDelay)
import Control.Exception (IOException, SomeException, displayException, evaluate, throwIO, toException, try)
import Control.Monad (forM_, unless)
import Data.Either (isLeft, isRight)
import Data.List (isInfixOf)
import Data.Ratio ((%))
import Data.IORef
import qualified Praxo.Agent as A
import qualified Praxo.Candidate.Errors as CE
import qualified Praxo.Candidate.Options as CO
import qualified Praxo.Candidate.Runner as CR
import qualified Praxo.Execution as EX
import Praxo.Json
import Praxo.JsonSchema
import Praxo.Middleware
import qualified Praxo.OpenAICompatible as O
import qualified Praxo.Anthropic as An
import qualified Praxo.Gemini as G
import qualified Praxo.Harmovela as H
import qualified Praxo.Mcp as M
import qualified Praxo.Otel as Ot
import qualified Praxo.Retriever as R
import qualified Praxo.Delegation as D
import qualified Praxo.PortableConfig as PC
import qualified Praxo.PortableConfig.Assembly as PA
import Praxo.Pattern
import Praxo.Plugin
import qualified Praxo.PluginProcess as PP
import qualified PluginBoundaryTest
import qualified Spec04Governance
import qualified Spec04Configuration
import qualified Spec04Lifecycle
import qualified Spec04Delegation
import qualified Spec04DelegationAgent
import qualified Spec05Correlation
import qualified Spec05Observation
import Praxo.Runtime
import Praxo.ToolCall
import Praxo.Wire
import System.Directory (createDirectory, createDirectoryLink, createFileLink, doesFileExist, findExecutable, getTemporaryDirectory, removeFile, removePathForcibly)
import System.FilePath ((</>))
import System.Info (os)
import System.IO (hClose, openTempFile)
import System.IO.Unsafe (unsafePerformIO)

main :: IO ()
main = do
    Spec05Observation.runSpec05Observation
    agentTests
    correlationTests
    streamTests
    candidateTests
    candidateCorrelationTests
    candidateToolBindingTest
    executionContractTests
    executionRuntimeTests
    hitlTests
    runtimeTests
    policySymlinkTest
    middlewareTests
    adapterTests
    providerTests
    harmovelaTests
    mcpTests
    portableConfigTests
    Spec04Governance.runSpec04Governance
    Spec04Configuration.runSpec04Configuration
    Spec04Lifecycle.runSpec04Lifecycle
    Spec04Delegation.runSpec04Delegation
    Spec04DelegationAgent.runSpec04DelegationAgent
    seamTests
    pluginProcessTests
    PluginBoundaryTest.run
    assert "contract version" (specVersion == "0.5.0" && sdkVersion == "0.24.0")
    forM_ ["", "01", "1.", "+1", "NaN", "1e", "[1,]", "{\"a\":1,}", "{}{}", "\"\\q\"", "\"\\ud800\"", "\"\\udc00\"", "\"\\ud800\\u0041\"", "\"line\nbreak\"", "true garbage"] $ \raw ->
        assert ("invalid JSON " ++ show raw) (isLeft (parseJson raw))
    assert "unicode escape" (parseJson "\"\\u00e9\\ud83d\\ude00\"" == Right (JString "\x00e9\x1f600"))
    assert "raw Unicode" (parseJson "\"\x00e9\"" == Right (JString "\x00e9"))
    assert "exact numeric equality" (equalJson (json "1.00e2") (JNumber 100))
    assert "object ordering" (equalJson (json "{\"b\":2,\"a\":1}") (json "{\"a\":1,\"b\":2}"))
    assert "duplicate keys use last value" (equalJson (json "{\"a\":1,\"a\":2}") (json "{\"a\":2}"))
    assert "JSON round trip" ((encodeJson (JString "quote\" slash\\ null\0 \x1f600") >>= parseJson) == Right (JString "quote\" slash\\ null\0 \x1f600"))
    assert "non-decimal rational" (isLeft (encodeJson (JNumber (1 % 3))))
    assert "surrogate output rejected" (isLeft (encodeJson (JString ['\xD800'])))
    assert "JSON depth bounded" (isLeft (parseJson (replicate 66 '[' ++ "0" ++ replicate 66 ']')))
    assert "numeric exponent bounded" (isLeft (parseJson "1e99999"))
    assert "input size bounded" (isLeft (parseJson (replicate 1048577 ' ')))
    assert "toolcall governance metadata" (case parseToolCall "{\"name\":\"echo\",\"input\":{},\"idempotency_key\":\"k\"}" of
        Just call -> lookup "idempotency_key" (callMetadata call) == Just "k"
        _ -> False)
    assert "toolcall rejects array input" (parseToolCall "{\"name\":\"echo\",\"input\":[]}" == Nothing)
    assert "toolcall plain line must be dotted" (parseToolCall "echo {}" == Nothing)
    assert "toolcall empty name rejected" (parseToolCall "{\"name\":\"\",\"input\":{}}" == Nothing)
    assert "toolcall input bounded" (parseToolCall (replicate 262145 '<') == Nothing)
    assert "unterminated markup is preserved" (stripToolCallMarkup "abc<not a block" == "abc<not a block")
    assert "toolcall last block wins" (fmap callName (parseToolCall "<a.one>{}</a.one><b.two>{}</b.two>") == Just "b.two")
    assert "invalid final toolcall cannot invoke an earlier call" (parseToolCall "<a.one>{}</a.one><b.two>{bad}</b.two>" == Nothing)
    assert "typed governance metadata rejected" (parseToolCall "{\"name\":\"echo\",\"input\":{},\"risk\":42}" == Nothing)
    assert "invalid markup is not stripped" (stripToolCallMarkup "before<tool_call bogus>{}</tool_call>after" == "before<tool_call bogus>{}</tool_call>after")
    assert "markup text preserved" (stripToolCallMarkup "before<a.one>{}</a.one>after" == "beforeafter")
    assert "integer rejects fraction" (not (null (validation "{\"type\":\"integer\"}" "1.5")))
    assert "array item path" (map errorPath (validation "{\"type\":\"array\",\"items\":{\"type\":\"string\"}}" "[1]") == ["$[0]"])
    assert "numeric minimum" (not (null (validation "{\"type\":\"number\",\"minimum\":2}" "1")))
    assert "zero bound compatibility" (null (validation "{\"type\":\"number\",\"minimum\":0}" "-1"))
    assert "enum numeric equality" (null (validation "{\"enum\":[1]}" "1.0"))
    assert "optional missing property" (null (validation "{\"properties\":{\"a\":{\"type\":\"string\"}}}" "{}"))
    assert "pattern range" (matchPattern "^[a-z]+[0-9]?$" "abc2" == Right True)
    assert "pattern substring" (matchPattern "ab" "xxabyy" == Right True)
    assert "pattern start anchor" (matchPattern "^ab" "xxab" == Right False)
    assert "pattern negated class" (matchPattern "^[^0-9]+$" "abc" == Right True)
    assert "pattern escaped digit" (matchPattern "^\\d+$" "123" == Right True)
    assert "pattern unicode literal" (matchPattern "^é$" "é" == Right True)
    assert "pattern bounded work" (isLeft (matchPattern "a*" (replicate 10000 'a')))
    assert "schema surfaces unsupported pattern" (isLeft (validateSchema (json "{\"type\":\"string\",\"pattern\":\"(?=a)\"}") (JString "a")))
    patternTests
    assert "schema rejects non-object" (isLeft (validateSchema JNull JNull))
    let untypedEnum = json "{\"enum\":[\"a\",null,{\"x\":1},[1]]}"
    assert "schema untyped enum string" (either (const False) null (validateSchema untypedEnum (JString "a")))
    assert "schema untyped enum null" (either (const False) null (validateSchema untypedEnum JNull))
    assert "schema untyped enum object" (either (const False) null (validateSchema untypedEnum (json "{\"x\":1.0}")))
    assert "schema untyped enum array" (either (const False) null (validateSchema untypedEnum (json "[1.0]")))
    assert "schema untyped enum reject" (either (const False) (not . null) (validateSchema untypedEnum (JString "b")))
    assert "schema untyped ignores constraints" (either (const False) null (validateSchema (json "{\"minLength\":5}") (JString "a")))
    assert "schema empty enum unset" (either (const False) null (validateSchema (json "{\"enum\":[]}") (JString "b")))
    assert "schema numeric enum equality" (either (const False) null (validateSchema (json "{\"type\":\"number\",\"enum\":[1]}") (JNumber 1)))
    assert "schema object enum" (either (const False) null (validateSchema (json "{\"type\":\"object\",\"enum\":[{\"x\":1}]}") (json "{\"x\":1.0}")))
    assert "schema unknown type rejects null" (either (const False) (not . null) (validateSchema (json "{\"type\":\"null\"}") JNull))
    forM_ ["{\"type\":42}", "{\"required\":true}", "{\"properties\":[]}", "{\"items\":false}", "{\"minimum\":\"x\"}", "{\"minLength\":-1}", "{\"properties\":{\"absent\":{\"type\":42}}}"] $ \definition ->
        assert "schema rejects malformed declarations" (isLeft (validateSchema (json definition) JNull))
    let base = json "{\"schemaVersion\":1,\"id\":\"com.example.echo\",\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\",\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},\"protocol\":\"jsonrpc-2\",\"capabilities\":[],\"permissions\":{},\"limits\":{},\"health\":{},\"isolation\":\"process\"}"
    assert "valid process manifest" (validateManifest base == Right ())
    assert "duplicate manifest fields rejected" (isLeft (validateManifest (JObject (("id", JString "com.example.echo") : asObject base))))
    forM_ [("extra", JBool True), ("id", JString "Bad.ID"), ("version", JString "01.0.0"), ("protocol", JString "v1"),
           ("capabilities", JArray [JString "x", JString "x"]), ("capabilities", JArray [JString ""]),
           ("limits", JObject [("memoryMB", JNumber (-1))]), ("limits", JObject [("unknown", JNumber 1)]),
           ("entrypoint", JObject [("type", JString "process")]), ("isolation", JString "wasm"),
           ("health", JObject [("intervalMs", JNumber 10)]), ("sbom", JString "../secret"),
           ("signature", JObject [("algorithm", JString "ed25519")]),
           ("permissions", JObject [("network", JArray [JObject [("host", JString "example.com"), ("port", JNumber 65536)]])])] $ \(key, value) ->
        assert ("invalid manifest " ++ key) (isLeft (validateManifest (set key value base)))
    assert "manifest trailing data" (isLeft (parseManifest "{} {}"))
    putStrLn "Haskell Core regression tests passed"

agentTests :: IO ()
agentTests = do
    events <- newIORef []
    requests <- newIORef []
    calls <- newIORef (0 :: Int)
    let call = A.ToolCall "id" "echo" (JObject [("x", JNumber 1)])
        sink name = modifyIORef' events (++ [name]) >> pure (Right ())
        model messages = do
            modifyIORef' requests (++ [messages])
            n <- readIORef calls
            pure (Right (if n == 0 then A.Response "" [call] 2 1 else A.Response "done" [] 1 1))
        tool _ = modifyIORef' calls (+1) >> pure (Right JNull)
        options = A.AgentOptions model tool sink 2 5 Nothing [] False False "run-test" "session-test" [] Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
    result <- A.runAgent options [] "hello"
    assert "agent success and usage" (case result of Right r -> A.runSteps r == 2 && A.runInputTokens r == 3 && A.runOutputTokens r == 2; _ -> False)
    history <- readIORef requests
    assert "agent tool history" (case history of [_, [user, assistant, toolMessage]] -> A.messageRole user == "user" && A.messageToolCalls assistant == [call] && A.messageToolCallId toolMessage == "id" && A.messageContent toolMessage == "null"; _ -> False)
    recorded <- readIORef events
    assert "agent event order" (recorded == ["run.started", "tool.call", "run.completed"])
    let failure = A.AgentError "CUSTOM" "failure"
        checkFailure label opts expectedEvents = do
            writeIORef events []
            actual <- A.runAgent opts [] "x"
            recordedEvents <- readIORef events
            assert label (actual == Left failure && recordedEvents == expectedEvents)
    checkFailure "model error" (options { A.generate = \_ -> pure (Left failure) }) ["run.started", "run.failed"]
    checkFailure "tool error" (options { A.generate = \_ -> pure (Right (A.Response "" [call] 0 0)), A.invoke = \_ -> pure (Left failure) }) ["run.started", "tool.call", "run.failed"]
    let badSink name = sink name >> pure (if name == "tool.call" then Left failure else Right ())
    checkFailure "event error" (options { A.generate = \_ -> pure (Right (A.Response "" [call] 0 0)), A.emit = badSink }) ["run.started", "tool.call", "run.failed"]
    writeIORef events []
    started <- A.runAgent (options { A.emit = \name -> sink name >> pure (Left failure) }) [] "x"
    startedEvents <- readIORef events
    assert "started event error" (started == Left failure && startedEvents == ["run.started"])
    let completedSink name = sink name >> pure (if name == "run.completed" || name == "run.failed" then Left failure else Right ())
    checkFailure "completion event error" (options { A.generate = \_ -> pure (Right (A.Response "done" [] 0 0)), A.emit = completedSink }) ["run.started", "run.completed", "run.failed"]
    let failedSink name = sink name >> pure (if name == "run.failed" then Left (A.AgentError "SINK" "sink failure") else Right ())
    checkFailure "failure event preserves original error" (options { A.generate = \_ -> pure (Left failure), A.emit = failedSink }) ["run.started", "run.failed"]
    writeIORef events []
    budget <- A.runAgent (options { A.generate = \_ -> pure (Right (A.Response "x" [] 3 3)) }) [] "x"
    assert "input and output token budget" (case budget of Left err -> A.errorCode err == "AGENT_MAX_TOKENS"; _ -> False)
    let invalidUsage = Left (A.AgentError "AGENT_INVALID_USAGE" "agent: token usage must be non-negative")
    forM_ [("negative input", -1, 2), ("negative output", 2, -1)] $ \(label, input, output) -> do
        writeIORef events []
        writeIORef calls 0
        invalid <- A.runAgent (options { A.maxTokens = 0, A.generate = \_ -> pure (Right (A.Response "" [call] input output)) }) [] "x"
        invalidEvents <- readIORef events
        invalidCalls <- readIORef calls
        assert label (invalid == invalidUsage && invalidEvents == ["run.started", "run.failed"] && invalidCalls == 0)
    writeIORef events []
    writeIORef calls 0
    offset <- A.runAgent (options { A.generate = \_ -> do
        n <- readIORef calls
        pure (Right (if n == 0 then A.Response "" [call] 4 1 else A.Response "" [call] (-5) 2)) }) [] "x"
    offsetEvents <- readIORef events
    offsetCalls <- readIORef calls
    assert "negative usage cannot offset prior steps" (offset == invalidUsage && offsetEvents == ["run.started", "tool.call", "run.failed"] && offsetCalls == 1)
    encoding <- A.runAgent (options { A.generate = \_ -> pure (Right (A.Response "" [call] 0 0)), A.invoke = \_ -> pure (Right (JNumber (1 % 3))) }) [] "x"
    assert "tool result encoding error" (case encoding of Left err -> A.errorCode err == "TOOL_RESULT"; _ -> False)
    writeIORef calls 0
    limited <- A.runAgent (options { A.maxSteps = 0, A.generate = \_ -> pure (Right (A.Response "" [call] 0 0)) }) [] "x"
    count <- readIORef calls
    assert "default step budget" (count == 8 && case limited of Left err -> A.errorCode err == "AGENT_MAX_STEPS"; _ -> False)
    writeIORef events []
    missingPolicy <- A.runAgent (options { A.requirePolicy = True }) [] "x"
    assert "require policy rejects missing hook" (case missingPolicy of Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS" && "require policy" `isInfixOf` A.errorMessage err; _ -> False)
    guardedEvents <- readIORef events
    assert "require policy fails before work starts" (null guardedEvents)
    writeIORef events []
    writeIORef calls 1
    allowedPolicy <- A.runAgent (options { A.requirePolicy = True, A.policy = Just (const True) }) [] "x"
    assert "require policy accepts configured hook" (case allowedPolicy of Right r -> A.runOutput r == "done"; _ -> False)
    writeIORef calls 0
    policyFailed <- A.runAgent (options
        { A.requirePolicy = True
        , A.policy = Just (\_ -> error "policy backend unavailable")
        , A.generate = \_ -> modifyIORef' calls (+ 1) >> pure (Right (A.Response "unexpected" [] 0 0))
        }) [] "x"
    policyFailedCalls <- readIORef calls
    assert "legacy policy backend failure classified"
        (case policyFailed of Left err -> A.errorCode err == "AGENT_POLICY_FAILED"; _ -> False)
    assert "legacy policy backend failure zero model calls" (policyFailedCalls == 0)
    writeIORef events []
    missingScope <- A.runAgent (options { A.requireToolScope = True }) [] "x"
    assert "require tool scope rejects empty scope" (case missingScope of Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS" && "require tool scope" `isInfixOf` A.errorMessage err; _ -> False)
    writeIORef events []
    writeIORef calls 1
    scoped <- A.runAgent (options { A.requireToolScope = True, A.allowedTools = ["echo"] }) [] "x"
    assert "require tool scope accepts allowed tools" (case scoped of Right r -> A.runOutput r == "done"; _ -> False)
    writeIORef events []
    writeIORef calls 1
    defaults <- A.runAgent options [] "x"
    assert "safe defaults preserve behavior" (case defaults of Right r -> A.runOutput r == "done"; _ -> False)

policyCorrelationProbe :: IORef [Maybe A.ExecutionCorrelation] -> A.Action -> Bool
policyCorrelationProbe seen action = unsafePerformIO $ do
    correlation <- A.currentCorrelation
    modifyIORef' seen (++ [correlation])
    length (A.actionKind action) `seq` pure True
{-# NOINLINE policyCorrelationProbe #-}

correlationTests :: IO ()
correlationTests = do
    initial <- A.currentCorrelation
    assert "correlation absent before run" (case initial of Nothing -> True; Just _ -> False)
    childSeen <- newIORef Nothing
    parentSeen <- newIORef Nothing
    parentAfter <- newIORef Nothing
    policySeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    beforeToolSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    toolSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    let okSink _ = pure (Right ())
        childOptions = (agentBase okSink (\_ -> do
            correlation <- A.currentCorrelation
            writeIORef childSeen correlation
            pure (Right (A.Response "child" [] 0 0))) (\_ -> pure (Right JNull)))
            { A.runId = "run-child"
            , A.sessionId = "child-session"
            }
        parentModel messages = do
            correlation <- A.currentCorrelation
            if length messages == 1
                then do
                    writeIORef parentSeen correlation
                    childResult <- A.runAgent childOptions [] "child"
                    assert "nested child succeeds" (case childResult of Right value -> A.runOutput value == "child"; _ -> False)
                    afterChild <- A.currentCorrelation
                    writeIORef parentAfter afterChild
                    pure (Right (A.Response "" [A.ToolCall "c1" "echo" (JObject [])] 0 0))
                else pure (Right (A.Response "done" [] 0 0))
        parentOptions = (agentBase okSink parentModel (\_ -> do
            correlation <- A.currentCorrelation
            modifyIORef' toolSeen (++ [correlation])
            pure (Right (JObject []))))
            { A.runId = "run-parent"
            , A.sessionId = "parent-session"
            , A.policy = Just (policyCorrelationProbe policySeen)
            , A.beforeTool = Just (\call -> do
                correlation <- A.currentCorrelation
                modifyIORef' beforeToolSeen (++ [correlation])
                pure (Right call))
            }
    result <- A.runAgent parentOptions [] "go"
    assert "parent run succeeds" (case result of Right value -> A.runOutput value == "done"; _ -> False)
    afterRun <- A.currentCorrelation
    assert "correlation cleared after run" (case afterRun of Nothing -> True; Just _ -> False)
    let parentCorrelation = A.ExecutionCorrelation "run-parent" "run-parent" "" "parent-session"
    seenParent <- readIORef parentSeen
    afterNested <- readIORef parentAfter
    assert "parent model correlation" (seenParent == Just parentCorrelation)
    assert "parent correlation restored after nested run" (afterNested == Just parentCorrelation)
    policies <- readIORef policySeen
    assert "policy correlation" (not (null policies) && all (== Just parentCorrelation) policies)
    middlewareSeen <- readIORef beforeToolSeen
    assert "middleware correlation" (middlewareSeen == [Just parentCorrelation])
    tools <- readIORef toolSeen
    assert "tool correlation" (tools == [Just parentCorrelation])
    seenChild <- readIORef childSeen
    case seenChild of
        Nothing -> fail "child correlation missing"
        Just child -> do
            assert "child run id" (A.correlationRunId child == "run-child")
            assert "child root inheritance" (A.correlationRootRunId child == "run-parent")
            assert "child parent linkage" (A.correlationParentRunId child == "run-parent")
            assert "child session" (A.correlationSessionId child == "child-session")
    generatedSeen <- newIORef Nothing
    let generatedOptions = (agentBase okSink (\_ -> do
            correlation <- A.currentCorrelation
            writeIORef generatedSeen correlation
            pure (Right (A.Response "ok" [] 0 0))) (\_ -> pure (Right JNull)))
            { A.runId = ""
            , A.sessionId = "generated-session"
            }
    _ <- A.runAgent generatedOptions [] "go"
    generated <- readIORef generatedSeen
    case generated of
        Nothing -> fail "generated correlation missing"
        Just value -> do
            assert "generated run id" (not (null (A.correlationRunId value)))
            assert "generated root" (A.correlationRootRunId value == A.correlationRunId value)
            assert "generated parent empty" (null (A.correlationParentRunId value))
            assert "generated session" (A.correlationSessionId value == "generated-session")
    errorSeen <- newIORef Nothing
    let failingOptions = (agentBase okSink (\_ -> do
            correlation <- A.currentCorrelation
            writeIORef errorSeen correlation
            pure (Left (A.AgentError "MODEL_ERROR" "boom"))) (\_ -> pure (Right JNull)))
            { A.runId = "run-fail"
            , A.sessionId = "error-session"
            }
    failed <- A.runAgent failingOptions [] "go"
    assert "failing run errors" (case failed of Left err -> A.errorCode err == "MODEL_ERROR"; _ -> False)
    seenDuringError <- readIORef errorSeen
    assert "correlation visible during failing model" (case seenDuringError of Just _ -> True; Nothing -> False)
    afterError <- A.currentCorrelation
    assert "correlation restored after error" (case afterError of Nothing -> True; Just _ -> False)
    startedA <- newEmptyMVar
    startedB <- newEmptyMVar
    release <- newEmptyMVar
    doneA <- newEmptyMVar
    doneB <- newEmptyMVar
    concurrentSeenA <- newIORef Nothing
    concurrentSeenB <- newIORef Nothing
    let concurrentOptions seen sessionValue started = (agentBase okSink (\_ -> do
            correlation <- A.currentCorrelation
            writeIORef seen correlation
            putMVar started ()
            takeMVar release
            pure (Right (A.Response "ok" [] 0 0))) (\_ -> pure (Right JNull)))
            { A.runId = "run-" ++ sessionValue
            , A.sessionId = sessionValue
            }
    _ <- forkIO (A.runAgent (concurrentOptions concurrentSeenA "session-a" startedA) [] "go" >>= putMVar doneA)
    _ <- forkIO (A.runAgent (concurrentOptions concurrentSeenB "session-b" startedB) [] "go" >>= putMVar doneB)
    takeMVar startedA
    takeMVar startedB
    putMVar release ()
    putMVar release ()
    _ <- takeMVar doneA
    _ <- takeMVar doneB
    seenA <- readIORef concurrentSeenA
    seenB <- readIORef concurrentSeenB
    case (seenA, seenB) of
        (Just first, Just second) -> do
            assert "concurrent run ids distinct" (A.correlationRunId first /= A.correlationRunId second)
            assert "concurrent sessions isolated"
                (A.correlationSessionId first == "session-a" && A.correlationSessionId second == "session-b")
            assert "concurrent roots isolated"
                (A.correlationRootRunId first == A.correlationRunId first
                 && A.correlationRootRunId second == A.correlationRunId second)
        _ -> fail "concurrent correlation missing"
    afterConcurrent <- A.currentCorrelation
    assert "concurrent runs leave ambient empty" (case afterConcurrent of Nothing -> True; Just _ -> False)

streamTests :: IO ()
streamTests = do
    steps <- newIORef (0 :: Int)
    partsRef <- newIORef ([] :: [A.StreamPart])
    let call = A.ToolCall "c1" "echo" (JObject [("text", JString "hi")])
        model _ = do
            n <- readIORef steps
            writeIORef steps (n + 1)
            pure (Right (if n == 0
                then A.Response "" [call] 0 0
                else A.Response "final" [] 0 0))
        tool _ = pure (Right (JObject [("ok", JBool True), ("text", JString "hi")]))
        sink _ = pure (Right ())
        options = (agentBase sink model tool)
            { A.allowedTools = ["echo"]
            , A.runId = "run-stream"
            , A.sessionId = "stream-session"
            , A.onStream = Just (\part -> modifyIORef' partsRef (++ [part]) >> pure (Right ()))
            }
    result <- A.runAgent options [] "go"
    assert "stream run output" (case result of Right value -> A.runOutput value == "final" && A.runSteps value == 2; _ -> False)
    parts <- readIORef partsRef
    assert "stream part kinds"
        (map A.streamPartKind parts == ["values", "messages", "tasks", "tasks", "updates", "messages", "checkpoint"])
    assert "stream part identity"
        (all (\part -> A.streamPartRunId part == "run-stream" && A.streamPartSessionId part == "stream-session" && not (null (A.streamPartAt part))) parts)
    case parts of
        [values, firstMessage, start, finished, update, finalMessage, checkpoint] -> do
            assert "stream values data"
                (A.streamPartStep values == 0 && A.streamPartData values == JObject [("prompt", JString "go"), ("messages", JNumber 1)])
            assert "stream first message"
                (A.streamPartStep firstMessage == 1 && asString (field "role" (A.streamPartData firstMessage)) == "assistant" && not (null (asArray (field "toolCalls" (A.streamPartData firstMessage)))))
            assert "stream task start"
                (A.streamPartStep start == 1 && asString (field "status" (A.streamPartData start)) == "start"
                    && asString (field "name" (A.streamPartData start)) == "echo"
                    && asString (field "text" (field "arguments" (A.streamPartData start))) == "hi")
            assert "stream task end"
                (A.streamPartStep finished == 1 && asString (field "status" (A.streamPartData finished)) == "end"
                    && asString (field "name" (A.streamPartData finished)) == "echo"
                    && field "ok" (field "result" (A.streamPartData finished)) == JBool True
                    && field "error" (A.streamPartData finished) == JNull)
            assert "stream update"
                (A.streamPartStep update == 1
                    && field "messages" (A.streamPartData update) == JNumber 3
                    && asString (field "tool" (A.streamPartData update)) == "echo")
            assert "stream final message"
                (A.streamPartStep finalMessage == 2 && asString (field "content" (A.streamPartData finalMessage)) == "final")
            assert "stream checkpoint"
                (A.streamPartStep checkpoint == 2
                    && asString (field "runId" (A.streamPartData checkpoint)) == "run-stream"
                    && asString (field "output" (A.streamPartData checkpoint)) == "final"
                    && field "steps" (A.streamPartData checkpoint) == JNumber 2)
        _ -> fail "expected seven stream parts"

    calls <- newIORef (0 :: Int)
    let sentinel = A.AgentError "STREAM_DOWN" "stream down"
        failingModel _ = modifyIORef' calls (+ 1) >> pure (Right (A.Response "done" [] 0 0))
        failingOptions = (agentBase (\_ -> pure (Right ())) failingModel (\_ -> pure (Right JNull)))
            { A.onStream = Just (\_ -> pure (Left sentinel))
            }
    legacyFailure <- A.runAgent failingOptions [] "go"
    callCount <- readIORef calls
    assert "legacy stream failure propagates" (legacyFailure == Left sentinel && callCount == 0)
    thrown <- try (A.runAgent (failingOptions { A.onStream = Just (\_ -> ioError (userError "stream down")) }) [] "go") :: IO (Either IOException (Either A.AgentError A.RunResult))
    assert "legacy stream exception propagates" (isLeft thrown)

    governedCalls <- newIORef (0 :: Int)
    let governedModel _ = modifyIORef' governedCalls (+ 1) >> pure (Right (A.Response "done" [] 0 0))
        governedBase = (agentBase (\_ -> pure (Right ())) governedModel (\_ -> pure (Right JNull)))
            { A.onStream = Just (\_ -> ioError (userError "stream down"))
            }
        governedOptions = (CO.defaultOptions governedBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    governedOutcome <- CR.runCandidate (CR.newRunner governedOptions) [] "go"
    governedCount <- readIORef governedCalls
    case governedOutcome of
        Left classified -> do
            assert "governed stream failure classified"
                (CE.classifiedCode classified == "STREAM_DELIVERY_FAILED"
                    && CE.classifiedOperation classified == "stream.deliver"
                    && case CE.classifiedExceptionCause classified of Just _ -> True; _ -> False)
        Right _ -> fail "expected governed stream failure"
    assert "governed stream failure aborts before model" (governedCount == 0)

    let primary = A.AgentError "TOOL_INVOCATION_FAILED" "primary tool"
        streamError = A.AgentError "STREAM_DOWN" "stream down"
        boomCall = A.ToolCall "c1" "boom" JNull
        okCall = A.ToolCall "c2" "ok" JNull
        twoToolCallbacks part
            | A.streamPartKind part == "tasks"
                && asString (field "status" (A.streamPartData part)) == "end"
                && asString (field "name" (A.streamPartData part)) == "ok" = pure (Left streamError)
            | otherwise = pure (Right ())
        runTwoTool run = do
            boomCalls <- newIORef (0 :: Int)
            okCalls <- newIORef (0 :: Int)
            counter <- newIORef (0 :: Int)
            let model _ = do
                    n <- readIORef counter
                    writeIORef counter (n + 1)
                    pure (Right (if n == 0
                        then A.Response "" [boomCall, okCall] 0 0
                        else A.Response "done" [] 0 0))
                tool call
                    | A.toolCallName call == "boom" = modifyIORef' boomCalls (+ 1) >> pure (Left primary)
                    | otherwise = modifyIORef' okCalls (+ 1) >> pure (Right (JString "ok-result"))
                base = (agentBase (\_ -> pure (Right ())) model tool)
                    { A.allowedTools = ["boom", "ok"]
                    , A.runId = "run-stream-primary"
                    , A.sessionId = "session-stream-primary"
                    , A.onStream = Just twoToolCallbacks
                    }
            outcome <- run base
            boomCount <- readIORef boomCalls
            okCount <- readIORef okCalls
            pure (outcome, boomCount, okCount)
    (legacyPrecedence, legacyBoom, legacyOk) <- runTwoTool (\base -> A.runAgent base [] "go")
    assert "legacy first primary error preserved"
        (case legacyPrecedence of Left err -> err == primary; _ -> False)
    assert "legacy started outcomes executed" (legacyBoom == 1 && legacyOk == 1)
    (governedPrecedence, governedBoom, governedOk) <- runTwoTool (\base ->
        let configured = (CO.defaultOptions base)
                { CO.candidateAllowWithoutPolicy = True
                , CO.candidateScope = Just ["boom", "ok"]
                }
        in CR.runCandidate (CR.newRunner configured) [] "go")
    assert "governed first primary error preserved"
        (case governedPrecedence of
            Left classified -> CE.classifiedCode classified == "TOOL_INVOCATION_FAILED"
                && CE.classifiedOperation classified == "tool.invoke"
                && CE.classifiedAgentCause classified == Just primary
            _ -> False)
    assert "governed started outcomes executed" (governedBoom == 1 && governedOk == 1)

candidateTests :: IO ()
candidateTests = do
    accessed <- newIORef (0 :: Int)
    events <- newIORef ([] :: [String])
    failures <- newIORef ([] :: [Json])
    let guarded = A.Response "done" [] 0 0
        guardedModel _ = modifyIORef' accessed (+1) >> pure (Right guarded)
        sink name = modifyIORef' events (++ [name]) >> pure (Right ())
        base = A.AgentOptions
            { A.generate = guardedModel
            , A.invoke = \_ -> pure (Right JNull)
            , A.emit = sink
            , A.maxSteps = 4
            , A.maxTokens = 0
            , A.policy = Nothing
            , A.allowedTools = []
            , A.requirePolicy = False
            , A.requireToolScope = False
            , A.runId = "run-candidate"
            , A.sessionId = "session-candidate"
            , A.interruptOn = []
            , A.onInterruptDecision = Nothing
            , A.onInterrupt = Nothing
            , A.beforeTool = Nothing
            , A.onDelta = Nothing
            , A.generateStream = Nothing
            , A.onStream = Nothing
            , A.deadline = Nothing
            , A.outcomeLedger = Nothing
            }
        options = (CO.defaultOptions base)
            { CO.candidateFailureSink = Just (\value -> modifyIORef' failures (++ [value])) }
        runC value = CR.runCandidate (CR.newRunner value) [] "go"
        expectCode label code action = do
            outcome <- action
            case outcome of
                Left classified -> do
                    assert label (CE.classifiedCode classified == code)
                    pure classified
                Right _ -> fail (label ++ ": expected " ++ code)

    _ <- expectCode "candidate missing policy" "AGENT_POLICY_REQUIRED" (runC options)
    missingAccess <- readIORef accessed
    missingEvents <- readIORef events
    assert "candidate missing policy no model access" (missingAccess == 0)
    assert "candidate missing policy no events" (null missingEvents)
    _ <- expectCode "candidate policy opt-out requires scope" "AGENT_TOOL_SCOPE_REQUIRED" (runC options { CO.candidateAllowWithoutPolicy = True })
    _ <- expectCode "candidate scope opt-out requires policy" "AGENT_POLICY_REQUIRED" (runC options { CO.candidateAllowAllRegisteredTools = True })
    allowedRun <- runC options { CO.candidateAllowWithoutPolicy = True, CO.candidateScope = Just [] }
    assert "candidate independent opt-outs" (case allowedRun of Right result -> A.runOutput result == "done"; _ -> False)
    _ <- expectCode "candidate empty scope name" "AGENT_INVALID_OPTIONS" (runC options { CO.candidateAllowWithoutPolicy = True, CO.candidateScope = Just [""] })
    _ <- expectCode "candidate scope all-tools conflict" "AGENT_INVALID_OPTIONS" (runC options { CO.candidateAllowWithoutPolicy = True, CO.candidateScope = Just [], CO.candidateAllowAllRegisteredTools = True })

    invoked <- newIORef (0 :: Int)
    let toolCall = A.ToolCall "c1" "echo" JNull
        callBase = base
            { A.generate = \_ -> pure (Right (A.Response "" [toolCall] 0 0))
            , A.invoke = \_ -> modifyIORef' invoked (+1) >> pure (Right JNull)
            }
        emptyScope = (CO.defaultOptions callBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    _ <- expectCode "candidate empty scope rejects tools" "AGENT_TOOL_NOT_ALLOWED" (runC emptyScope)
    emptyInvoked <- readIORef invoked
    assert "candidate empty scope no effects" (emptyInvoked == 0)
    assert "candidate empty scope advertises none" (null (A.allowedTools (CR.effectiveOptions emptyScope)))

    let denyBase = base { A.policy = Just (const False) }
        denied = (CO.defaultOptions denyBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    _ <- expectCode "candidate policy denial with opt-outs" "AGENT_POLICY_DENIED" (runC denied)

    policyModelCalls <- newIORef (0 :: Int)
    let policyFailBase = base
            { A.policy = Just (\_ -> error "policy backend unavailable")
            , A.generate = \_ -> modifyIORef' policyModelCalls (+ 1) >> pure (Right guarded)
            }
        policyFail = (CO.defaultOptions policyFailBase)
            { CO.candidateScope = Just []
            }
    policyFailure <- expectCode "candidate policy failure" "AGENT_POLICY_FAILED" (runC policyFail)
    assert "candidate policy failure operation"
        (CE.classifiedOperation policyFailure == "policy.authorize")
    policyFailCalls <- readIORef policyModelCalls
    assert "candidate policy failure zero model calls" (policyFailCalls == 0)

    finalToolCalls <- newIORef (0 :: Int)
    let finalBase = base
            { A.policy = Just (\action ->
                if A.actionKind action == "tool.invoke"
                    && A.actionArguments action == JObject [("value", JString "edited")]
                    then error "policy backend unavailable"
                    else True)
            , A.generate = \_ -> pure (Right (A.Response ""
                [A.ToolCall "c1" "echo" (JObject [("value", JString "original")])] 0 0))
            , A.invoke = \_ -> modifyIORef' finalToolCalls (+ 1) >> pure (Right JNull)
            , A.beforeTool = Just (\call -> pure (Right call
                { A.toolCallArguments = JObject [("value", JString "edited")] }))
            }
        finalOptions = (CO.defaultOptions finalBase)
            { CO.candidateScope = Just ["echo"]
            }
    finalFailure <- expectCode "candidate final policy failure" "AGENT_POLICY_FAILED" (runC finalOptions)
    assert "candidate final policy failure operation"
        (CE.classifiedOperation finalFailure == "policy.authorize")
    finalCalls <- readIORef finalToolCalls
    assert "candidate final policy failure zero effects" (finalCalls == 0)

    registered <- newIORef (0 :: Int)
    let snapshotBase = base
            { A.generate = \_ -> pure (Right (A.Response "" [A.ToolCall "c2" "later" JNull] 0 0))
            , A.invoke = \_ -> modifyIORef' registered (+1) >> pure (Right JNull)
            }
        snapshot = (CO.defaultOptions snapshotBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateAllowAllRegisteredTools = True
            , CO.candidateRegisteredTools = ["echo"]
            }
    _ <- expectCode "candidate all-registered snapshot rejects late tool" "AGENT_TOOL_NOT_ALLOWED" (runC snapshot)
    snapshotEffects <- readIORef registered
    assert "candidate late registration no effects" (snapshotEffects == 0)
    assert "candidate all-registered snapshot names" (A.allowedTools (CR.effectiveOptions snapshot) == ["echo"])
    let namedSnapshot = (CO.defaultOptions base) { CO.candidateAllowWithoutPolicy = True }
    assert "candidate named snapshot" (A.allowedTools (CR.effectiveOptions (CO.allRegisteredTools ["echo"] namedSnapshot)) == ["echo"])

    let invalidBase = base
            { A.generate = \_ -> fail "candidate validation let model run"
            , A.emit = \_ -> fail "candidate validation let event run"
            , A.beforeTool = Just (\_ -> fail "candidate validation let callback run")
            }
        invalid = CO.defaultOptions invalidBase
    _ <- expectCode "candidate direct runner revalidates policy" "AGENT_POLICY_REQUIRED" (CR.runCandidate (CR.newRunner invalid) [] "go")
    _ <- expectCode "candidate direct runner revalidates scope" "AGENT_TOOL_SCOPE_REQUIRED" (CR.runCandidate (CR.newRunner invalid { CO.candidateAllowWithoutPolicy = True }) [] "go")

    let legacyBase = base { A.allowedTools = ["echo"] }
        scoped = (CO.defaultOptions legacyBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["echo", "other"]
            }
    assert "candidate legacy list further restricts" (A.allowedTools (CR.effectiveOptions scoped) == ["echo"])
    _ <- expectCode "candidate require policy still rejects" "AGENT_POLICY_REQUIRED" (runC options { CO.candidateAllowWithoutPolicy = True, CO.candidateScope = Just [], CO.candidateBase = base { A.requirePolicy = True } })
    let allRegistered = (CO.defaultOptions base)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateAllowAllRegisteredTools = True
            , CO.candidateRegisteredTools = ["echo"]
            , CO.candidateBase = base { A.requireToolScope = True }
            }
    _ <- expectCode "candidate require scope still rejects omitted" "AGENT_TOOL_SCOPE_REQUIRED" (runC allRegistered)
    let explicitEmptyRequired = (CO.defaultOptions base { A.requireToolScope = True })
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    allowedEmpty <- runC explicitEmptyRequired
    assert "candidate explicit empty scope ignores require scope" (case allowedEmpty of Right result -> A.runOutput result == "done"; _ -> False)

    let native = userError "credential-model"
        failingBase = base { A.generate = \_ -> ioError native }
        failing = (CO.defaultOptions failingBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateFailureSink = Just (\value -> modifyIORef' failures (++ [value]))
            }
    writeIORef failures []
    failed <- expectCode "candidate model failure" "AGENT_MODEL_FAILED" (runC failing)
    assert "candidate model failure operation" (CE.classifiedOperation failed == "model.generate")
    assert "candidate native cause retained" (maybe False (("credential-model" `isInfixOf`) . displayException) (CE.classifiedExceptionCause failed))
    assert "candidate projection allowlist" (map fst (asObject (CE.projection failed)) == ["code", "category", "operation"])
    assert "candidate projection excludes cause" (case encodeJson (CE.projection failed) of Right text -> not ("credential-model" `isInfixOf` text); Left _ -> False)
    recordedFailures <- readIORef failures
    assert "candidate run.failed projection" (case reverse recordedFailures of (value:_) -> value == CE.projection failed; _ -> False)

    let trustedBase = base { A.generate = \_ -> pure (Left (A.AgentError "MODEL_HTTP" "provider")) }
        trusted = (CO.defaultOptions trustedBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    trustedFailure <- expectCode "candidate trusted code" "MODEL_HTTP" (runC trusted)
    assert "candidate trusted category" (CE.classifiedCategory trustedFailure == "transport")
    assert "candidate trusted operation" (CE.classifiedOperation trustedFailure == "model.generate")
    let unknownBase = base { A.generate = \_ -> pure (Left (A.AgentError "CUSTOM_CODE" "custom")) }
        unknown = (CO.defaultOptions unknownBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    _ <- expectCode "candidate unknown code fallback" "AGENT_MODEL_FAILED" (runC unknown)
    let cancellationBase = base { A.generate = \_ -> throwIO (CE.CandidateFailure (CE.candidateError "AGENT_CANCELLED" "lifecycle" "run.execute")) }
        cancellation = (CO.defaultOptions cancellationBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    cancellationFailure <- expectCode "candidate trusted identity preserved" "AGENT_CANCELLED" (runC cancellation)
    assert "candidate trusted identity operation" (CE.classifiedOperation cancellationFailure == "run.execute")
    let preserved = CE.classifyAgentError CE.ModelGenerate (A.AgentError "AGENT_TOOL_NOT_ALLOWED" "ignored")
    assert "candidate classifier preserves owner" (CE.classifiedCode preserved == "AGENT_TOOL_NOT_ALLOWED" && CE.classifiedOperation preserved == "tool.authorize")
    let trustedClassified = CE.classifyException CE.ModelGenerate (toException (CE.CandidateFailure (CE.candidateError "AGENT_CANCELLED" "lifecycle" "run.execute")))
    assert "candidate classifier preserves candidate identity" (CE.classifiedCode trustedClassified == "AGENT_CANCELLED" && CE.classifiedOperation trustedClassified == "run.execute")

    let toolBase = base
            { A.generate = \_ -> pure (Right (A.Response "" [A.ToolCall "t1" "echo" JNull] 0 0))
            , A.invoke = \_ -> ioError (userError "credential-tool")
            }
        toolOptions = (CO.defaultOptions toolBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["echo"]
            }
    toolFailure <- expectCode "candidate tool failure" "TOOL_INVOCATION_FAILED" (runC toolOptions)
    assert "candidate tool failure operation" (CE.classifiedOperation toolFailure == "tool.invoke")
    let resultBase = base
            { A.generate = \_ -> pure (Right (A.Response "" [A.ToolCall "t2" "echo" JNull] 0 0))
            , A.invoke = \_ -> pure (Right (JNumber (1 % 3)))
            }
        resultOptions = (CO.defaultOptions resultBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["echo"]
            }
    resultFailure <- expectCode "candidate tool result failure" "TOOL_RESULT" (runC resultOptions)
    assert "candidate tool result operation" (CE.classifiedOperation resultFailure == "tool.result")

    let sinkBase = base { A.emit = \_ -> ioError (userError "credential-sink") }
        sinkOptions = (CO.defaultOptions sinkBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    sinkFailure <- expectCode "candidate sink failure" "SINK_DELIVERY_FAILED" (runC sinkOptions)
    assert "candidate sink failure operation" (CE.classifiedOperation sinkFailure == "sink.emit")

    let streamBase = base
            { A.onDelta = Just (\_ -> ioError (userError "credential-delta"))
            , A.generateStream = Just (\_ callback -> callback "delta" >> pure (Right (A.Response "streamed" [] 0 0)))
            }
        streamOptions = (CO.defaultOptions streamBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    streamFailure <- expectCode "candidate stream delivery failure" "STREAM_DELIVERY_FAILED" (runC streamOptions)
    assert "candidate stream delivery operation" (CE.classifiedOperation streamFailure == "stream.deliver")

    let unsupportedBase = base
            { A.onDelta = Just (\_ -> pure ())
            , A.generateStream = Nothing
            , A.generate = \_ -> modifyIORef' accessed (+1) >> pure (Right (A.Response "unexpected" [] 0 0))
            }
        unsupported = (CO.defaultOptions unsupportedBase)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    writeIORef accessed 0
    unsupportedFailure <- expectCode "candidate unsupported streaming" "MODEL_OPERATION_UNSUPPORTED" (runC unsupported)
    assert "candidate unsupported streaming operation" (CE.classifiedOperation unsupportedFailure == "model.stream")
    unsupportedAccess <- readIORef accessed
    assert "candidate unsupported streaming no model access" (unsupportedAccess == 0)

    writeIORef accessed 0
    legacyResult <- A.runAgent base [] "go"
    assert "candidate leaves legacy runAgent default unchanged" (case legacyResult of Right result -> A.runOutput result == "done"; _ -> False)

candidateCorrelationTests :: IO ()
candidateCorrelationTests = do
    initial <- A.currentCorrelation
    assert "candidate correlation absent before run"
        (case initial of Nothing -> True; Just _ -> False)
    modelSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    policySeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    middlewareSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    toolSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    step <- newIORef (0 :: Int)
    let okSink _ = pure (Right ())
        record ref = do
            correlation <- A.currentCorrelation
            modifyIORef' ref (++ [correlation])
        model _ = do
            record modelSeen
            current <- readIORef step
            writeIORef step (current + 1)
            pure (Right (if current == 0
                then A.Response "" [A.ToolCall "c1" "echo" JNull] 0 0
                else A.Response "done" [] 0 0))
        tool _ = do
            record toolSeen
            pure (Right JNull)
        base = (agentBase okSink model tool)
            { A.runId = "run-candidate"
            , A.sessionId = "candidate-session"
            , A.policy = Just (policyCorrelationProbe policySeen)
            , A.beforeTool = Just (\call -> do
                record middlewareSeen
                pure (Right call))
            }
        options = (CO.defaultOptions base)
            { CO.candidateScope = Just ["echo"] }
    outcome <- CR.runCandidate (CR.newRunner options) [] "go"
    assert "candidate correlation run succeeds"
        (case outcome of Right result -> A.runOutput result == "done"; _ -> False)
    afterRun <- A.currentCorrelation
    assert "candidate correlation cleared after run"
        (case afterRun of Nothing -> True; Just _ -> False)
    let expected = A.ExecutionCorrelation
            "run-candidate" "run-candidate" "" "candidate-session"
    models <- readIORef modelSeen
    policies <- readIORef policySeen
    middleware <- readIORef middlewareSeen
    tools <- readIORef toolSeen
    assert "candidate model correlation" (length models == 2 && all (== Just expected) models)
    assert "candidate policy correlation" (not (null policies) && all (== Just expected) policies)
    assert "candidate middleware correlation" (not (null middleware) && all (== Just expected) middleware)
    assert "candidate tool correlation" (not (null tools) && all (== Just expected) tools)

    childSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    childResultRef <- newIORef Nothing
    let childBase = (agentBase okSink (\_ -> do
            record childSeen
            pure (Right (A.Response "child" [] 0 0))) (\_ -> pure (Right JNull)))
            { A.runId = "run-child-candidate"
            , A.sessionId = "child-session"
            , A.policy = Just (const True)
            }
        childOptions = (CO.defaultOptions childBase)
            { CO.candidateScope = Just [] }
    parentBefore <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    parentAfter <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    let parentBase = (agentBase okSink (\_ -> do
            record parentBefore
            childOutcome <- CR.runCandidate (CR.newRunner childOptions) [] "child"
            writeIORef childResultRef
                (either (const Nothing) Just childOutcome)
            record parentAfter
            pure (Right (A.Response "parent" [] 0 0))) (\_ -> pure (Right JNull)))
            { A.runId = "run-parent-candidate"
            , A.sessionId = "parent-session"
            , A.policy = Just (const True)
            }
        parentOptions = (CO.defaultOptions parentBase)
            { CO.candidateScope = Just [] }
    parentOutcome <- CR.runCandidate (CR.newRunner parentOptions) [] "parent"
    assert "candidate nested run succeeds"
        (case parentOutcome of Right result -> A.runOutput result == "parent"; _ -> False)
    afterParent <- A.currentCorrelation
    assert "candidate nested correlation cleared"
        (case afterParent of Nothing -> True; Just _ -> False)
    let parentCorrelation = A.ExecutionCorrelation
            "run-parent-candidate" "run-parent-candidate" "" "parent-session"
    beforeValues <- readIORef parentBefore
    afterValues <- readIORef parentAfter
    assert "candidate nested parent correlation"
        (beforeValues == [Just parentCorrelation])
    assert "candidate nested restores parent correlation"
        (afterValues == beforeValues)
    let childCorrelation = A.ExecutionCorrelation
            "run-child-candidate" "run-parent-candidate" "run-parent-candidate" "child-session"
    childValues <- readIORef childSeen
    assert "candidate nested child correlation"
        (not (null childValues) && all (== Just childCorrelation) childValues)
    childResult <- readIORef childResultRef
    assert "candidate nested child result"
        (case childResult of Just result -> A.runOutput result == "child"; Nothing -> False)

    errorSeen <- newIORef ([] :: [Maybe A.ExecutionCorrelation])
    let failingBase = (agentBase okSink (\_ -> do
            record errorSeen
            pure (Left (A.AgentError "MODEL_ERROR" "boom"))) (\_ -> pure (Right JNull)))
            { A.runId = "run-candidate-error"
            , A.sessionId = "candidate-error-session"
            , A.policy = Just (const True)
            }
        failingOptions = (CO.defaultOptions failingBase)
            { CO.candidateScope = Just [] }
    failedOutcome <- CR.runCandidate (CR.newRunner failingOptions) [] "go"
    assert "candidate failing run errors"
        (case failedOutcome of
            Left classified -> CE.classifiedCode classified == "AGENT_MODEL_FAILED"
            Right _ -> False)
    afterError <- A.currentCorrelation
    assert "candidate correlation restored after error"
        (case afterError of Nothing -> True; Just _ -> False)
    errorValues <- readIORef errorSeen
    assert "candidate error callback saw correlation"
        (not (null errorValues) && all (\item -> case item of Just _ -> True; Nothing -> False) errorValues)

candidateToolBindingTest :: IO ()
candidateToolBindingTest = do
    originalCalls <- newIORef (0 :: Int)
    replacementCalls <- newIORef (0 :: Int)
    step <- newIORef (0 :: Int)
    let call = A.ToolCall "c1" "echo" JNull
        model _ = do
            current <- readIORef step
            writeIORef step (current + 1)
            pure (Right (if current == 0
                then A.Response "" [call] 0 0
                else A.Response "done" [] 0 0))
        originalInvoke _ = modifyIORef' originalCalls (+1) >> pure (Right (JString "original"))
        replacementInvoke _ = modifyIORef' replacementCalls (+1) >> pure (Right (JString "replacement"))
        options = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model originalInvoke))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateAllowAllRegisteredTools = True
            , CO.candidateRegisteredTools = ["zebra", "echo", "echo"]
            }
        runner = CR.newRunner options
        _replacementOptions = options
            { CO.candidateBase = (CO.candidateBase options) { A.invoke = replacementInvoke } }
    assert "candidate scope snapshot sorted unique"
        (A.allowedTools (CR.effectiveOptions options) == ["echo", "zebra"])
    outcome <- CR.runCandidate runner [] "go"
    assert "candidate binding output" (case outcome of Right result -> A.runOutput result == "done"; _ -> False)
    original <- readIORef originalCalls
    replacement <- readIORef replacementCalls
    assert "candidate original tool invoked" (original == 1 && replacement == 0)

agentBase :: (String -> IO (Either A.AgentError ())) -> ([A.Message] -> IO (Either A.AgentError A.Response)) -> (A.ToolCall -> IO (Either A.AgentError Json)) -> A.AgentOptions
agentBase sink model tool = A.AgentOptions
    { A.generate = model
    , A.invoke = tool
    , A.emit = sink
    , A.maxSteps = 4
    , A.maxTokens = 0
    , A.policy = Nothing
    , A.allowedTools = []
    , A.requirePolicy = False
    , A.requireToolScope = False
    , A.runId = "run-exec"
    , A.sessionId = "session-exec"
    , A.interruptOn = []
    , A.onInterruptDecision = Nothing
    , A.onInterrupt = Nothing
    , A.beforeTool = Nothing
    , A.onDelta = Nothing
    , A.generateStream = Nothing
    , A.onStream = Nothing
    , A.deadline = Nothing
    , A.outcomeLedger = Nothing
    }

executionContractTests :: IO ()
executionContractTests = do
    execCallHistoryTest
    execHitlHistoryTest
    execStreamMiddlewareTest
    execBatchOutcomeTest
    execCancellationTest
    execPrecedenceTest
    execCompletionDeliveryTest
    errEffectCertaintyTest
    obsMetricLabelsTest

execCallHistoryTest :: IO ()
execCallHistoryTest = do
    requests <- newIORef ([] :: [[A.Message]])
    invoked <- newIORef ([] :: [A.ToolCall])
    steps <- newIORef (0 :: Int)
    let proposed = A.ToolCall "original-id" "echo" (JObject [("value", JString "original")])
        untouched = A.ToolCall "untouched-id" "untouched" (JObject [("value", JString "untouched")])
        effective = A.ToolCall "replacement-id" "replacement" (JObject [("value", JString "edited")])
        model messages = do
            modifyIORef' requests (++ [messages])
            n <- readIORef steps
            modifyIORef' steps (+1)
            pure (Right (if n == 0 then A.Response "proposal" [proposed, untouched] 0 0 else A.Response "final" [] 0 0))
        before call
            | A.toolCallName call == "echo" = pure (Right effective)
            | otherwise = pure (Right call)
        tool call = modifyIORef' invoked (++ [call]) >> pure (Right JNull)
        options = (agentBase (\_ -> pure (Right ())) model tool)
            { A.beforeTool = Just before
            , A.allowedTools = ["echo", "replacement", "untouched"]
            }
    result <- A.runAgent options [] "go"
    assert "EXEC-01 replacement run completes" (case result of Right value -> A.runOutput value == "final"; _ -> False)
    calls <- readIORef invoked
    assert "EXEC-01 replacement invokes effective call" (calls == [effective, untouched])
    history <- readIORef requests
    case history of
        [_, second] -> do
            let assistant = second !! 1
                toolMessages = drop 2 second
            assert "EXEC-01 assistant history uses effective calls" (A.messageToolCalls assistant == [effective, untouched])
            assert "EXEC-01 tool result ids follow effective call" (map A.messageToolCallId toolMessages == ["replacement-id", "untouched-id"])
            assert "EXEC-01 tool result roles" (map A.messageRole toolMessages == ["tool", "tool"])
        _ -> fail "EXEC-01 expected two model requests"

execHitlHistoryTest :: IO ()
execHitlHistoryTest = do
    requests <- newIORef ([] :: [[A.Message]])
    invoked <- newIORef ([] :: [A.ToolCall])
    steps <- newIORef (0 :: Int)
    let proposed = A.ToolCall "original-id" "echo" (JObject [("value", JString "original")])
        untouched = A.ToolCall "untouched-id" "untouched" (JObject [("value", JString "untouched")])
        edited = A.ToolCall "original-id" "echo" (JObject [("value", JString "edited")])
        model messages = do
            modifyIORef' requests (++ [messages])
            n <- readIORef steps
            modifyIORef' steps (+1)
            pure (Right (if n == 0 then A.Response "" [proposed, untouched] 0 0 else A.Response "final" [] 0 0))
        tool call = modifyIORef' invoked (++ [call]) >> pure (Right JNull)
        decision _ = pure (A.InterruptDecision A.interruptEdit (Just (JObject [("value", JString "edited")])) "" "")
        options = (agentBase (\_ -> pure (Right ())) model tool)
            { A.allowedTools = ["echo", "untouched"]
            , A.interruptOn = ["echo"]
            , A.onInterruptDecision = Just decision
            }
    result <- A.runAgent options [] "go"
    assert "EXEC-01 hitl edit run completes" (case result of Right value -> A.runOutput value == "final"; _ -> False)
    calls <- readIORef invoked
    assert "EXEC-01 hitl edit invokes edited arguments" (calls == [edited, untouched])
    history <- readIORef requests
    case history of
        [_, second] -> do
            let assistant = second !! 1
            assert "EXEC-01 hitl history uses edited call" (A.messageToolCalls assistant == [edited, untouched])
            assert "EXEC-01 hitl result id follows edited call" (map A.messageToolCallId (drop 2 second) == ["original-id", "untouched-id"])
        _ -> fail "EXEC-01 hitl expected two model requests"

execStreamMiddlewareTest :: IO ()
execStreamMiddlewareTest = do
    order <- newIORef ([] :: [String])
    let wrapper label _msgs _callback next = do
            modifyIORef' order (++ [label ++ ":enter"])
            result <- next
            modifyIORef' order (++ [label ++ ":exit"])
            pure (fmap (\response -> response { A.responseContent = A.responseContent response ++ "!" }) result)
        model _ = do
            modifyIORef' order (++ ["model"])
            pure (Right (A.Response "raw" [] 0 0))
        stream _ callback = do
            modifyIORef' order (++ ["model"])
            _ <- callback "delta"
            pure (Right (A.Response "raw" [] 0 0))
        commonOptions = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model (\_ -> pure (Right JNull))))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateModelMiddleware = [wrapper "outer", wrapper "inner"]
            }
        streamOptions = commonOptions
            { CO.candidateBase = (CO.candidateBase commonOptions)
                { A.onDelta = Just (\_ -> pure ())
                , A.generateStream = Just stream
                }
            }
    nonStreamResult <- CR.runCandidate (CR.newRunner commonOptions) [] "go"
    nonStreamOrder <- readIORef order
    assert "EXEC-02 non-stream middleware output" (case nonStreamResult of Right value -> A.runOutput value == "raw!!"; _ -> False)
    assert "EXEC-02 non-stream middleware order" (nonStreamOrder == ["outer:enter", "inner:enter", "model", "inner:exit", "outer:exit"])
    writeIORef order []
    streamResult <- CR.runCandidate (CR.newRunner streamOptions) [] "go"
    streamOrder <- readIORef order
    assert "EXEC-02 stream middleware output" (case streamResult of Right value -> A.runOutput value == "raw!!"; _ -> False)
    assert "EXEC-02 stream middleware order matches" (streamOrder == nonStreamOrder)

execBatchOutcomeTest :: IO ()
execBatchOutcomeTest = do
    steps <- newIORef (0 :: Int)
    invoked <- newIORef ([] :: [String])
    observed <- newIORef ([] :: [String])
    okValue <- newIORef (Nothing :: Maybe Json)
    let failed = A.ToolCall "fail-id" "fail" JNull
        okay = A.ToolCall "ok-id" "ok" JNull
        model _ = do
            n <- readIORef steps
            modifyIORef' steps (+1)
            pure (Right (if n == 0 then A.Response "" [failed, okay] 0 0 else A.Response "done" [] 0 0))
        tool call
            | A.toolCallName call == "fail" = modifyIORef' invoked (++ ["fail"]) >> pure (Left (A.AgentError "TOOL_INVOCATION_FAILED" "fail"))
            | otherwise = modifyIORef' invoked (++ ["ok"]) >> pure (Right (JString "ok-result"))
        observe call result = do
            modifyIORef' observed (++ [A.toolCallName call])
            case (A.toolCallName call, result) of
                ("ok", Right value) -> writeIORef okValue (Just value)
                _ -> pure ()
        options = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model tool))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["fail", "ok"]
            , CO.candidateToolResultSink = Just observe
            }
    outcome <- CR.runCandidate (CR.newRunner options) [] "go"
    case outcome of
        Left classified -> assert "EXEC-03 first failure preserved" (CE.classifiedCode classified == "TOOL_INVOCATION_FAILED" && CE.classifiedOperation classified == "tool.invoke")
        Right _ -> fail "EXEC-03 expected failure"
    invokedNames <- readIORef invoked
    observedNames <- readIORef observed
    value <- readIORef okValue
    assert "EXEC-03 later tool still invoked" (invokedNames == ["fail", "ok"])
    assert "EXEC-03 all batch outcomes observed" (observedNames == ["fail", "ok"])
    assert "EXEC-03 successful outcome value observed" (value == Just (JString "ok-result"))

execCancellationTest :: IO ()
execCancellationTest = do
    let cancellationProjection = JObject [("status", JString "cancelled"), ("reason", JString "AGENT_CANCELLED")]
        isProjection part = A.streamPartKind part == "values" && A.streamPartStep part == 0 && A.streamPartData part == cancellationProjection
        successModel _ = pure (Right (A.Response "done" [] 0 0))
    eventsA <- newIORef ([] :: [String])
    partsA <- newIORef ([] :: [A.StreamPart])
    accessedA <- newIORef (0 :: Int)
    let modelA _ = modifyIORef' accessedA (+1) >> pure (Right (A.Response "done" [] 0 0))
        optionsA = (CO.defaultOptions ((agentBase (\name -> modifyIORef' eventsA (++ [name]) >> pure (Right ())) modelA (\_ -> pure (Right JNull)))
            { A.onStream = Just (\part -> modifyIORef' partsA (++ [part]) >> pure (Right ())) }))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateCancellation = Just (\label -> pure (label == "before-model"))
            }
    outcomeA <- CR.runCandidate (CR.newRunner optionsA) [] "go"
    eventsAValues <- readIORef eventsA
    partsAValues <- readIORef partsA
    accessedAValue <- readIORef accessedA
    case outcomeA of
        Left classified -> assert "EXEC-04 pre-model cancellation code" (CE.classifiedCode classified == "AGENT_CANCELLED" && CE.classifiedOperation classified == "run.execute")
        Right _ -> fail "EXEC-04 expected pre-model cancellation"
    assert "EXEC-04 pre-model cancellation no model access" (accessedAValue == 0)
    assert "EXEC-04 pre-model single terminal event" (eventsAValues == ["run.started", "run.failed"])
    assert "EXEC-04 pre-model cancellation stream projection" (length (filter isProjection partsAValues) == 1)
    eventsB <- newIORef ([] :: [String])
    partsB <- newIORef ([] :: [A.StreamPart])
    let optionsB = (CO.defaultOptions ((agentBase (\name -> modifyIORef' eventsB (++ [name]) >> pure (Right ())) successModel (\_ -> pure (Right JNull)))
            { A.onStream = Just (\part -> modifyIORef' partsB (++ [part]) >> pure (Right ())) }))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateCancellation = Just (\label -> pure (label == "before-terminal"))
            }
    outcomeB <- CR.runCandidate (CR.newRunner optionsB) [] "go"
    eventsBValues <- readIORef eventsB
    partsBValues <- readIORef partsB
    case outcomeB of
        Left classified -> assert "EXEC-04 pre-commit cancellation preserved" (CE.classifiedCode classified == "AGENT_CANCELLED" && CE.classifiedOperation classified == "run.execute")
        Right _ -> fail "EXEC-04 expected pre-commit cancellation"
    assert "EXEC-04 pre-commit cancellation no completed" (not ("run.completed" `elem` eventsBValues))
    assert "EXEC-04 pre-commit single terminal event" (length (filter (\name -> name == "run.completed" || name == "run.failed") eventsBValues) == 1)
    assert "EXEC-04 pre-commit cancellation stream projection" (length (filter isProjection partsBValues) == 1)
    eventsC <- newIORef ([] :: [String])
    let failingBase action = (agentBase (\name -> modifyIORef' eventsC (++ [name]) >> pure (Right ())) successModel (\_ -> pure (Right JNull)))
            { A.onStream = Just (\part -> if isProjection part then action else pure (Right ())) }
        optionsC = (CO.defaultOptions (failingBase (throwIO (userError "stream down") :: IO (Either A.AgentError ()))))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateCancellation = Just (\label -> pure (label == "before-model"))
            }
    outcomeC <- CR.runCandidate (CR.newRunner optionsC) [] "go"
    eventsCValues <- readIORef eventsC
    case outcomeC of
        Left classified -> assert "EXEC-04 stream exception preserves cancellation" (CE.classifiedCode classified == "AGENT_CANCELLED" && CE.classifiedOperation classified == "run.execute")
        Right _ -> fail "EXEC-04 expected pre-model cancellation with failing stream"
    assert "EXEC-04 stream exception terminal event" (eventsCValues == ["run.started", "run.failed"])
    writeIORef eventsC []
    let optionsD = (CO.defaultOptions (failingBase (pure (Left (A.AgentError "STREAM_DOWN" "stream down")))))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            , CO.candidateCancellation = Just (\label -> pure (label == "before-model"))
            }
    outcomeD <- CR.runCandidate (CR.newRunner optionsD) [] "go"
    eventsDValues <- readIORef eventsC
    case outcomeD of
        Left classified -> assert "EXEC-04 stream failure preserves cancellation" (CE.classifiedCode classified == "AGENT_CANCELLED" && CE.classifiedOperation classified == "run.execute")
        Right _ -> fail "EXEC-04 expected pre-model cancellation with failing stream"
    assert "EXEC-04 stream failure terminal event" (eventsDValues == ["run.started", "run.failed"])

execPrecedenceTest :: IO ()
execPrecedenceTest = do
    cleanupRan <- newIORef False
    let primary = A.AgentError "TOOL_INVOCATION_FAILED" "primary tool failure"
        call = A.ToolCall "t" "fail" JNull
        model _ = pure (Right (A.Response "" [call] 0 0))
        tool _ = pure (Left primary)
        options = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model tool))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["fail"]
            , CO.candidateFailureSink = Just (\_ -> throwIO (userError "report failure"))
            , CO.candidateCleanup = Just (modifyIORef' cleanupRan (\_ -> True) >> throwIO (userError "cleanup failure"))
            }
    outcome <- CR.runCandidate (CR.newRunner options) [] "go"
    ran <- readIORef cleanupRan
    case outcome of
        Left classified -> do
            assert "EXEC-05 primary error survives reporting failure" (CE.classifiedCode classified == "TOOL_INVOCATION_FAILED")
            assert "EXEC-05 primary error survives cleanup failure" (CE.classifiedOperation classified == "tool.invoke")
        Right _ -> fail "EXEC-05 expected primary failure"
    assert "EXEC-05 cleanup executed" ran

execCompletionDeliveryTest :: IO ()
execCompletionDeliveryTest = do
    let successModel _ = pure (Right (A.Response "done" [] 0 0))
        makeOptions events action = (CO.defaultOptions (agentBase (\name -> modifyIORef' events (++ [name]) >> action name) successModel (\_ -> pure (Right JNull))))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    eventsA <- newIORef ([] :: [String])
    let optionsA = makeOptions eventsA (\name -> pure (if name == "run.completed" then Left (A.AgentError "SINK" "completion delivery failed") else Right ()))
    outcomeA <- CR.runCandidate (CR.newRunner optionsA) [] "go"
    eventsAValues <- readIORef eventsA
    case outcomeA of
        Left classified -> assert "EXEC-06 completion delivery classified" (CE.classifiedCode classified == "SINK_DELIVERY_FAILED" && CE.classifiedOperation classified == "sink.emit")
        Right _ -> fail "EXEC-06 expected completion delivery failure"
    assert "EXEC-06 no opposite run.failed" (not ("run.failed" `elem` eventsAValues))
    assert "EXEC-06 completion attempted" (eventsAValues == ["run.started", "run.completed"])
    eventsB <- newIORef ([] :: [String])
    let optionsB = makeOptions eventsB (\name -> if name == "run.completed" then throwIO (userError "completion exception") else pure (Right ()))
    outcomeB <- CR.runCandidate (CR.newRunner optionsB) [] "go"
    eventsBValues <- readIORef eventsB
    case outcomeB of
        Left classified -> assert "EXEC-06 completion exception classified" (CE.classifiedCode classified == "SINK_DELIVERY_FAILED")
        Right _ -> fail "EXEC-06 expected completion delivery exception"
    assert "EXEC-06 exception no opposite run.failed" (not ("run.failed" `elem` eventsBValues))
    assert "EXEC-06 exception completion attempted" (eventsBValues == ["run.started", "run.completed"])

errEffectCertaintyTest :: IO ()
errEffectCertaintyTest = do
    let cancelled = CE.classifyAgentError CE.RunExecute (A.AgentError "AGENT_CANCELLED" "cancel")
        deadline = CE.classifyAgentError CE.RunExecute (A.AgentError "AGENT_DEADLINE_EXCEEDED" "deadline")
        invalidArguments = CE.classifyAgentError CE.ToolValidate (A.AgentError "TOOL_ARGUMENTS_INVALID" "invalid")
        resultFailure = CE.classifyAgentError CE.ToolResult (A.AgentError "TOOL_RESULT" "result")
    assert "ERR-03 cancellation effect unknown" (CE.classifiedEffect cancelled == CE.Unknown)
    assert "ERR-03 deadline effect unknown" (CE.classifiedEffect deadline == CE.Unknown)
    assert "ERR-03 code alone does not prove no-effect" (CE.classifiedEffect invalidArguments == CE.Unknown)
    assert "ERR-03 explicit no-effect evidence" (CE.classifiedEffect (CE.withEffect CE.NoEffect invalidArguments) == CE.NoEffect)
    assert "ERR-03 explicit committed evidence" (CE.classifiedEffect (CE.withEffect CE.Committed resultFailure) == CE.Committed)
    assert "ERR-03 effect independent of reason" (CE.classifiedEffect (CE.withEffect CE.Committed invalidArguments) == CE.Committed)
    let call = A.ToolCall "t" "echo" JNull
        model _ = pure (Right (A.Response "" [call] 0 0))
        tool _ = pure (Right (JNumber (1 % 3)))
        options = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model tool))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just ["echo"]
            }
    outcome <- CR.runCandidate (CR.newRunner options) [] "go"
    case outcome of
        Left classified -> do
            assert "ERR-03 serialization failure code" (CE.classifiedCode classified == "TOOL_RESULT")
            assert "ERR-03 invocation evidence marks committed" (CE.classifiedEffect classified == CE.Committed)
        Right _ -> fail "ERR-03 expected serialization failure"
    let rejected = (CO.defaultOptions (agentBase (\_ -> pure (Right ())) model tool))
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    rejectedOutcome <- CR.runCandidate (CR.newRunner rejected) [] "go"
    case rejectedOutcome of
        Left classified -> assert "ERR-03 scope rejection marks no-effect" (CE.classifiedCode classified == "AGENT_TOOL_NOT_ALLOWED" && CE.classifiedEffect classified == CE.NoEffect)
        Right _ -> fail "ERR-03 expected scope rejection"

obsMetricLabelsTest :: IO ()
obsMetricLabelsTest = do
    let baseError = CE.candidateError "AGENT_MAX_STEPS" "resource" "run.execute"
        withMessage = baseError { CE.classifiedAgentCause = Just (A.AgentError "AGENT_MAX_STEPS" "message one") }
        withOtherMessage = baseError { CE.classifiedAgentCause = Just (A.AgentError "AGENT_MAX_STEPS" "message two") }
    assert "OBS-01 metric labels bounded" (map fst (CE.metricLabels baseError) == ["code", "category", "operation"])
    assert "OBS-01 metric values" (CE.metricLabels baseError == [("code", "AGENT_MAX_STEPS"), ("category", "resource"), ("operation", "run.execute")])
    assert "OBS-01 message does not change series" (CE.metricLabels withMessage == CE.metricLabels withOtherMessage)
    assert "OBS-01 code label allowed" (CE.metricLabelAllowed "code")
    assert "OBS-01 category label allowed" (CE.metricLabelAllowed "category")
    assert "OBS-01 operation label allowed" (CE.metricLabelAllowed "operation")
    forM_ ["message", "run_id", "session_id", "tool", "url", "arguments", "cause"] $ \label ->
        assert ("OBS-01 label rejected " ++ label) (not (CE.metricLabelAllowed label))

executionRuntimeTests :: IO ()
executionRuntimeTests = do
    let allowModel _ = pure (Right (A.Response "done" [] 0 0))
        runGoverned opts = CR.runCandidate (CR.newRunner opts) [] "go"
        withScope opts = opts { CO.candidateAllowWithoutPolicy = True, CO.candidateScope = Just [] }

    remaining <- newIORef (Nothing :: Maybe Double)
    owned <- newIORef False
    successLedger <- EX.newMemoryOutcomeLedger
    let successModel _ = do
            value <- EX.remainingTime
            writeIORef remaining value
            isOwned <- EX.deadlineOwned
            writeIORef owned isOwned
            pure (Right (A.Response "done" [] 0 0))
        successOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) successModel (\_ -> pure (Right JNull)))))
            { CO.candidateDeadline = Just 1.0
            , CO.candidateOutcomeLedger = Just (EX.memoryOutcomeLedger successLedger)
            }
    successOutcome <- runGoverned successOptions
    assert "EXEC-07 deadline success result" (case successOutcome of Right value -> A.runOutput value == "done"; _ -> False)
    remainingValue <- readIORef remaining
    ownedValue <- readIORef owned
    assert "EXEC-07 deadline propagated to model" (maybe False (> 0) remainingValue && ownedValue)
    expiredAfter <- EX.deadlineExpired
    ownedAfter <- EX.deadlineOwned
    assert "EXEC-07 deadline context cleared" (not expiredAfter && not ownedAfter)
    successRecords <- EX.allOutcomeRecords successLedger
    assert "EXEC-07 ledger records success" (case successRecords of
        [record] -> EX.outcomeState record == "succeeded"
            && EX.outcomeReason record == "OK"
            && EX.outcomeEffectCertainty record == EX.EffectUnknown
            && not (EX.outcomeRetryAuthorized record)
        _ -> False)
    loaded <- EX.loadOutcome successLedger (A.runId (CO.candidateBase successOptions))
    assert "EXEC-07 ledger load outcome" (case loaded of Just record -> EX.outcomeRunId record == A.runId (CO.candidateBase successOptions); Nothing -> False)

    deadlineLedger <- EX.newMemoryOutcomeLedger
    let slowModel _ = threadDelay 100000 >> pure (Right (A.Response "late" [] 0 0))
        deadlineOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) slowModel (\_ -> pure (Right JNull)))))
            { CO.candidateDeadline = Just 0.02
            , CO.candidateOutcomeLedger = Just (EX.memoryOutcomeLedger deadlineLedger)
            }
    deadlineOutcome <- runGoverned deadlineOptions
    assert "EXEC-08 expired deadline mapped" (case deadlineOutcome of
        Left classified -> CE.classifiedCode classified == "AGENT_DEADLINE_EXCEEDED"
            && CE.classifiedCategory classified == "lifecycle"
            && CE.classifiedOperation classified == "run.execute"
        Right _ -> False)
    deadlineExpiredAfter <- EX.deadlineExpired
    assert "EXEC-08 deadline context cleared after expiry" (not deadlineExpiredAfter)
    deadlineRecords <- EX.allOutcomeRecords deadlineLedger
    assert "EXEC-08 deadline ledger failure" (case deadlineRecords of
        [record] -> EX.outcomeState record == "failed"
            && EX.outcomeReason record == "AGENT_DEADLINE_EXCEEDED"
        _ -> False)

    zeroLedger <- EX.newMemoryOutcomeLedger
    let zeroOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) allowModel (\_ -> pure (Right JNull)))))
            { CO.candidateDeadline = Just 0
            , CO.candidateOutcomeLedger = Just (EX.memoryOutcomeLedger zeroLedger)
            }
    zeroOutcome <- runGoverned zeroOptions
    assert "EXEC-08 nonpositive deadline rejected" (case zeroOutcome of
        Left classified -> CE.classifiedCode classified == "AGENT_DEADLINE_EXCEEDED"
        Right _ -> False)
    zeroRecords <- EX.allOutcomeRecords zeroLedger
    assert "EXEC-08 nonpositive deadline records no outcome" (null zeroRecords)

    cancelLedger <- EX.newMemoryOutcomeLedger
    let cancelOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) allowModel (\_ -> pure (Right JNull)))))
            { CO.candidateCancellation = Just (\label -> pure (label == "before-model"))
            , CO.candidateOutcomeLedger = Just (EX.memoryOutcomeLedger cancelLedger)
            }
    cancelOutcome <- runGoverned cancelOptions
    assert "EXEC-09 cancellation ledger code" (case cancelOutcome of
        Left classified -> CE.classifiedCode classified == "AGENT_CANCELLED"
        Right _ -> False)
    cancelRecords <- EX.allOutcomeRecords cancelLedger
    assert "EXEC-09 cancellation ledger outcome" (case cancelRecords of
        [record] -> EX.outcomeState record == "cancelled"
            && EX.outcomeReason record == "AGENT_CANCELLED"
        _ -> False)

    failingLedger <- EX.newMemoryOutcomeLedger
    let primaryModel _ = pure (Left (A.AgentError "MODEL_HTTP" "provider"))
        primaryOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) primaryModel (\_ -> pure (Right JNull)))))
            { CO.candidateOutcomeLedger = Just (EX.OutcomeLedger (\_ -> ioError (userError "ledger failed")))
            }
    primaryOutcome <- runGoverned primaryOptions
    assert "EXEC-10 ledger failure preserves primary error" (case primaryOutcome of
        Left classified -> CE.classifiedCode classified == "MODEL_HTTP"
            && CE.classifiedOperation classified == "model.generate"
            && not (null (CE.secondaryErrors classified))
        Right _ -> False)

    let cleanupOptions = (withScope (CO.defaultOptions (agentBase (\_ -> pure (Right ())) primaryModel (\_ -> pure (Right JNull)))))
            { CO.candidateCleanup = Just (ioError (userError "cleanup failed"))
            }
    cleanupOutcome <- runGoverned cleanupOptions
    assert "EXEC-05 cleanup retained as secondary" (case cleanupOutcome of
        Left classified -> CE.classifiedCode classified == "MODEL_HTTP"
            && any (\secondary -> CE.classifiedCode secondary == "EXECUTION_CLEANUP_FAILED") (CE.secondaryErrors classified)
        Right _ -> False)

    let validRecord = EX.OutcomeRecord
            { EX.outcomeRunId = "run-1"
            , EX.outcomeSessionId = "s1"
            , EX.outcomeState = "failed"
            , EX.outcomeReason = "AGENT_CANCELLED"
            , EX.outcomeEffectCertainty = EX.EffectUnknown
            , EX.outcomeRetryAuthorized = False
            }
    assert "OUT-01 valid outcome record" (case EX.validateOutcomeRecord validRecord of Right () -> True; Left _ -> False)
    assert "OUT-01 retry requires known effect" (case EX.validateOutcomeRecord validRecord { EX.outcomeRetryAuthorized = True } of Left _ -> True; Right () -> False)
    assert "OUT-01 committed retryable outcome" (case EX.validateOutcomeRecord validRecord { EX.outcomeRetryAuthorized = True, EX.outcomeEffectCertainty = EX.EffectCommitted } of Right () -> True; Left _ -> False)
    assert "OUT-01 invalid state rejected" (case EX.validateOutcomeRecord validRecord { EX.outcomeState = "bogus" } of Left _ -> True; Right () -> False)
    assert "OUT-01 empty reason rejected" (case EX.validateOutcomeRecord validRecord { EX.outcomeReason = "" } of Left _ -> True; Right () -> False)
    assert "OUT-01 empty run id rejected" (case EX.validateOutcomeRecord validRecord { EX.outcomeRunId = "" } of Left _ -> True; Right () -> False)
    assert "OUT-01 contradictory effects rejected" (case EX.assessEffects True True False of Left _ -> True; Right _ -> False)
    assert "OUT-01 effect certainty values" (case EX.assessEffects False False True of
        Right assessment -> EX.assessmentCertainty assessment == EX.EffectUnknown && not (EX.assessmentRetryAuthorized assessment)
        Left _ -> False)
    assert "OUT-01 effect retry safe committed" (case EX.assessEffects True False True of
        Right assessment -> EX.assessmentCertainty assessment == EX.EffectCommitted && EX.assessmentRetryAuthorized assessment
        Left _ -> False)
    assert "OUT-01 no-effect assessment" (case EX.assessEffects False True False of
        Right assessment -> EX.assessmentCertainty assessment == EX.EffectNoEffect
        Left _ -> False)
    invalidLedger <- EX.newMemoryOutcomeLedger
    invalidResult <- try (EX.recordOutcome (EX.memoryOutcomeLedger invalidLedger) validRecord { EX.outcomeRunId = "", EX.outcomeRetryAuthorized = True, EX.outcomeEffectCertainty = EX.EffectUnknown }) :: IO (Either SomeException ())
    assert "OUT-01 memory ledger validates records" (case invalidResult of Left _ -> True; Right () -> False)
    _ <- pure failingLedger
    pure ()

hitlTests :: IO ()
hitlTests = do
    let echoCall = A.ToolCall "call-1" "echo" (JObject [("value", JString "original")])
        model messages = pure $ Right $ case reverse messages of
            (lastMessage:_) | A.messageRole lastMessage == "tool" -> A.Response "final" [] 0 0
            _ -> A.Response "" [echoCall] 0 0
        echoModel messages = pure $ Right $ case reverse messages of
            (lastMessage:_) | A.messageRole lastMessage == "tool" -> A.Response (A.messageContent lastMessage) [] 0 0
            _ -> A.Response "" [echoCall] 0 0
        base tool = A.AgentOptions
            { A.generate = model
            , A.invoke = tool
            , A.emit = \_ -> pure (Right ())
            , A.maxSteps = 4
            , A.maxTokens = 0
            , A.policy = Nothing
            , A.allowedTools = ["echo"]
            , A.requirePolicy = False
            , A.requireToolScope = False
            , A.runId = "run-hitl"
            , A.sessionId = "session-hitl"
            , A.interruptOn = ["echo"]
            , A.onInterruptDecision = Nothing
            , A.onInterrupt = Nothing
            , A.beforeTool = Nothing
            , A.onDelta = Nothing
            , A.generateStream = Nothing
            , A.onStream = Nothing
            , A.deadline = Nothing
            , A.outcomeLedger = Nothing
            }

    approveCalls <- newIORef []
    approveEvents <- newIORef []
    let approveTool call = modifyIORef' approveCalls (++ [A.toolCallArguments call]) >> pure (Right (A.toolCallArguments call))
        approveOptions = (base approveTool)
            { A.emit = \name -> modifyIORef' approveEvents (++ [name]) >> pure (Right ())
            , A.onInterruptDecision = Just $ \interrupt -> do
                assert "hitl interrupt run id" (A.interruptRunId interrupt == "run-hitl")
                assert "hitl interrupt session id" (A.interruptSessionId interrupt == "session-hitl")
                assert "hitl interrupt call" (A.toolCallName (A.interruptCall interrupt) == "echo")
                assert "hitl interrupt arguments" (A.toolCallArguments (A.interruptCall interrupt) == JObject [("value", JString "original")])
                pure (A.InterruptDecision A.interruptApprove Nothing "" "")
            }
    approved <- A.runAgent approveOptions [] "go"
    approveCallValues <- readIORef approveCalls
    approveEventValues <- readIORef approveEvents
    assert "hitl approve" (case approved of Right r -> A.runOutput r == "final"; _ -> False)
    assert "hitl approve effects" (approveCallValues == [JObject [("value", JString "original")]])
    assert "hitl interrupt event order" (approveEventValues == ["run.started", "tool.interrupt", "tool.call", "run.completed"])

    editCalls <- newIORef []
    editOrder <- newIORef []
    let editTool call = modifyIORef' editCalls (++ [call]) >> pure (Right JNull)
        editPolicy action
            | A.actionKind action == "model.generate" = True
            | otherwise = asString (field "value" (A.actionArguments action)) == "original"
        editOptions = (base editTool)
            { A.policy = Just editPolicy
            , A.beforeTool = Just $ \call -> do
                modifyIORef' editOrder (++ ["before"])
                pure (Right call)
            , A.onInterruptDecision = Just $ \_ -> do
                current <- readIORef editOrder
                assert "hitl before middleware precedes interrupt" (current == ["before"])
                modifyIORef' editOrder (++ ["interrupt"])
                pure (A.InterruptDecision A.interruptEdit (Just (JObject [("value", JString "edited")])) "" "")
            }
    edited <- A.runAgent editOptions [] "go"
    editCallValues <- readIORef editCalls
    editOrderValues <- readIORef editOrder
    assert "hitl edit reauthorization denied" (case edited of Left err -> A.errorCode err == "AGENT_POLICY_DENIED"; _ -> False)
    assert "hitl edit no effects" (null editCallValues)
    assert "hitl middleware before interrupt order" (editOrderValues == ["before", "interrupt"])

    rejectCalls <- newIORef []
    let rejectOptions = (base (\call -> modifyIORef' rejectCalls (++ [call]) >> pure (Right JNull)))
            { A.onInterruptDecision = Just $ \_ -> pure (A.InterruptDecision A.interruptReject Nothing "" "not allowed") }
    rejected <- A.runAgent rejectOptions [] "go"
    rejectCallValues <- readIORef rejectCalls
    assert "hitl reject code" (case rejected of Left err -> A.errorCode err == "AGENT_APPROVAL_DENIED" && "not allowed" `isInfixOf` A.errorMessage err; _ -> False)
    assert "hitl reject no effects" (null rejectCallValues)

    respondCalls <- newIORef []
    let respondOptions = (base (\call -> modifyIORef' respondCalls (++ [call]) >> pure (Right JNull)))
            { A.generate = echoModel
            , A.onInterruptDecision = Just $ \_ -> pure (A.InterruptDecision A.interruptRespond Nothing "human answer" "")
            }
    responded <- A.runAgent respondOptions [] "go"
    respondCallValues <- readIORef respondCalls
    assert "hitl respond output" (case responded of Right r -> A.runOutput r == "\"human answer\""; _ -> False)
    assert "hitl respond no effects" (null respondCallValues)

    unhandledCalls <- newIORef []
    unhandled <- A.runAgent (base (\call -> modifyIORef' unhandledCalls (++ [call]) >> pure (Right JNull))) [] "go"
    unhandledCallValues <- readIORef unhandledCalls
    assert "hitl unhandled code" (case unhandled of Left err -> A.errorCode err == "AGENT_INTERRUPT_UNHANDLED"; _ -> False)
    assert "hitl unhandled no effects" (null unhandledCallValues)

    invalidCalls <- newIORef []
    let invalidOptions = (base (\call -> modifyIORef' invalidCalls (++ [call]) >> pure (Right JNull)))
            { A.onInterruptDecision = Just $ \_ -> pure (A.InterruptDecision "invalid" Nothing "" "") }
    invalid <- A.runAgent invalidOptions [] "go"
    invalidCallValues <- readIORef invalidCalls
    assert "hitl invalid decision code" (case invalid of Left err -> A.errorCode err == "AGENT_INTERRUPT_DECISION_INVALID"; _ -> False)
    assert "hitl invalid decision no effects" (null invalidCallValues)

    missingArgumentsCalls <- newIORef []
    let missingArgumentsOptions = (base (\call -> modifyIORef' missingArgumentsCalls (++ [call]) >> pure (Right JNull)))
            { A.onInterruptDecision = Just $ \_ -> pure (A.InterruptDecision A.interruptEdit Nothing "" "") }
    missingArguments <- A.runAgent missingArgumentsOptions [] "go"
    missingArgumentsCallValues <- readIORef missingArgumentsCalls
    assert "hitl edit requires arguments" (case missingArguments of Left err -> A.errorCode err == "AGENT_INTERRUPT_DECISION_INVALID"; _ -> False)
    assert "hitl edit missing arguments no effects" (null missingArgumentsCallValues)

    approvalCalls <- newIORef []
    let approvalOptions = (base (\call -> modifyIORef' approvalCalls (++ [call]) >> pure (Right JNull)))
            { A.onInterrupt = Just $ \_ -> pure False }
    approval <- A.runAgent approvalOptions [] "go"
    approvalCallValues <- readIORef approvalCalls
    assert "hitl approval denial code" (case approval of Left err -> A.errorCode err == "AGENT_APPROVAL_DENIED"; _ -> False)
    assert "hitl approval denial no effects" (null approvalCallValues)


runtimeTests :: IO ()
runtimeTests = do
    let (store1, _) = memoryPut newMemoryStore "s1" (MemoryRecord "m1" "event" "Alpha" "2026-01-01")
        (store2, _) = memoryPut store1 "s1" (MemoryRecord "m2" "event" "beta" "2026-01-02")
        (store3, _) = memoryPut store2 "s1" (MemoryRecord "m3" "decision" "ALPHABET" "2026-01-03")
    assert "memory ordering" (map recordId (memorySearch store3 "s1" "alpha" 10) == ["m3", "m1"])
    assert "memory limit" (map recordId (memorySearch store3 "s1" "alpha" 1) == ["m3"])
    assert "memory isolation" (null (memorySearch store3 "s2" "alpha" 10))
    let events = [Event "a" "s1" Nothing JNull, Event "b" "s1" Nothing JNull]
        filtered = foldl emitSink (filterSink newSink ["b"]) events
        multi = foldl emitSink (multiSink [newSink, newSink]) events
    assert "event filter" (sinkKinds filtered == ["b"])
    assert "event multi" (sinkKindLists multi == [["a", "b"], ["a", "b"]])
    let piiEvent = Event "tool" "s1" Nothing (JObject [("email", JString "a@b.com")])
        redacted = foldl emitSink (piiRedactedSink newSink) [piiEvent]
        expectedRedacted = PiiRedactedSink (RecordSink ["tool"])
    assert "pii redacted sink kinds" (sinkKinds redacted == ["tool"])
    assert "pii redacted sink wrapper" (redacted == expectedRedacted)
    assert "pii sink preserves original" (eventData piiEvent == JObject [("email", JString "a@b.com")])
    assert "pii redact event copy" (redactEventValue (eventData piiEvent)
        == Right (JObject [("email", JString "[REDACTED:email]")]))
    assert "pii event nested redaction" (redactEventValue
        (JObject [("nested", JArray [JString "ssn 123-45-6789"])])
        == Right (JObject [("nested", JArray [JString "ssn [REDACTED:ssn]"])]))
    let deepPii = foldl (\inner _ -> JObject [("nested", inner)]) (JObject [("email", JString "a@b.com")])
            [1 .. 34 :: Int]
        boundedData =
            [ deepPii
            , JObject [("items", JArray (replicate 4096 (JString "x")))]
            , JObject [("value", JString (replicate 1048577 'x'))]
            ]
        rejects dataValue = case emitSinkEither (piiRedactedSink (RecordSink []))
                (Event "tool" "s1" Nothing dataValue) of
            Left err -> A.errorCode err == "POLICY_ERROR"
            Right _ -> False
    forM_ boundedData $ \dataValue ->
        assert "pii sink bounded rejection" (rejects dataValue)
    thrown <- try (evaluate (emitSink (piiRedactedSink (RecordSink []))
        (Event "tool" "s1" Nothing deepPii))) :: IO (Either A.AgentError Sink)
    assert "pii sink bounded raises policy error" (case thrown of
        Left err -> A.errorCode err == "POLICY_ERROR"
        Right _ -> False)
    assert "stream kinds" (streamKinds == ["values", "updates", "messages", "tasks", "debug", "checkpoint"])
    let allow = either error id (registerCheckpoint newCheckpoint "spec.payload")
    case checkpointMarshal allow "spec.payload" (json "{\"value\":\"x\"}") of
        Left detail -> fail detail
        Right data' -> case checkpointUnmarshal allow data' of
            Left detail -> fail detail
            Right decoded -> assert "checkpoint roundtrip" (equalJson decoded (json "{\"value\":\"x\"}"))
    assert "checkpoint allowlist" (checkpointMarshal allow "missing" JNull == Left "CHECKPOINT_TYPE_NOT_ALLOWED")
    checkerResult <- pathChecker [PathGrant "allowed" "read"]
    let checker = either error id checkerResult
    traversal <- pathAllowed checker "../allowed/secret" "read"
    inside <- pathAllowed checker "allowed/sub/../secret" "read"
    assert "policy traversal" (not traversal)
    assert "policy inside" inside
    assert "policy parent segments" (normalizePath "../../a/../b" == "../../b")
    emptyChecker <- pathChecker [PathGrant "" "read"]
    assert "policy empty root" (case emptyChecker of Left "POLICY_ERROR" -> True; _ -> False)
    currentResult <- pathChecker [PathGrant "." "read"]
    case currentResult of
        Left code -> fail ("policy current checker: " ++ code)
        Right currentChecker -> do
            currentInside <- pathAllowed currentChecker "inside/file" "read"
            currentOutside <- pathAllowed currentChecker "/outside" "read"
            assert "policy current inside" currentInside
            assert "policy current absolute outside" (not currentOutside)
    if os /= "mingw32"
        then do
            rootResult <- pathChecker [PathGrant "/" "read"]
            case rootResult of
                Left code -> fail ("policy root checker: " ++ code)
                Right rootChecker -> do
                    rootChild <- pathAllowed rootChecker "/outside" "read"
                    assert "policy root descendant" rootChild
        else pure ()
    let messages = [ContextMessage "system" "sys" [] [] Nothing, ContextMessage "user" "message 0" [] [] Nothing, ContextMessage "user" "message 1" [] [] Nothing]
    assert "context estimate" (estimateTokens messages == 16)
    assert "context disabled" (let (output, ok) = compactContext (ContextBudget 0 0) messages in ok && length output == 3)

policySymlinkTest :: IO ()
policySymlinkTest = do
    temporary <- getTemporaryDirectory
    (path, handle) <- openTempFile temporary "praxo-policy-symlink"
    hClose handle
    removeFile path
    createDirectory path
    let root = path </> "root"
        outside = path </> "outside"
        subdir = outside </> "subdir"
    createDirectory root
    createDirectory outside
    createDirectory subdir
    writeFile (outside </> "secret.txt") "secret"
    linked <- try (createDirectoryLink subdir (root </> "link")) :: IO (Either IOException ())
    case linked of
        Left _ -> putStrLn "policy symlink test skipped (link unavailable)"
        Right () -> do
            checkerResult <- pathChecker [PathGrant root "readwrite"]
            case checkerResult of
                Left code -> fail ("policy symlink checker: " ++ code)
                Right checker -> do
                    if os /= "mingw32"
                        then do
                            parentEscape <- pathAllowed checker (root </> "link" </> ".." </> "secret.txt") "read"
                            assert "policy symlink parent escape" (not parentEscape)
                        else putStrLn "policy symlink parent test skipped on Windows"
                    missingEscape <- pathAllowed checker (root </> "link" </> "new.txt") "write"
                    assert "policy symlink missing target" (not missingEscape)
                    dangling <- try (createFileLink (outside </> "missing.txt") (root </> "dangling")) :: IO (Either IOException ())
                    case dangling of
                        Left _ -> putStrLn "policy dangling link test skipped (link unavailable)"
                        Right () -> do
                            danglingEscape <- pathAllowed checker (root </> "dangling") "write"
                            assert "policy dangling link escape" (not danglingEscape)
    removePathForcibly path

middlewareTests :: IO ()
middlewareTests = do
    assert "pii email" (piiRedact "email a@b.com" == "email [REDACTED:email]")
    assert "pii ssn" (piiRedact "ssn 123-45-6789" == "ssn [REDACTED:ssn]")
    assert "pii card" (piiRedact "card 4111 1111 1111 1111" == "card [REDACTED:credit_card]")
    assert "pii phone" (piiRedact "call 415-555-2671" == "call [REDACTED:phone]")
    assert "pii boundary" (piiRedact "version 1.2.3" == "version 1.2.3")
    let schema = json "{\"type\":\"object\",\"required\":[\"name\"],\"properties\":{\"name\":{\"type\":\"string\"}}}"
        repaired = structuredOutput schema 1 (Just (\_ -> Right "{\"name\":\"fixed\"}"))
        failing = structuredOutput schema 0 Nothing
    assert "structured repair" (applyStructured repaired "bad" == Right "{\"name\":\"fixed\"}")
    assert "structured failure" (applyStructured failing "bad" == Left "AGENT_STRUCTURED_OUTPUT")
    assert "tool limit" (case callLimitTool (callLimit 0 1) >>= callLimitTool of Left code -> code == "AGENT_TOOL_CALL_LIMIT"; _ -> False)
    assert "model limit" (case callLimitModel (callLimit 1 0) >>= callLimitModel of Left code -> code == "AGENT_MODEL_CALL_LIMIT"; _ -> False)
    assert "tool selection" (selectTools (toolSelection ["echo"]) ["echo", "other"] == ["echo"])
    assert "tool selection reject" (checkToolSelected (toolSelection []) "echo" == Left "AGENT_TOOL_NOT_SELECTED")
    assert "fallback" (fallbackEither (Left "MODEL_ERROR" :: Either String String) (Right "ok") == Right "ok")

adapterTests :: IO ()
adapterTests = do
    let parameters = json "{\"type\":\"object\",\"required\":[\"value\"]}"
        customTool = A.Tool "custom" "Custom" (Just parameters) (Just "read")
        customSpec = A.spec customTool
        plainSpec = A.spec (A.Tool "plain" "Plain" Nothing Nothing)
        openAISpec = A.spec (O.OpenAITool "provider" "Provider" parameters)
    assert "tool spec provider metadata"
        (A.toolSpecName customSpec == "custom" &&
         A.toolSpecDescription customSpec == "Custom" &&
         A.toolSpecRisk customSpec == "read" &&
         equalJson (A.toolSpecParameters customSpec) parameters)
    assert "tool spec provider defaults"
        (equalJson (A.toolSpecParameters plainSpec) (JObject [("type", JString "object")]) &&
         A.toolSpecRisk plainSpec == "")
    assert "provider tool spec adapter"
        (A.toolSpecName openAISpec == "provider" &&
         equalJson (A.toolSpecParameters openAISpec) parameters)
    captured <- newIORef Nothing
    let responseBody = "{\"choices\":[{\"message\":{\"content\":\"done\",\"tool_calls\":[{\"id\":\"call-1\",\"type\":\"function\",\"function\":{\"name\":\"echo\",\"arguments\":\"{\\\"text\\\":\\\"hi\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":3,\"completion_tokens\":2}}"
        transport request = do
            writeIORef captured (Just request)
            pure (Right (O.HttpResponse 200 responseBody))
        config = O.OpenAIConfig
            { O.openAIBaseURL = "https://api.example.com/v1/"
            , O.openAIModel = "test-model"
            , O.openAIKey = Just "secret"
            , O.openAIToolChoice = Just "auto"
            , O.openAITools = [O.OpenAITool "echo" "Echo" (JObject [("type", JString "object")])]
            , O.openAITransport = O.Transport transport
            }
        messages = [A.Message "user" "hi" [] "", A.Message "tool" "{}" [] "call-1"]
    result <- O.generate config messages
    case result of
        Left err -> fail ("openai adapter: " ++ A.errorMessage err)
        Right response -> do
            assert "openai content" (A.responseContent response == "done")
            assert "openai usage" (A.inputTokens response == 3 && A.outputTokens response == 2)
            case A.responseToolCalls response of
                [call] -> do
                    assert "openai call id" (A.toolCallId call == "call-1")
                    assert "openai call name" (A.toolCallName call == "echo")
                    assert "openai call arguments" (A.toolCallArguments call == JObject [("text", JString "hi")])
                _ -> fail "openai call"
    request <- readIORef captured
    case request of
        Nothing -> fail "openai transport not called"
        Just http -> do
            assert "openai method" (O.httpMethod http == "POST")
            assert "openai url" (O.httpURL http == "https://api.example.com/v1/chat/completions")
            assert "openai auth" (lookup "Authorization" (O.httpHeaders http) == Just "Bearer secret")
            let payload = json (O.httpBody http)
            assert "openai model" (equalJson (field "model" payload) (JString "test-model"))
            assert "openai tool choice" (equalJson (field "tool_choice" payload) (JString "auto"))
            let payloadMessages = asArray (field "messages" payload)
            assert "openai messages" (length payloadMessages == 2 && equalJson (field "tool_call_id" (payloadMessages !! 1)) (JString "call-1"))
            let payloadTools = asArray (field "tools" payload)
            assert "openai tools" (length payloadTools == 1 && equalJson (field "name" (field "function" (head payloadTools))) (JString "echo"))
    streamDeltas <- newIORef ""
    let sse = unlines
            [ "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}"
            , ""
            , "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}"
            , ""
            , "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call-1\",\"function\":{\"name\":\"ec\",\"arguments\":\"{\\\"text\\\":\"}}]}}]}"
            , ""
            , "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}],\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}"
            , ""
            , "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}"
            , ""
            , "data: [DONE]"
            , ""
            ]
        streamTransport request = do
            writeIORef captured (Just request)
            pure (Right (O.HttpResponse 200 sse))
    streamed <- O.generateStream (config { O.openAITransport = O.Transport streamTransport }) messages
        (\delta -> modifyIORef' streamDeltas (++ delta))
    case streamed of
        Left err -> fail ("openai stream: " ++ A.errorMessage err)
        Right response -> do
            assert "openai stream content" (A.responseContent response == "hello")
            assert "openai stream usage" (A.inputTokens response == 4 && A.outputTokens response == 2)
            case A.responseToolCalls response of
                [call] -> do
                    assert "openai stream call id" (A.toolCallId call == "call-1")
                    assert "openai stream call name" (A.toolCallName call == "echo")
                    assert "openai stream call arguments" (A.toolCallArguments call == JObject [("text", JString "hi")])
                _ -> fail "openai stream call"
    deltas <- readIORef streamDeltas
    assert "openai stream deltas" (deltas == "hello")
    streamRequest <- readIORef captured
    case streamRequest of
        Just http -> do
            assert "openai stream accept" (lookup "Accept" (O.httpHeaders http) == Just "text/event-stream")
            let payload = json (O.httpBody http)
            assert "openai stream flag" (equalJson (field "stream" payload) (JBool True))
        Nothing -> fail "openai stream transport not called"
    let failing = O.Transport (\_ -> pure (Right (O.HttpResponse 503 "down")))
    failed <- O.generate (config { O.openAITransport = failing }) messages
    assert "openai provider error" (case failed of Left err -> A.errorCode err == "PROVIDER_HTTP"; _ -> False)
    let missing = config
            { O.openAIBaseURL = ""
            , O.openAITransport = O.Transport (\_ -> fail "transport called for missing base URL")
            }
    missingResult <- O.generate missing messages
    assert "openai missing base url" (case missingResult of Left err -> A.errorCode err == "PROVIDER_HTTP"; _ -> False)
    let invalid = O.Transport (\_ -> pure (Right (O.HttpResponse 200 "{\"choices\":[{\"message\":{\"tool_calls\":[{\"id\":\"c\",\"function\":{\"name\":\"x\",\"arguments\":\"{bad\"}}]}}]}")))
    invalidResult <- O.generate (config { O.openAITransport = invalid }) [A.Message "user" "hi" [] ""]
    assert "openai invalid arguments" (case invalidResult of Left err -> A.errorCode err == "PROVIDER_RESPONSE"; _ -> False)

providerTests :: IO ()
providerTests = do
    capturedAnthropic <- newIORef Nothing
    let anthropicTransport = O.Transport (\request -> do
            writeIORef capturedAnthropic (Just request)
            pure (Right (O.HttpResponse 200 "{\"content\":[{\"type\":\"text\",\"text\":\"hello\"},{\"type\":\"tool_use\",\"id\":\"tool-1\",\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":3,\"output_tokens\":4,\"cache_read_input_tokens\":2}}")))
        anthropicConfig = An.AnthropicConfig
            { An.anthropicBaseURL = "https://api.anthropic.com"
            , An.anthropicModel = "claude-test"
            , An.anthropicKey = Just "ak"
            , An.anthropicVersion = "2023-06-01"
            , An.anthropicMaxTokens = 1024
            , An.anthropicToolChoice = Just "auto"
            , An.anthropicTools = [An.AnthropicTool "echo" "Echo" (JObject [("type", JString "object")])]
            , An.anthropicTransport = anthropicTransport
            }
        messages = [A.Message "system" "be brief" [] "", A.Message "user" "hi" [] ""]
    anthropicResult <- An.generateAnthropic anthropicConfig messages
    case anthropicResult of
        Left err -> fail ("anthropic adapter: " ++ A.errorMessage err)
        Right response -> do
            assert "anthropic content" (A.responseContent response == "hello")
            assert "anthropic usage" (A.inputTokens response == 3 && A.outputTokens response == 4)
            case A.responseToolCalls response of
                [call] -> do
                    assert "anthropic call id" (A.toolCallId call == "tool-1")
                    assert "anthropic call name" (A.toolCallName call == "echo")
                    assert "anthropic arguments" (A.toolCallArguments call == JObject [("text", JString "hi")])
                _ -> fail "anthropic call"
    request <- readIORef capturedAnthropic
    case request of
        Nothing -> fail "anthropic transport not called"
        Just http -> do
            assert "anthropic url" (O.httpURL http == "https://api.anthropic.com/v1/messages")
            assert "anthropic key" (lookup "x-api-key" (O.httpHeaders http) == Just "ak")
            let payload = json (O.httpBody http)
            assert "anthropic model" (field "model" payload == JString "claude-test")
            assert "anthropic system" (field "system" payload == JString "be brief")
            assert "anthropic tools" (length (asArray (field "tools" payload)) == 1)

    capturedStream <- newIORef Nothing
    let sseBody = concatMap (\event -> "data: " ++ event ++ "\n\n")
            [ "{\"type\":\"message_start\",\"message\":{\"usage\":{\"input_tokens\":4,\"cache_read_input_tokens\":1}}}"
            , "{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}"
            , "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"he\"}}"
            , "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"llo\"}}"
            , "{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"call-1\",\"name\":\"echo\",\"input\":{}}}"
            , "{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"text\\\":\"}}"
            , "{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"\\\"hi\\\"}\"}}"
            , "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"},\"usage\":{\"output_tokens\":2}}"
            , "{\"type\":\"message_stop\"}"
            ]
        streamTransport = O.Transport (\request -> do
            writeIORef capturedStream (Just request)
            pure (Right (O.HttpResponse 200 sseBody)))
        streamConfig = anthropicConfig { An.anthropicTransport = streamTransport }
    deltas <- newIORef ([] :: [String])
    streamResult <- An.generateAnthropicStream streamConfig messages
        (\delta -> modifyIORef' deltas (++ [delta]))
    case streamResult of
        Left err -> fail ("anthropic stream: " ++ A.errorMessage err)
        Right response -> do
            assert "anthropic stream content" (A.responseContent response == "hello")
            assert "anthropic stream usage" (A.inputTokens response == 4 && A.outputTokens response == 2)
            case A.responseToolCalls response of
                [call] -> do
                    assert "anthropic stream call id" (A.toolCallId call == "call-1")
                    assert "anthropic stream call name" (A.toolCallName call == "echo")
                    assert "anthropic stream arguments" (A.toolCallArguments call == JObject [("text", JString "hi")])
                _ -> fail "anthropic stream call"
    emitted <- readIORef deltas
    assert "anthropic stream deltas" (emitted == ["he", "llo"])
    streamRequest <- readIORef capturedStream
    case streamRequest of
        Nothing -> fail "anthropic stream transport not called"
        Just http -> do
            assert "anthropic stream accept" (lookup "Accept" (O.httpHeaders http) == Just "text/event-stream")
            assert "anthropic stream flag" (field "stream" (json (O.httpBody http)) == JBool True)

    capturedGemini <- newIORef Nothing
    let geminiTransport = O.Transport (\request -> do
            writeIORef capturedGemini (Just request)
            pure (Right (O.HttpResponse 200 "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hello\"},{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}")))
        geminiConfig = G.GeminiConfig
            { G.geminiBaseURL = "https://generativelanguage.googleapis.com"
            , G.geminiModel = "gemini-test"
            , G.geminiKey = Just "gk"
            , G.geminiMaxOutputTokens = 0
            , G.geminiToolChoice = Just "auto"
            , G.geminiTools = [G.GeminiTool "echo" "Echo" (JObject [("type", JString "object")])]
            , G.geminiTransport = geminiTransport
            }
    geminiResult <- G.generateGemini geminiConfig messages
    case geminiResult of
        Left err -> fail ("gemini adapter: " ++ A.errorMessage err)
        Right response -> do
            assert "gemini content" (A.responseContent response == "hello")
            assert "gemini usage" (A.inputTokens response == 3 && A.outputTokens response == 4)
            case A.responseToolCalls response of
                [call] -> assert "gemini call name" (A.toolCallName call == "echo")
                _ -> fail "gemini call"
    geminiRequest <- readIORef capturedGemini
    case geminiRequest of
        Nothing -> fail "gemini transport not called"
        Just http -> do
            assert "gemini url" (":generateContent" `isInfixOf` O.httpURL http)
            assert "gemini key" (lookup "x-goog-api-key" (O.httpHeaders http) == Just "gk")
            let payload = json (O.httpBody http)
            assert "gemini system" (length (asArray (field "parts" (field "system_instruction" payload))) == 1)
            assert "gemini tools" (length (asArray (field "functionDeclarations" (head (asArray (field "tools" payload))))) == 1)

    capturedGeminiStream <- newIORef Nothing
    let geminiSse = concat
            [ "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n"
            , "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"},"
            , "{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},"
            , "\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4,"
            , "\"candidatesTokenCount\":2,\"cachedContentTokenCount\":1}}"
            ]
        geminiStreamTransport = O.Transport (\request -> do
            writeIORef capturedGeminiStream (Just request)
            pure (Right (O.HttpResponse 200 geminiSse)))
        geminiStreamConfig = geminiConfig { G.geminiTransport = geminiStreamTransport }
    geminiDeltas <- newIORef ([] :: [String])
    geminiStreamResult <- G.generateGeminiStream geminiStreamConfig messages
        (\delta -> modifyIORef' geminiDeltas (++ [delta]))
    case geminiStreamResult of
        Left err -> fail ("gemini stream: " ++ A.errorMessage err)
        Right response -> do
            assert "gemini stream content" (A.responseContent response == "hello")
            assert "gemini stream usage" (A.inputTokens response == 4 && A.outputTokens response == 2)
            case A.responseToolCalls response of
                [call] -> do
                    assert "gemini stream call name" (A.toolCallName call == "echo")
                    assert "gemini stream arguments" (A.toolCallArguments call == JObject [("text", JString "hi")])
                _ -> fail "gemini stream call"
    emitted <- readIORef geminiDeltas
    assert "gemini stream deltas" (emitted == ["he", "llo"])
    streamRequest <- readIORef capturedGeminiStream
    case streamRequest of
        Nothing -> fail "gemini stream transport not called"
        Just http -> do
            assert "gemini stream url" (":streamGenerateContent?alt=sse" `isInfixOf` O.httpURL http)
            assert "gemini stream accept" (lookup "Accept" (O.httpHeaders http) == Just "text/event-stream")

harmovelaTests :: IO ()
harmovelaTests = do
    captured <- newIORef ([] :: [H.HarmovelaRequest])
    let transport = H.HarmovelaTransport (\request -> do
            modifyIORef' captured (++ [request])
            pure (Right (H.HarmovelaResponse 201 "")))
        sink = H.newHarmovelaSink "http://harmovela.test/aep/api/" transport (pure 1794294000000000000)
        event = Event "tool.call" "s1" (Just "run-123") (JObject [("name", JString "echo")])
    result <- H.emitHarmovelaEvent sink event
    assert "harmovela success" (result == Right ())
    requests <- readIORef captured
    case requests of
        [request] -> do
            assert "harmovela method" (H.harmovelaMethod request == "POST")
            assert "harmovela path" (H.harmovelaURL request == "http://harmovela.test/aep/api/events")
            assert "harmovela content type" (lookup "content-type" (H.harmovelaHeaders request) == Just "application/json")
            let envelope = json (H.harmovelaBody request)
            assert "harmovela spec" (field "spec_version" envelope == JString "0.2")
            assert "harmovela id" (field "id" envelope == JString "run-123-1794294000000000000")
            assert "harmovela type" (field "type" envelope == JString "tool.call")
            assert "harmovela source" (field "source" envelope == JString "praxo-core")
            assert "harmovela created at" (field "created_at" envelope == JString "2026-11-10T07:00:00.000000000Z")
            assert "harmovela payload" (equalJson (field "payload" envelope)
                (json "{\"name\":\"echo\",\"session_id\":\"s1\",\"run_id\":\"run-123\"}"))
        _ -> fail "harmovela request count"
    customCaptured <- newIORef ([] :: [H.HarmovelaRequest])
    let customTransport = H.HarmovelaTransport (\request -> do
            modifyIORef' customCaptured (++ [request])
            pure (Right (H.HarmovelaResponse 204 "")))
        custom = (H.newHarmovelaSink "http://harmovela.test" customTransport (pure 1794294000000000000))
            { H.harmovelaSource = "custom", H.harmovelaSpecVersion = "0.3" }
        mergedEvent = Event "tool.call" "s1" Nothing
            (JObject [("name", JString "echo"), ("session_id", JString "event-side"), ("run_id", JString "old")])
    customResult <- H.emitHarmovelaEvent custom mergedEvent
    assert "harmovela custom success" (customResult == Right ())
    customRequests <- readIORef customCaptured
    case customRequests of
        [request] -> do
            let envelope = json (H.harmovelaBody request)
            assert "harmovela custom source" (field "source" envelope == JString "custom")
            assert "harmovela custom spec" (field "spec_version" envelope == JString "0.3")
            assert "harmovela session id prefix" (take 3 (asString (field "id" envelope)) == "s1-")
            assert "harmovela merged payload" (equalJson (field "payload" envelope)
                (json "{\"name\":\"echo\",\"session_id\":\"s1\",\"run_id\":\"old\"}"))
        _ -> fail "harmovela custom request count"
    forM_ [200, 201, 204, 299] $ \status -> do
        let accepted = H.newHarmovelaSink "http://harmovela.test"
                (H.HarmovelaTransport (\_ -> pure (Right (H.HarmovelaResponse status ""))))
                (pure 1)
        acceptedResult <- H.emitHarmovelaEvent accepted event
        assert ("harmovela accepted status " ++ show status) (acceptedResult == Right ())
    let failing = H.newHarmovelaSink "http://harmovela.test"
            (H.HarmovelaTransport (\_ -> pure (Right (H.HarmovelaResponse 503 (concat (replicate 100 "service down "))))))
            (pure 1)
    failed <- H.emitHarmovelaEvent failing event
    case failed of
        Left err -> do
            assert "harmovela error code" (A.errorCode err == "HARMOVELA_HTTP")
            assert "harmovela error status" ("503" `isInfixOf` A.errorMessage err)
            assert "harmovela error body" ("service down" `isInfixOf` A.errorMessage err)
            assert "harmovela error bounded" (length (A.errorMessage err) <= 600)
        Right () -> fail "harmovela expected non-2xx error"
    let missing = H.newHarmovelaSink "" (H.HarmovelaTransport (\_ -> fail "harmovela transport called for missing base URL")) (pure 1)
    missingResult <- H.emitHarmovelaEvent missing event
    assert "harmovela missing base url" (case missingResult of Left err -> A.errorCode err == "HARMOVELA_URL"; _ -> False)

mcpTests :: IO ()
mcpTests = do
    let transport = M.McpTransport (\method params -> case method of
            "initialize" -> pure (Right (json "{\"protocolVersion\":\"2024-11-05\",\"serverInfo\":{\"name\":\"fake\"}}"))
            "tools/list" -> case field "cursor" params of
                JString "c1" -> pure (Right (json "{\"tools\":[{\"name\":\"two\"}]}"))
                _ -> pure (Right (json "{\"tools\":[{\"name\":\"echo\",\"inputSchema\":{\"type\":\"object\"}}],\"nextCursor\":\"c1\"}"))
            "tools/call" -> pure (Right (json "{\"content\":[{\"type\":\"text\",\"text\":\"ok\"}]}"))
            _ -> pure (Right (JObject [])))
    clientResult <- M.mcpClient transport "" ""
    case clientResult of
        Left err -> fail (A.errorMessage err)
        Right client -> do
            assert "mcp default client version" (M.mcpClientVersion client == "0.4.0")
            assert "mcp negotiated protocol" (M.mcpProtocolVersion client == "2024-11-05")
            tools <- M.mcpListTools client
            case tools of
                Left err -> fail (A.errorMessage err)
                Right items -> do
                    assert "mcp pagination count" (length items == 2)
                    assert "mcp tool order" (map (asString . field "name") items == ["echo", "two"])
            value <- M.mcpCallTool client "echo" (JObject [])
            assert "mcp text call" (value == Right (JString "ok"))
            M.mcpClose client
            closed <- readIORef (M.mcpClosed client)
            assert "mcp closed" closed
    let duplicateTransport = M.McpTransport (\method _ -> case method of
            "initialize" -> pure (Right (json "{\"protocolVersion\":\"2024-11-05\"}"))
            "tools/list" -> pure (Right (json "{\"tools\":[{\"name\":\"echo\"},{\"name\":\"echo\"}]}"))
            _ -> pure (Right (JObject [])))
    duplicateResult <- M.mcpClient duplicateTransport "" ""
    case duplicateResult of
        Left err -> fail (A.errorMessage err)
        Right duplicateClient -> do
            duplicateTools <- M.mcpListTools duplicateClient
            assert "mcp duplicate tool error" (case duplicateTools of
                Left err -> A.errorCode err == "MCP_DUPLICATE_TOOL"
                Right _ -> False)
    let cursorTransport = M.McpTransport (\method _ -> case method of
            "initialize" -> pure (Right (json "{\"protocolVersion\":\"2024-11-05\"}"))
            "tools/list" -> pure (Right (json "{\"tools\":[],\"nextCursor\":\"c1\"}"))
            _ -> pure (Right (JObject [])))
    cursorResult <- M.mcpClient cursorTransport "" ""
    case cursorResult of
        Left err -> fail (A.errorMessage err)
        Right cursorClient -> do
            paginated <- M.mcpListTools cursorClient
            assert "mcp repeated cursor error" (case paginated of
                Left err -> A.errorCode err == "MCP_PAGINATION"
                Right _ -> False)
    let failingTransport = M.McpTransport (\method _ -> case method of
            "initialize" -> pure (Right (json "{\"protocolVersion\":\"2024-11-05\"}"))
            "tools/call" -> pure (Right (json "{\"isError\":true}"))
            _ -> pure (Right (JObject [])))
    failingResult <- M.mcpClient failingTransport "" ""
    case failingResult of
        Left err -> fail (A.errorMessage err)
        Right failingClient -> do
            called <- M.mcpCallTool failingClient "echo" (JObject [])
            assert "mcp tool error" (case called of
                Left err -> A.errorCode err == "MCP_TOOL_ERROR"
                Right _ -> False)

seamTests :: IO ()
seamTests = do
    calls <- newIORef ([] :: [Ot.OtelRequest])
    let transport = Ot.OtelTransport (\request -> do
            modifyIORef' calls (++ [request])
            pure (Right (Ot.OtelResponse 200 "")))
        clock = pure 1794294000000000000
        sink = (Ot.newOtelSink "http://otel.test/v1/traces" transport clock)
            { Ot.otelAllowedDataKeys = ["name"] }
        event = Event "tool.call" "s1" (Just "run-123")
            (JObject [("name", JString "echo"), ("secret", JString "hidden")])
    emitted <- Ot.emitOtelEvent sink event
    assert "otel emit" (emitted == Right ())
    requests <- readIORef calls
    case requests of
        [request] -> do
            assert "otel url" (Ot.otelURL request == "http://otel.test/v1/traces")
            let payload = either error id (parseJson (Ot.otelBody request))
                resourceSpans = asArray (field "resourceSpans" payload)
            case resourceSpans of
                [resourceSpan] -> do
                    let scopeSpan = head (asArray (field "scopeSpans" resourceSpan))
                        spanValue = head (asArray (field "spans" scopeSpan))
                    assert "otel span name" (asString (field "name" spanValue) == "praxo.tool.call")
                    assert "otel trace id" (length (asString (field "traceId" spanValue)) == 32)
                    assert "otel span id" (length (asString (field "spanId" spanValue)) == 16)
                    let attributes = asArray (field "attributes" spanValue)
                        attributeValue key =
                            [ asString (field "stringValue" (field "value" item))
                            | item <- attributes
                            , asString (field "key" item) == key ]
                    assert "otel allowed data" (attributeValue "praxo.event.data.name" == ["echo"])
                    assert "otel data excluded" (null (attributeValue "praxo.event.data.secret"))
                    assert "otel correlation omitted"
                        (null (attributeValue "praxo.session.id") && null (attributeValue "praxo.run.id"))
                _ -> fail "otel resource span count"
        _ -> fail "otel request count"
    writeIORef calls []
    emittedCorrelated <- Ot.emitOtelEvent (sink { Ot.otelIncludeCorrelationIds = True }) event
    assert "otel correlated emit" (emittedCorrelated == Right ())
    correlatedRequests <- readIORef calls
    case correlatedRequests of
        [request] -> do
            let payload = either error id (parseJson (Ot.otelBody request))
                spanValue = head (asArray (field "spans" (head (asArray (field "scopeSpans"
                    (head (asArray (field "resourceSpans" payload))))))))
                attributes = asArray (field "attributes" spanValue)
                attributeValue key =
                    [ asString (field "stringValue" (field "value" item))
                    | item <- attributes
                    , asString (field "key" item) == key ]
            assert "otel correlated session" (attributeValue "praxo.session.id" == ["s1"])
            assert "otel correlated run" (attributeValue "praxo.run.id" == ["run-123"])
        _ -> fail "otel correlated request count"
    let failing = (Ot.newOtelSink "http://otel.test/v1/traces"
            (Ot.OtelTransport (\_ -> pure (Right (Ot.OtelResponse 503 "down"))))
            clock)
    failed <- Ot.emitOtelEvent failing event
    assert "otel error" (case failed of
        Left err -> A.errorCode err == "OTEL_HTTP"
        Right () -> False)

    assert "otel metrics default endpoint"
        (Ot.defaultOtelMetricsEndpoint == "http://127.0.0.1:4318/v1/metrics")
    metricCalls <- newIORef ([] :: [Ot.OtelRequest])
    let metricTransport = Ot.OtelTransport (\request -> do
            modifyIORef' metricCalls (++ [request])
            pure (Right (Ot.OtelResponse 200 "")))
        metrics = Ot.newOtelMetrics "http://otel.test/v1/metrics" metricTransport clock
    recorded <- Ot.recordOtelFailure metrics
        [("code", "AGENT_MAX_STEPS"), ("category", "resource"), ("operation", "run.execute")]
    assert "otel metrics recorded" (recorded == Right ())
    metricRequests <- readIORef metricCalls
    case metricRequests of
        [request] -> do
            assert "otel metrics url" (Ot.otelURL request == "http://otel.test/v1/metrics")
            assert "otel metrics content type"
                (lookup "content-type" (Ot.otelHeaders request) == Just "application/json")
            let payload = either error id (parseJson (Ot.otelBody request))
                resourceMetric = head (asArray (field "resourceMetrics" payload))
                scopeMetric = head (asArray (field "scopeMetrics" resourceMetric))
                metricValue = head (asArray (field "metrics" scopeMetric))
                sumValue = field "sum" metricValue
                point = head (asArray (field "dataPoints" sumValue))
                attributes = asArray (field "attributes" point)
                attributePairs =
                    [ (asString (field "key" item), asString (field "stringValue" (field "value" item)))
                    | item <- attributes ]
            assert "otel metric name"
                (asString (field "name" metricValue) == "praxo.execution.failures")
            assert "otel metric unit" (asString (field "unit" metricValue) == "{failure}")
            assert "otel metric temporality"
                (field "aggregationTemporality" sumValue == JNumber 2)
            assert "otel metric monotonic" (field "isMonotonic" sumValue == JBool True)
            assert "otel metric point value" (asString (field "asInt" point) == "1")
            let expectedStamp = "1794294000000000000"
            assert "otel metric timestamps"
                (asString (field "startTimeUnixNano" point) == expectedStamp
                    && asString (field "timeUnixNano" point) == expectedStamp)
            assert "otel metric bounded labels"
                (attributePairs ==
                    [ ("code", "AGENT_MAX_STEPS")
                    , ("category", "resource")
                    , ("operation", "run.execute")
                    ])
        _ -> fail "otel metrics request count"
    invalidCalls <- newIORef (0 :: Int)
    let rejectingMetrics = Ot.newOtelMetrics "http://otel.test/v1/metrics"
            (Ot.OtelTransport (\_ -> modifyIORef' invalidCalls (+ 1)
                >> pure (Right (Ot.OtelResponse 200 "")))) clock
    rejected <- Ot.recordOtelFailure rejectingMetrics
        [ ("code", "AGENT_MAX_STEPS"), ("category", "resource")
        , ("operation", "run.execute"), ("run_id", "run-123") ]
    assert "otel metrics rejects unbounded labels" (case rejected of
        Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS"
        Right () -> False)
    rejectedEmpty <- Ot.recordOtelFailure rejectingMetrics
        [ ("code", "AGENT_MAX_STEPS"), ("category", "resource"), ("operation", "") ]
    assert "otel metrics rejects empty labels" (case rejectedEmpty of
        Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS"
        Right () -> False)
    invalidCount <- readIORef invalidCalls
    assert "otel metrics rejected before transport" (invalidCount == 0)
    failingMetrics <- Ot.recordOtelFailure (Ot.newOtelMetrics "http://otel.test/v1/metrics"
            (Ot.OtelTransport (\_ -> pure (Right (Ot.OtelResponse 503
                (concat (replicate 60 "unavailable ")))))) clock)
        [("code", "AGENT_MAX_STEPS"), ("category", "resource"), ("operation", "run.execute")]
    assert "otel metrics non-2xx error" (case failingMetrics of
        Left err -> A.errorCode err == "OTEL_HTTP" && length (A.errorMessage err) <= 600
        Right () -> False)

    let retriever query limit = pure (Right
            [R.Document "doc-1" (query ++ ":" ++ show limit) [] 0.5])
    documents <- R.retrieveDocuments retriever "hello" 3
    assert "retriever" (case documents of
        Right [document] -> R.documentContent document == "hello:3"
            && R.documentScore document == 0.5
        _ -> False)

    let request = D.SubagentRequest "parent" "child" "do" "fork"
        runner _ = pure (Right (D.SubagentResult "" "" "done"))
    completed <- D.subagentRun runner request
    assert "delegation completed" (case completed of
        Right task -> D.subagentStatus task == "completed"
            && D.subagentTaskOutput task == "done"
            && D.subagentTaskMode task == "fork"
        Left _ -> False)
    let failingRunner _ = pure (Left (A.AgentError "TEST" "boom"))
    failedTask <- D.subagentRun failingRunner request
    assert "delegation failed" (case failedTask of
        Right task -> D.subagentStatus task == "failed"
            && "boom" `isInfixOf` D.subagentTaskError task
        Left _ -> False)
    invalid <- D.subagentRun runner (D.SubagentRequest "" "child" "do" "isolated")
    assert "delegation invalid" (case invalid of
        Left err -> A.errorCode err == "SUBAGENT_INVALID"
        Right _ -> False)

portableConfigTests :: IO ()
portableConfigTests = do
    fixtureManifestTests
    portableMcpBindingTest
    portableAssemblyTests
    portableAssemblyBindingTest

fixtureManifestTests :: IO ()
fixtureManifestTests = do
    repositoryManifest <- doesFileExist "../../spec/portable-config/fixtures/manifest.json"
    let base = if repositoryManifest then "../../spec/portable-config/" else "tests/fixtures/portable-config/"
    forM_ ["manifest.json", "mcp-manifest.json"] $ \manifestName -> do
        raw <- readFile (base ++ "fixtures/" ++ manifestName)
        let manifest = json raw
            cases = asArray (field "cases" manifest)
        forM_ cases $ \item -> do
            let file = asString (field "file" item)
                allow = case field "hostAllowNoPolicy" item of
                    JBool value -> value
                    _ -> False
                expected = [ asString (field "code" entry) | entry <- asArray (field "expect" item) ]
                valid = case field "valid" item of
                    JBool value -> value
                    _ -> False
                fixturePath = base ++ file
            diagnostics <- PC.validateFile allow fixturePath
            if valid
                then do
                    assert ("portable fixture valid " ++ file) (null diagnostics)
                    loaded <- PC.loadFile allow fixturePath
                    assert ("portable fixture load " ++ file) (isRight loaded)
                else do
                    let codes = map PC.diagnosticCode diagnostics
                    assert ("portable fixture diagnostics " ++ file ++ " " ++ show expected)
                        (all (`elem` codes) expected)

portableMcpBindingTest :: IO ()
portableMcpBindingTest = do
    repositoryManifest <- doesFileExist "../../spec/portable-config/fixtures/manifest.json"
    let base = if repositoryManifest then "../../spec/portable-config/" else "tests/fixtures/portable-config/"
    raw <- readFile (base ++ "valid/with-mcp-servers.json")
    case PC.load False raw of
        Left diagnostics -> fail ("MCP fixture load: " ++ show (map PC.diagnosticCode diagnostics))
        Right config -> do
            let model = PA.ModelBinding
                    { PA.bindingGenerate = \_ -> pure (Right (A.Response "ok" [] 0 0))
                    , PA.bindingGenerateStream = Nothing
                    }
                tool = PA.ToolBinding
                    { PA.bindingToolInvoke = \_ -> pure (Right JNull)
                    }
                bindings resolved = PA.Bindings
                    { PA.bindingModel = \_ _ _ -> pure (Right model)
                    , PA.bindingTool = \_ _ -> pure (Right tool)
                    , PA.bindingPolicy = Just (\_ -> pure (Right (\_ -> True)))
                    , PA.bindingCapabilities = ["final-tool-reauthorization"]
                    , PA.bindingExtensions = []
                    , PA.bindingExtensionInstaller = Nothing
                    , PA.bindingMcpServer = resolved
                    }
            missing <- PA.assemble Nothing (bindings Nothing) config
            assert "portable MCP binding unresolved"
                (case missing of
                    Left diagnostics -> any ((== "CONFIG_BINDING_UNRESOLVED") . PC.diagnosticCode) diagnostics
                    Right _ -> False)
            bound <- PA.assemble Nothing
                (bindings (Just (\identifier bindingName -> pure (Right
                    (identifier, bindingName, ["tools.list", "tools.call"])))))
                config
            case bound of
                Left diagnostics -> fail ("portable MCP assembly: " ++ show (map PC.diagnosticCode diagnostics))
                Right (_, report) -> do
                    assert "portable MCP server report"
                        (PA.reportMcpServers report == ["calendar.calendar-read.v1"]
                            && null (PA.reportSkippedMcpServers report))

portableAssemblyTests :: IO ()
portableAssemblyTests = do
    let document = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.3.0\",\"agent\":{\"model\":{\"adapter\":\"test\",\"model\":\"demo\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.test.v1\"},\"toolScope\":{\"mode\":\"named\",\"names\":[\"echo\"]}},\"tools\":[{\"name\":\"echo\",\"binding\":\"tool.echo.v1\"}],\"limits\":{\"maxSteps\":3},\"requirements\":[\"cap.test\"]},\"extensions\":[{\"id\":\"ext.demo.v1\",\"required\":true,\"config\":{\"x\":1}}]}"
    case PC.load False document of
        Left diagnostics -> fail ("portable assembly load: " ++ show (map PC.diagnosticCode diagnostics))
        Right config -> do
            events <- newIORef ([] :: [String])
            let installer = PA.ExtensionInstaller
                    { PA.extensionPlan = \identifier value -> do
                        modifyIORef' events (++ ["plan:" ++ identifier])
                        pure (Right (PA.ExtensionPlan identifier value))
                    , PA.extensionInstall = \plan -> do
                        modifyIORef' events (++ ["install:" ++ PA.planExtensionId plan])
                        pure (Right (PA.InstalledExtension (PA.planExtensionId plan) (PA.planExtensionConfig plan)))
                    , PA.extensionActivate = \installed -> do
                        modifyIORef' events (++ ["activate:" ++ PA.installedExtensionId installed])
                        pure (Right ())
                    , PA.extensionCleanup = \installed ->
                        modifyIORef' events (++ ["cleanup:" ++ PA.installedExtensionId installed])
                    }
                model = PA.ModelBinding
                    { PA.bindingGenerate = \_ -> pure (Right (A.Response "ok" [] 1 1))
                    , PA.bindingGenerateStream = Nothing
                    }
                tool = PA.ToolBinding
                    { PA.bindingToolInvoke = \call -> pure (Right (JString (A.toolCallName call))) }
                bindings = PA.Bindings
                    { PA.bindingModel = \_ _ _ -> pure (Right model)
                    , PA.bindingTool = \_ _ -> pure (Right tool)
                    , PA.bindingPolicy = Just (\_ -> pure (Right (\_ -> True)))
                    , PA.bindingCapabilities = ["cap.test"]
                    , PA.bindingExtensions = []
                    , PA.bindingExtensionInstaller = Just installer
                    , PA.bindingMcpServer = Nothing
                    }
            result <- PA.assemble (Just 5) bindings config
            case result of
                Left diagnostics -> fail ("portable assembly: " ++ show (map PC.diagnosticCode diagnostics))
                Right (options, report) -> do
                    assert "portable assembly maxSteps" (A.maxSteps options == 3)
                    assert "portable assembly scope" (A.allowedTools options == ["echo"])
                    assert "portable assembly policy" (A.requirePolicy options)
                    assert "portable assembly extensions" (PA.reportExtensions report == ["ext.demo.v1"])
                    eventsValue <- readIORef events
                    assert "portable assembly lifecycle"
                        (eventsValue == ["plan:ext.demo.v1", "install:ext.demo.v1", "activate:ext.demo.v1"])
                    runResult <- A.runAgent options [] "hello"
                    assert "portable assembly run" (case runResult of
                        Right value -> A.runOutput value == "ok"
                        Left _ -> False)
            ceilingResult <- PA.assemble (Just 2) bindings config
            assert "portable assembly ceiling" (case ceilingResult of
                Left items -> any ((== "CONFIG_LIMIT_EXCEEDS_CEILING") . PC.diagnosticCode) items
                Right _ -> False)
            capabilityResult <- PA.assemble (Just 5) (bindings { PA.bindingCapabilities = [] }) config
            assert "portable assembly capability" (case capabilityResult of
                Left items -> any ((== "CONFIG_CAPABILITY_UNSUPPORTED") . PC.diagnosticCode) items
                Right _ -> False)

portableAssemblyBindingTest :: IO ()
portableAssemblyBindingTest = do
    originalCalls <- newIORef (0 :: Int)
    replacementCalls <- newIORef (0 :: Int)
    registry <- newIORef [("echo", "original"), ("zebra", "zebra")]
    let document = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.3.0\",\"agent\":{\"model\":{\"adapter\":\"test\",\"model\":\"demo\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.test.v1\"},\"toolScope\":{\"mode\":\"all-registered\"}},\"tools\":[{\"name\":\"zebra\",\"binding\":\"tool.zebra.v1\"},{\"name\":\"echo\",\"binding\":\"tool.echo.v1\"}]}}"
    case PC.load False document of
        Left diagnostics -> fail ("portable binding load: " ++ show (map PC.diagnosticCode diagnostics))
        Right config -> do
            step <- newIORef (0 :: Int)
            let call = A.ToolCall "c1" "echo" JNull
                model = PA.ModelBinding
                    { PA.bindingGenerate = \_ -> do
                        current <- readIORef step
                        writeIORef step (current + 1)
                        pure (Right (if current == 0
                            then A.Response "" [call] 0 0
                            else A.Response "done" [] 0 0))
                    , PA.bindingGenerateStream = Nothing
                    }
                originalTool = PA.ToolBinding
                    { PA.bindingToolInvoke = \_ -> do
                        modifyIORef' originalCalls (+1)
                        pure (Right (JString "original"))
                    }
                replacementTool = PA.ToolBinding
                    { PA.bindingToolInvoke = \_ -> do
                        modifyIORef' replacementCalls (+1)
                        pure (Right (JString "replacement"))
                    }
                otherTool = PA.ToolBinding
                    { PA.bindingToolInvoke = \_ -> pure (Right JNull)
                    }
                bindings = PA.Bindings
                    { PA.bindingModel = \_ _ _ -> pure (Right model)
                    , PA.bindingTool = \name _ -> do
                        entries <- readIORef registry
                        pure $ case lookup name entries of
                            Just "original" -> Right originalTool
                            Just "replacement" -> Right replacementTool
                            Just _ -> Right otherTool
                            Nothing -> Left (PC.Diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["agent", "tools"] "missing tool binding")
                    , PA.bindingPolicy = Just (\_ -> pure (Right (\_ -> True)))
                    , PA.bindingCapabilities = []
                    , PA.bindingExtensions = []
                    , PA.bindingExtensionInstaller = Nothing
                    , PA.bindingMcpServer = Nothing
                    }
            assembled <- PA.assemble Nothing bindings config
            case assembled of
                Left diagnostics -> fail ("portable binding assemble: " ++ show (map PC.diagnosticCode diagnostics))
                Right (options, _) -> do
                    assert "portable binding sorted scope"
                        (A.allowedTools options == ["echo", "zebra"])
                    writeIORef registry [("echo", "replacement"), ("zebra", "zebra")]
                    runResult <- A.runAgent options [] "go"
                    assert "portable binding output"
                        (case runResult of Right result -> A.runOutput result == "done"; _ -> False)
                    original <- readIORef originalCalls
                    replacement <- readIORef replacementCalls
                    assert "portable binding original tool invoked" (original == 1 && replacement == 0)

patternTests :: IO ()
patternTests = do
    let matches patternText value = matchPattern patternText value == Right True
        rejects patternText = isLeft (matchPattern patternText "a")
        schemaFor patternText = JObject [("type", JString "string"), ("pattern", JString patternText)]
        schemaMatches patternText value = validateSchema (schemaFor patternText) (JString value) == Right []
        schemaRejectsPattern patternText = isLeft (validateSchema (schemaFor patternText) (JString "a"))
    assert "pattern end anchor newline" (matches "^a+$" "aaa" && not (matches "^a+$" "aaa\n"))
    assert "pattern whole text anchors"
        (not (matches "a$" "a\n") && matches "a$" "ba" && matches "^a" "ab" && not (matches "^a" "ba"))
    assert "pattern dot unicode code point"
        (matches "^.$" "\x1F600" && not (matches "^.$" "\n")
            && matches "^..$" "\x1F600\x00e9" && not (matches "^.$" "\x1F600\x1F600"))
    assert "pattern ascii shorthand classes"
        (matches "^\\d+$" "123" && not (matches "^\\d+$" "\x0663")
            && matches "^\\w+$" "abc_1" && not (matches "^\\w+$" "caf\x00e9")
            && matches "^\\s$" " " && not (matches "^\\s$" "\x00a0"))
    assert "pattern negated shorthand classes"
        (matches "^\\D+$" "abc" && not (matches "^\\D+$" "1")
            && matches "^\\W+$" "\x00e9!" && not (matches "^\\W+$" "a")
            && matches "^\\S+$" "abc" && not (matches "^\\S+$" " "))
    assert "pattern word boundaries"
        (matches "^\\bword\\b$" "word" && not (matches "^\\bword\\b$" "xword")
            && matches "^a\\Bb$" "ab" && not (matches "^\\bfoo\\b$" "\x00e9foo"))
    assert "pattern unicode literal and range"
        (matches "^\x00e9$" "\x00e9" && matches "^[\x00e9-\x00ea]+$" "\x00e9\x00ea"
            && not (matches "^[\x00e9-\x00ea]$" "e"))
    assert "pattern grouping and alternation"
        (matches "(a|b)" "a" && matches "foo|bar" "xxbarxx"
            && matches "^(foo|bar)+$" "foobar" && matches "(?:ab)+" "abab"
            && matches "^(a|bc)+$" "abc" && matches "^(a|)$" "")
    assert "pattern quantifiers"
        (matches "^a{2,3}$" "aaa" && not (matches "^a{2,3}$" "a") && not (matches "^a{2,3}$" "aaaa")
            && matches "^a{2,}$" "aaaa" && matches "^a{2}$" "aa" && matches "^a{0}$" ""
            && matches "^a{1,1000}$" "aaa" && matches "^a*?b$" "aaab" && matches "^a+?$" "aaa")
    assert "pattern escapes"
        (matches "^\\n$" "\n" && matches "^\\r\\t\\f$" "\r\t\f"
            && matches "^\\x41$" "A" && matches "^\\xE9$" "\x00e9"
            && matches "^a\\.b$" "a.b" && not (matches "^a\\.b$" "axb")
            && matches "^\\[\\]$" "[]")
    assert "pattern escaped punctuation"
        (matches "^a\\-b$" "a-b" && matches "^\\$$" "$" && matches "^\\\\$" "\\")
    let realWorld =
            [ ("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[a-z][0-9]+$", "com.example.echo.v1")
            , ("^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3")
            , ("^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1")
            , ("^[a-z0-9][a-z0-9.-]*$", "example.com")
            , ("^https?://", "https://example.com")
            , ("^(foo|bar)+$", "foobar")
            , ("^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b+tag@example.com")
            , ("^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18")
            , ("^(ab+c)+$", "abbcabc")
            , ("^[a-z]+([0-9]+)?$", "abc123")
            ]
    forM_ realWorld $ \(patternText, value) -> do
        assert ("real-world pattern matches " ++ patternText) (matches patternText value)
        assert ("real-world schema accepts " ++ patternText) (schemaMatches patternText value)
    let pathological =
            [ "(a+)+$"
            , "(a*)*"
            , "(a|a)+$"
            , "(a|aa)+$"
            , "(a?)+"
            , "(\\w+|\\d+)+$"
            , "a+a+a+a+b"
            , "(a{2,3})+"
            , replicate 40 '(' ++ "a" ++ replicate 40 ')'
            ]
    forM_ pathological $ \patternText -> do
        assert ("pathological pattern rejected " ++ patternText) (rejects patternText)
        assert ("pathological schema rejects " ++ patternText) (schemaRejectsPattern patternText)
    assert "pattern allows three overlapping quantifiers" (matches "^a+a+a+$" "aaaa")
    assert "pattern allows disjoint quantifiers" (matches "^a+b+c+d+$" "abcd")
    assert "pattern allows group nesting below limit" (matches (replicate 31 '(' ++ "a" ++ replicate 31 ')') "a")
    assert "pattern rejects group nesting at limit" (rejects (replicate 32 '(' ++ "a" ++ replicate 32 ')'))
    assert "pattern repeat limit accepted" (matchPattern "a{1000}" "a" == Right False)
    assert "pattern repeat limit rejected"
        (rejects "a{1001}" && rejects "a{1,1001}" && rejects "a{1001,}")
    let unsupportedPatterns =
            [ "a(?=b)", "(?<=a)b", "(?<!a)b", "a(?!b)"
            , "(a)\\1", "\\1", "(a)\\g{1}"
            , "(?i)a", "(?m)^a", "(?P<name>a)", "(?<name>a)"
            , "[[:alpha:]]", "a*+", "a++", "a?+", "a{2}+", "a{2,3}+"
            , "\\q", "\\p{L}", "\\P{L}", "\\p{Han}", "\\A", "a\\z", "a\\Z"
            , "\\v", "\\a", "\\x{41}", "\\x4", "\\xGG", "\\u0041", "\\b*"
            , "a{", "a{}", "a{,3}", "a{3", "a{3,2}", "a{3,x}", "a**", "a*{2}", "a{2}{3}"
            , "(?:a", "a)", "(", ")", "((a)", "[a", "a]", "[]", "[^]"
            , "[a-\\d]", "[\\D]", "{2}a", "*a"
            ]
    forM_ unsupportedPatterns $ \patternText -> do
        assert ("unsupported pattern rejected " ++ patternText) (rejects patternText)
        assert ("unsupported schema pattern rejected " ++ patternText) (schemaRejectsPattern patternText)
    assert "schema maximum zero compatibility" (null (validation "{\"type\":\"number\",\"maximum\":0}" "100"))
    assert "schema maximum nonzero enforced" (not (null (validation "{\"type\":\"number\",\"maximum\":5}" "6")))
    assert "schema unicode length counts code points"
        (null (validation "{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}" "\"\\ud83d\\ude00\\u00e9\"")
            && not (null (validation "{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}" "\"\\ud83d\\ude00\"")))
    assert "schema bare enum enforces membership"
        (null (validation "{\"enum\":[\"a\",null]}" "null")
            && not (null (validation "{\"enum\":[\"a\"]}" "null")))
    assert "schema enum distinguishes booleans and numbers"
        (null (validation "{\"enum\":[1]}" "1.0")
            && not (null (validation "{\"enum\":[1]}" "true"))
            && not (null (validation "{\"enum\":[true]}" "1")))
    forM_ [ "[]", "{\"maxLength\":1.5}", "{\"maxLength\":-1}", "{\"maxLength\":\"2\"}"
          , "{\"maximum\":\"x\"}", "{\"enum\":{}}", "{\"required\":[\"a\",1]}"
          , "{\"pattern\":42}", "{\"properties\":{\"a\":null}}", "{\"items\":{\"type\":42}}"
          ] $ \definition ->
        assert ("schema rejects malformed shape " ++ definition) (isLeft (validateSchema (json definition) JNull))

assert :: String -> Bool -> IO ()
assert label condition = unless condition (fail label)

pluginProcessTests :: IO ()
pluginProcessTests = do
    python <- findExecutable "python"
    case python of
        Nothing -> putStrLn "plugin process: python not found, skipping"
        Just interpreter -> do
            let config = PP.PluginProcessConfig
                    { PP.pluginId = "com.example.echo"
                    , PP.pluginPath = interpreter
                    , PP.pluginArgs = ["tests/fixtures/process_plugin.py"]
                    , PP.pluginDir = Nothing
                    , PP.pluginEnv = Nothing
                    , PP.pluginToken = ""
                    , PP.pluginTokenEnvVar = ""
                    , PP.pluginStartTimeout = 2000
                    , PP.pluginInvokeTimeout = 5000
                    , PP.pluginGracePeriod = 1000
                    }
            started <- PP.startPluginProcess config
            case started of
                Left err -> fail ("plugin process start: " ++ PP.processMessage err)
                Right host -> do
                    slow <- PP.invokePluginProcess config host "tool.provider" "slow" ""
                    assert "plugin slow completes within millisecond timeout" (isRight slow)
                    isolated <- PP.invokePluginProcess config host "tool.provider" "env" "PATH"
                    assert "plugin default environment isolated" (isolated == Right "")
                    token <- PP.invokePluginProcess config host "tool.provider" "env" "PRAXOVELA_PLUGIN_TOKEN"
                    assert "plugin token environment present" (isRight token && token /= Right "")
                    PP.stopPluginProcess config host
            let explicitConfig = config { PP.pluginEnv = Just [("PRAXO_TEST_ENV", "replaced")] }
            explicit <- PP.startPluginProcess explicitConfig
            case explicit of
                Left err -> fail ("plugin explicit environment start: " ++ PP.processMessage err)
                Right host -> do
                    value <- PP.invokePluginProcess explicitConfig host "tool.provider" "env" "PRAXO_TEST_ENV"
                    assert "plugin explicit environment present" (value == Right "replaced")
                    parent <- PP.invokePluginProcess explicitConfig host "tool.provider" "env" "PATH"
                    assert "plugin parent environment excluded" (parent == Right "")
                    PP.stopPluginProcess explicitConfig host
            let timeoutConfig = config { PP.pluginInvokeTimeout = 100 }
            timed <- PP.startPluginProcess timeoutConfig
            case timed of
                Left err -> fail ("plugin timeout environment start: " ++ PP.processMessage err)
                Right host -> do
                    result <- PP.invokePluginProcess timeoutConfig host "tool.provider" "block" ""
                    assert "plugin timeout returns TIMEOUT" (case result of
                        Left errorValue -> PP.processCode errorValue == "TIMEOUT"
                        Right _ -> False)
                    after <- PP.invokePluginProcess timeoutConfig host "tool.provider" "echo" "{}"
                    assert "plugin timeout clears active state" (case after of
                        Left errorValue -> PP.processCode errorValue == "NOT_ACTIVE"
                        Right _ -> False)
                    PP.stopPluginProcess timeoutConfig host

json :: String -> Json
json = either error id . parseJson

validation :: String -> String -> [ValidationError]
validation schema value = either error id (validateSchema (json schema) (json value))

set :: String -> Json -> Json -> Json
set key value object = JObject ((key, value) : filter ((/= key) . fst) (asObject object))
