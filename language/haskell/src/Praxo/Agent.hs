module Praxo.Agent (AgentError(..), ToolCall(..), ToolSpec(..), SpecProvider(..), Tool(..), Action(..), Interrupt(..), InterruptDecision(..), InterruptHandler, InterruptApproval, interruptApprove, interruptEdit, interruptReject, interruptRespond, Message(..), Response(..), StreamPart(..), AgentOptions(..), RunResult(..), ExecutionCorrelation(..), currentCorrelation, runAgent) where

import Control.Concurrent (ThreadId, myThreadId)
import Control.Exception (Exception, SomeException, evaluate, finally, fromException, try)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (isNothing)
import Data.Time.Clock.POSIX (getPOSIXTime, posixSecondsToUTCTime)
import Data.Time.Format (defaultTimeLocale, formatTime)
import System.IO.Unsafe (unsafePerformIO)

import Praxo.Json (Json(..), encodeJson)
import qualified Praxo.Execution as EX

interruptApprove :: String
interruptApprove = "approve"

interruptEdit :: String
interruptEdit = "edit"

interruptReject :: String
interruptReject = "reject"

interruptRespond :: String
interruptRespond = "respond"

data AgentError = AgentError { errorCode :: String, errorMessage :: String } deriving (Eq, Show)
instance Exception AgentError
data ToolCall = ToolCall { toolCallId :: String, toolCallName :: String, toolCallArguments :: Json } deriving (Eq, Show)
data ToolSpec = ToolSpec
    { toolSpecName :: String
    , toolSpecDescription :: String
    , toolSpecParameters :: Json
    , toolSpecRisk :: String
    } deriving (Eq, Show)
class SpecProvider a where
    spec :: a -> ToolSpec
data Tool = Tool
    { toolName :: String
    , toolDescription :: String
    , toolParameters :: Maybe Json
    , toolRisk :: Maybe String
    } deriving (Eq, Show)
instance SpecProvider Tool where
    spec tool = ToolSpec
        { toolSpecName = toolName tool
        , toolSpecDescription = toolDescription tool
        , toolSpecParameters = maybe (JObject [("type", JString "object")]) id (toolParameters tool)
        , toolSpecRisk = maybe "" id (toolRisk tool)
        }
data Action = Action { actionKind :: String, actionSessionId :: String, actionToolName :: String, actionArguments :: Json } deriving (Eq, Show)
data Interrupt = Interrupt { interruptRunId :: String, interruptSessionId :: String, interruptCall :: ToolCall } deriving (Eq, Show)
data InterruptDecision = InterruptDecision { interruptAction :: String, interruptArguments :: Maybe Json, interruptResponse :: String, interruptReason :: String } deriving (Eq, Show)
type InterruptHandler = Interrupt -> IO InterruptDecision
type InterruptApproval = Interrupt -> IO Bool
data Message = Message { messageRole :: String, messageContent :: String, messageToolCalls :: [ToolCall], messageToolCallId :: String } deriving (Eq, Show)
data Response = Response { responseContent :: String, responseToolCalls :: [ToolCall], inputTokens :: Integer, outputTokens :: Integer } deriving (Eq, Show)
data StreamPart = StreamPart
    { streamPartRunId :: String
    , streamPartSessionId :: String
    , streamPartKind :: String
    , streamPartStep :: Int
    , streamPartData :: Json
    , streamPartAt :: String
    } deriving (Eq, Show)
data AgentOptions = AgentOptions { generate :: [Message] -> IO (Either AgentError Response), invoke :: ToolCall -> IO (Either AgentError Json), emit :: String -> IO (Either AgentError ()), maxSteps :: Int, maxTokens :: Integer, policy :: Maybe (Action -> Bool), allowedTools :: [String], requirePolicy :: Bool, requireToolScope :: Bool, runId :: String, sessionId :: String, interruptOn :: [String], onInterruptDecision :: Maybe InterruptHandler, onInterrupt :: Maybe InterruptApproval, beforeTool :: Maybe (ToolCall -> IO (Either AgentError ToolCall)), onDelta :: Maybe (String -> IO ()), generateStream :: Maybe ([Message] -> (String -> IO ()) -> IO (Either AgentError Response)), onStream :: Maybe (StreamPart -> IO (Either AgentError ())), deadline :: Maybe Double, outcomeLedger :: Maybe EX.OutcomeLedger }
data RunResult = RunResult { runOutput :: String, runSteps :: Int, runInputTokens :: Integer, runOutputTokens :: Integer, runMessages :: [Message] } deriving (Eq, Show)
data ExecutionCorrelation = ExecutionCorrelation
    { correlationRunId :: String
    , correlationRootRunId :: String
    , correlationParentRunId :: String
    , correlationSessionId :: String
    } deriving (Eq, Show)

{-# NOINLINE correlationStateRef #-}
correlationStateRef :: IORef (Map ThreadId (Maybe ExecutionCorrelation))
correlationStateRef = unsafePerformIO (newIORef Map.empty)

{-# NOINLINE correlationSequenceRef #-}
correlationSequenceRef :: IORef Int
correlationSequenceRef = unsafePerformIO (newIORef 0)

currentCorrelation :: IO (Maybe ExecutionCorrelation)
currentCorrelation = do
    thread <- myThreadId
    state <- readIORef correlationStateRef
    pure (Map.findWithDefault Nothing thread state)

withExecutionCorrelation :: ExecutionCorrelation -> IO a -> IO a
withExecutionCorrelation correlation action = do
    thread <- myThreadId
    previous <- currentCorrelation
    atomicModifyIORef' correlationStateRef (\state -> (Map.insert thread (Just correlation) state, ()))
    action `finally` atomicModifyIORef' correlationStateRef (\state ->
        let updated = case previous of
                Nothing -> Map.delete thread state
                Just value -> Map.insert thread (Just value) state
        in (updated, ()))

newRunId :: IO String
newRunId = do
    sequenceNumber <- atomicModifyIORef' correlationSequenceRef (\value -> (value + 1, value + 1))
    now <- getPOSIXTime
    pure ("run-" ++ show (round (now * 1000000000) :: Integer) ++ "-" ++ show sequenceNumber)

correlationFor :: AgentOptions -> IO ExecutionCorrelation
correlationFor options = do
    parent <- currentCorrelation
    let runIdValue = runId options
        root = case parent of
            Just value | not (null (correlationRootRunId value)) -> correlationRootRunId value
            _ -> runIdValue
        parentRunId = maybe "" correlationRunId parent
    pure ExecutionCorrelation
        { correlationRunId = runIdValue
        , correlationRootRunId = root
        , correlationParentRunId = parentRunId
        , correlationSessionId = sessionId options
        }

data InterruptOutcome = InterruptOutcome
    { outcomeSkip :: Bool
    , outcomeResponse :: String
    , outcomeCall :: ToolCall
    , outcomeEdited :: Bool
    }

data ProcessOutcome
    = ProcessMessages [Message]
    | ProcessFailure AgentError
    | ProcessAbort AgentError

ensureAllowed :: IO (Either AgentError ()) -> IO (Either AgentError a) -> IO (Either AgentError a)
ensureAllowed decision action = do
    outcome <- decision
    case outcome of
        Left err -> pure (Left err)
        Right () -> action

nowStamp :: IO String
nowStamp = do
    now <- getPOSIXTime
    pure (formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ" (posixSecondsToUTCTime now))

emitStreamPart :: AgentOptions -> String -> Int -> Json -> IO (Either AgentError ())
emitStreamPart options kind step payload =
    case onStream options of
        Nothing -> pure (Right ())
        Just handler -> do
            at <- nowStamp
            handler StreamPart
                { streamPartRunId = runId options
                , streamPartSessionId = sessionId options
                , streamPartKind = kind
                , streamPartStep = step
                , streamPartData = payload
                , streamPartAt = at
                }

streamMessageJson :: Message -> Json
streamMessageJson message =
    JObject $
        [("role", JString (messageRole message))] ++
        contentPart ++
        callsPart ++
        toolPart
  where
    contentPart = if null (messageContent message) then [] else [("content", JString (messageContent message))]
    callsPart = if null (messageToolCalls message)
        then []
        else [("toolCalls", JArray (map callJson (messageToolCalls message)))]
    toolPart = if null (messageToolCallId message)
        then []
        else [("toolId", JString (messageToolCallId message))]
    callJson call = JObject
        [ ("id", JString (toolCallId call))
        , ("name", JString (toolCallName call))
        , ("arguments", toolCallArguments call)
        ]

streamResultJson :: String -> RunResult -> Json
streamResultJson runIdValue result = JObject
    [ ("runId", JString runIdValue)
    , ("output", JString (runOutput result))
    , ("steps", JNumber (fromIntegral (runSteps result)))
    , ("usage", JObject
        [ ("inputTokens", JNumber (fromIntegral (runInputTokens result)))
        , ("outputTokens", JNumber (fromIntegral (runOutputTokens result)))
        ])
    ]

runAgent :: AgentOptions -> [Message] -> String -> IO (Either AgentError RunResult)
runAgent options history prompt = do
    resolvedRunId <- if null (runId options) then newRunId else pure (runId options)
    runAgentWith options { runId = resolvedRunId } history prompt

runAgentWith :: AgentOptions -> [Message] -> String -> IO (Either AgentError RunResult)
runAgentWith options history prompt =
    case validateOptions options of
        Just err -> pure (Left err)
        Nothing -> do
            correlation <- correlationFor options
            withExecutionCorrelation correlation $
                EX.withMaybeExecutionDeadline (deadline options) execute
  where
    deadlineError = AgentError "AGENT_DEADLINE_EXCEEDED" "agent: execution deadline exceeded"
    execute = do
        let initialMessages = history ++ [Message "user" prompt [] ""]
        valuesOutcome <- emitStreamPart options "values" 0 (JObject
            [ ("prompt", JString prompt)
            , ("messages", JNumber (fromIntegral (length initialMessages)))
            ])
        case valuesOutcome of
            Left err -> do
                _ <- emit options "run.failed"
                recordTerminal err
                pure (Left err)
            Right () -> do
                started <- emit options "run.started"
                case started of
                    Left err -> do
                        recordTerminal err
                        pure (Left err)
                    Right () -> do
                        result <- loop 1 0 0 initialMessages
                        case result of
                            Left err -> do
                                _ <- emit options "run.failed"
                                recordTerminal err
                                pure (Left err)
                            Right value -> do
                                checkpoint <- emitStreamPart options "checkpoint"
                                    (runSteps value) (streamResultJson (runId options) value)
                                case checkpoint of
                                    Left err -> do
                                        _ <- emit options "run.failed"
                                        recordTerminal err
                                        pure (Left err)
                                    Right () -> do
                                        completed <- emit options "run.completed"
                                        case completed of
                                            Left err -> do
                                                _ <- emit options "run.failed"
                                                recordTerminal err
                                                pure (Left err)
                                            Right () -> do
                                                recordSuccess
                                                pure (Right value)
    recordSuccess = case outcomeLedger options of
        Nothing -> pure ()
        Just ledger -> do
            ledgerResult <- try (EX.recordOutcome ledger (EX.OutcomeRecord (runId options) (sessionId options) "succeeded" "OK" EX.EffectUnknown False)) :: IO (Either SomeException ())
            case ledgerResult of
                Left _ -> pure ()
                Right () -> pure ()
    recordTerminal err = case outcomeLedger options of
        Nothing -> pure ()
        Just ledger -> do
            let (stateValue, reasonValue) = case errorCode err of
                    "AGENT_CANCELLED" -> ("cancelled", "AGENT_CANCELLED")
                    "AGENT_ABORTED" -> ("cancelled", "AGENT_CANCELLED")
                    "AGENT_DEADLINE_EXCEEDED" -> ("failed", "AGENT_DEADLINE_EXCEEDED")
                    code | null code -> ("failed", "EXECUTION_INTERNAL")
                    code -> ("failed", code)
            ledgerResult <- try (EX.recordOutcome ledger (EX.OutcomeRecord (runId options) (sessionId options) stateValue reasonValue EX.EffectUnknown False)) :: IO (Either SomeException ())
            case ledgerResult of
                Left _ -> pure ()
                Right () -> pure ()
    limit = if maxSteps options > 0 then maxSteps options else 8
    validateOptions opts
        | maybe False (<= 0) (deadline opts) =
            Just (AgentError "AGENT_DEADLINE_EXCEEDED" "agent: execution deadline exceeded")
        | requirePolicy opts && isNothing (policy opts) =
            Just (AgentError "AGENT_INVALID_OPTIONS" "agent: require policy: policy is required")
        | requireToolScope opts && null (allowedTools opts) =
            Just (AgentError "AGENT_INVALID_OPTIONS" "agent: require tool scope: allowedTools must not be empty")
        | otherwise = Nothing
    authorize kind call = case policy options of
        Nothing -> pure (Right ())
        Just hook -> do
            outcome <- try (evaluate (hook (Action kind (sessionId options) (toolCallName call) (toolCallArguments call)))) :: IO (Either SomeException Bool)
            pure $ case outcome of
                Right True -> Right ()
                Right False -> Left (AgentError "AGENT_POLICY_DENIED" ("agent: " ++ kind ++ " denied"))
                Left exception -> case fromException exception of
                    Just preserved -> Left preserved
                    Nothing -> Left (AgentError "AGENT_POLICY_FAILED" "agent: policy backend failed")
    checkTool call
        | not (null (allowedTools options)) && toolCallName call `notElem` allowedTools options =
            pure (Left (AgentError "AGENT_TOOL_NOT_ALLOWED" ("agent: tool " ++ toolCallName call ++ " is not allowed")))
        | otherwise = authorize "tool.invoke" call
    loop step usedIn usedOut messages
        | step > limit = pure (Left (AgentError "AGENT_MAX_STEPS" "agent: maximum steps exceeded"))
        | otherwise = do
            expired <- EX.deadlineExpired
            if expired
                then pure (Left deadlineError)
                else ensureAllowed (authorize "model.generate" (ToolCall "" "" JNull)) $ do
                    generated <- case (generateStream options, onDelta options) of
                        (Just stream, Just delta) -> stream messages delta
                        _ -> generate options messages
                    expiredAfterModel <- EX.deadlineExpired
                    if expiredAfterModel
                        then pure (Left deadlineError)
                        else case generated of
                            Left err -> pure (Left err)
                            Right response | inputTokens response < 0 || outputTokens response < 0 ->
                                pure (Left (AgentError "AGENT_INVALID_USAGE" "agent: token usage must be non-negative"))
                            Right response -> do
                                let assistantMessage = Message "assistant" (responseContent response) (responseToolCalls response) ""
                                    totalIn = usedIn + inputTokens response
                                    totalOut = usedOut + outputTokens response
                                    next = messages ++ [assistantMessage]
                                emitted <- emitStreamPart options "messages" step (streamMessageJson assistantMessage)
                                case emitted of
                                    Left err -> pure (Left err)
                                    Right () ->
                                        if maxTokens options > 0 && totalIn + totalOut > maxTokens options
                                            then pure (Left (AgentError "AGENT_MAX_TOKENS" "agent: maximum tokens exceeded"))
                                            else if null (responseToolCalls response)
                                                then pure (Right (RunResult (responseContent response) step totalIn totalOut next))
                                                else do
                                                    result <- tools step (length next - 1) next (responseToolCalls response)
                                                    case result of
                                                        Left err -> pure (Left err)
                                                        Right updated -> loop (step + 1) totalIn totalOut updated
    tools step assistantIndex = go Nothing
      where
        go firstErr messages [] = pure (case firstErr of
            Nothing -> Right messages
            Just err -> Left err)
        go firstErr messages pending@(_:rest) = do
            outcome <- process step messages pending
            case outcome of
                ProcessAbort err -> pure (Left (maybe err id firstErr))
                ProcessFailure err -> go (keepFirst firstErr err) messages rest
                ProcessMessages updated -> go firstErr updated rest
        process _ _ [] = pure (ProcessMessages [])
        process taskStep messages pending@(call:_) = do
            expired <- EX.deadlineExpired
            if expired
                then pure (ProcessAbort deadlineError)
                else do
                    allowed <- checkTool call
                    case allowed of
                        Left err -> pure (ProcessFailure err)
                        Right () -> do
                            prepared <- applyBeforeTool call
                            case prepared of
                                Left err -> pure (ProcessFailure err)
                                Right active -> do
                                    interrupted <- applyInterrupt active
                                    case interrupted of
                                        Left err -> pure (ProcessFailure err)
                                        Right outcome
                                            | outcomeSkip outcome -> finishSkipped taskStep assistantIndex messages pending (outcomeCall outcome) (outcomeResponse outcome)
                                            | otherwise -> do
                                                let final = outcomeCall outcome
                                                recheck <- checkTool final
                                                case recheck of
                                                    Left err -> pure (ProcessFailure err)
                                                    Right () -> do
                                                        event <- emit options "tool.call"
                                                        case event of
                                                            Left err -> pure (ProcessFailure err)
                                                            Right () -> do
                                                                started <- emitStreamPart options "tasks" taskStep (JObject
                                                                    [ ("status", JString "start")
                                                                    , ("name", JString (toolCallName final))
                                                                    , ("arguments", toolCallArguments final)
                                                                    ])
                                                                case started of
                                                                    Left err -> pure (ProcessAbort err)
                                                                    Right () -> do
                                                                        expiredBeforeTool <- EX.deadlineExpired
                                                                        if expiredBeforeTool
                                                                            then pure (ProcessAbort deadlineError)
                                                                            else do
                                                                                result <- invoke options final
                                                                                expiredAfterTool <- EX.deadlineExpired
                                                                                if expiredAfterTool
                                                                                    then pure (ProcessAbort deadlineError)
                                                                                    else case result of
                                                                                        Left err -> do
                                                                                            ended <- emitStreamPart options "tasks" taskStep (JObject
                                                                                                [ ("status", JString "end")
                                                                                                , ("name", JString (toolCallName final))
                                                                                                , ("result", JNull)
                                                                                                , ("error", JString (errorMessage err))
                                                                                                ])
                                                                                            case ended of
                                                                                                Left streamErr -> pure (ProcessAbort streamErr)
                                                                                                Right () -> pure (ProcessFailure err)
                                                                                        Right value -> do
                                                                                            ended <- emitStreamPart options "tasks" taskStep (JObject
                                                                                                [ ("status", JString "end")
                                                                                                , ("name", JString (toolCallName final))
                                                                                                , ("result", value)
                                                                                                ])
                                                                                            case ended of
                                                                                                Left err -> pure (ProcessAbort err)
                                                                                                Right () -> case encodeJson value of
                                                                                                    Left detail -> pure (ProcessAbort (AgentError "TOOL_RESULT" detail))
                                                                                                    Right content -> do
                                                                                                        let updated = recordEffective assistantIndex messages pending final content
                                                                                                        updatedEvent <- emitStreamPart options "updates" taskStep (JObject
                                                                                                            [ ("messages", JNumber (fromIntegral (length updated)))
                                                                                                            , ("tool", JString (toolCallName final))
                                                                                                            ])
                                                                                                        case updatedEvent of
                                                                                                            Left err -> pure (ProcessAbort err)
                                                                                                            Right () -> pure (ProcessMessages updated)
    keepFirst Nothing err = Just err
    keepFirst existing _ = existing
    finishSkipped taskStep assistantIndex messages pending final response = do
        ended <- emitStreamPart options "tasks" taskStep (JObject
            [ ("status", JString "end")
            , ("name", JString (toolCallName final))
            , ("result", JString response)
            ])
        case ended of
            Left err -> pure (ProcessAbort err)
            Right () -> case encodeJson (JString response) of
                Left detail -> pure (ProcessAbort (AgentError "TOOL_RESULT" detail))
                Right content -> do
                    let updated = recordEffective assistantIndex messages pending final content
                    updatedEvent <- emitStreamPart options "updates" taskStep (JObject
                        [ ("messages", JNumber (fromIntegral (length updated)))
                        , ("tool", JString (toolCallName final))
                        ])
                    case updatedEvent of
                        Left err -> pure (ProcessAbort err)
                        Right () -> pure (ProcessMessages updated)
    recordEffective assistantIndex messages pending final content =
        let current = messageToolCalls (messages !! assistantIndex)
            processed = length current - length pending
            effective = take processed current ++ [final] ++ drop 1 pending
            rewritten = [ if index == assistantIndex
                    then message { messageToolCalls = effective }
                    else message
                | (index, message) <- zip [0 ..] messages ]
        in rewritten ++ [Message "tool" content [] (toolCallId final)]
    applyBeforeTool call = case beforeTool options of
        Nothing -> pure (Right call)
        Just handler -> handler call
    applyInterrupt call
        | toolCallName call `notElem` interruptOn options =
            pure (Right (InterruptOutcome False "" call False))
        | isNothing (onInterruptDecision options) && isNothing (onInterrupt options) =
            pure (Left (AgentError "AGENT_INTERRUPT_UNHANDLED"
                ("agent: approval handler not configured: " ++ toolCallName call)))
        | otherwise = do
            event <- emit options "tool.interrupt"
            case event of
                Left err -> pure (Left err)
                Right () -> do
                    let pending = Interrupt (runId options) (sessionId options) call
                    case onInterruptDecision options of
                        Just handler -> fmap (applyDecision call) (handler pending)
                        Nothing -> case onInterrupt options of
                            Just approval -> do
                                approved <- approval pending
                                pure $ if approved
                                    then Right (InterruptOutcome False "" call False)
                                    else Left (AgentError "AGENT_APPROVAL_DENIED"
                                        ("agent: tool call denied by approval: " ++ toolCallName call))
                            Nothing -> pure (Left (AgentError "AGENT_INTERRUPT_UNHANDLED"
                                ("agent: approval handler not configured: " ++ toolCallName call)))
    applyDecision call decision
        | interruptAction decision == interruptApprove =
            Right (InterruptOutcome False "" call False)
        | interruptAction decision == interruptEdit =
            case interruptArguments decision of
                Nothing -> Left (AgentError "AGENT_INTERRUPT_DECISION_INVALID" "agent: edit requires arguments")
                Just arguments -> Right (InterruptOutcome False ""
                    (call { toolCallArguments = arguments }) True)
        | interruptAction decision == interruptReject =
            Left (AgentError "AGENT_APPROVAL_DENIED"
                ("agent: tool call denied by approval: " ++ toolCallName call ++ ": "
                    ++ interruptReason decision))
        | interruptAction decision == interruptRespond =
            Right (InterruptOutcome True (interruptResponse decision) call False)
        | otherwise =
            Left (AgentError "AGENT_INTERRUPT_DECISION_INVALID"
                ("agent: invalid interrupt decision: " ++ show (interruptAction decision)))
