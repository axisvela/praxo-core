module Praxo.Candidate.Runner
    ( Runner(..)
    , newRunner
    , runCandidate
    , validateOptions
    , effectiveOptions
    ) where

import Control.Exception (SomeException, throwIO, try)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.List (nub, sort)
import Data.Maybe (isJust, isNothing)
import Data.Time.Clock.POSIX (getPOSIXTime, posixSecondsToUTCTime)
import Data.Time.Format (defaultTimeLocale, formatTime)

import qualified Praxo.Agent as A
import Praxo.Candidate.Errors
import Praxo.Candidate.Options
import Praxo.Json (Json(..))

newtype Runner = Runner { runnerOptions :: Options }

data RunState = RunState
    { runPrimary :: Maybe ClassifiedError
    , runSuppressFailure :: Bool
    , runInvoked :: Bool
    }

newRunner :: Options -> Runner
newRunner = Runner

runCandidate :: Runner -> [A.Message] -> String -> IO (Either ClassifiedError A.RunResult)
runCandidate (Runner options) history prompt =
    case validateOptions options of
        Left classified -> pure (Left classified)
        Right checked ->
            let base = candidateBase checked
            in if isJust (A.onDelta base) && isNothing (A.generateStream base)
                then pure (Left (candidateError "MODEL_OPERATION_UNSUPPORTED" "model" "model.stream"))
                else do
                    state <- newIORef (RunState Nothing False False)
                    let prepared = prepare checked state (effectiveOptions checked)
                    outcome <- try (A.runAgent prepared history prompt)
                    classified <- case outcome of
                        Left exception -> pure (Left (classifyException RunExecute exception))
                        Right (Left err) -> do
                            snapshot <- readIORef state
                            let fallback = classifyAgentError RunExecute err
                                chosen = case runPrimary snapshot of
                                    Just primary | classifiedCode primary == A.errorCode err
                                        || classifiedAgentCause primary == Just err -> primary
                                    _ -> fallback
                            pure (Left (applyEvidence snapshot chosen))
                        Right (Right result) -> pure (Right result)
                    runCleanup (candidateCleanup checked)
                    pure classified

validateOptions :: Options -> Either ClassifiedError Options
validateOptions options
    | isNothing (A.policy base) && (not (candidateAllowWithoutPolicy options) || A.requirePolicy base) =
        Left (candidateError "AGENT_POLICY_REQUIRED" "configuration" "run.validate")
    | isNothing (candidateScope options) && (not (candidateAllowAllRegisteredTools options) || A.requireToolScope base) =
        Left (candidateError "AGENT_TOOL_SCOPE_REQUIRED" "configuration" "run.validate")
    | isJust (candidateScope options) && candidateAllowAllRegisteredTools options =
        Left (candidateError "AGENT_INVALID_OPTIONS" "configuration" "run.validate")
    | maybe False (any null) (candidateScope options) =
        Left (candidateError "AGENT_INVALID_OPTIONS" "configuration" "run.validate")
    | otherwise = Right options
  where
    base = candidateBase options

effectiveOptions :: Options -> A.AgentOptions
effectiveOptions options =
    let base = candidateBase options
        legacy = A.allowedTools base
        names = case candidateScope options of
            Just scoped -> scoped
            Nothing -> candidateRegisteredTools options
        restricted = sort (nub (if null legacy then names else filter (`elem` legacy) names))
    in base
        { A.allowedTools = restricted
        , A.requirePolicy = False
        , A.requireToolScope = False
        }

prepare :: Options -> IORef RunState -> A.AgentOptions -> A.AgentOptions
prepare options state base =
    base
        { A.generate = wrapGenerate options state (applyModelMiddleware (candidateModelMiddleware options) (A.generate base))
        , A.invoke = wrapInvoke options state (A.allowedTools base) (A.invoke base)
        , A.emit = wrapEmit options state (A.emit base)
        , A.beforeTool = Just (scopeGate state (A.allowedTools base) (A.beforeTool base))
        , A.onDelta = fmap (wrapDelta state) (A.onDelta base)
        , A.generateStream = fmap (\stream -> wrapStream options state (applyModelStream (candidateModelMiddleware options) stream)) (A.generateStream base)
        , A.onStream = fmap (wrapStreamPart state) (A.onStream base)
        , A.onInterruptDecision = fmap (wrapDecision state) (A.onInterruptDecision base)
        , A.onInterrupt = fmap (wrapInterrupt state) (A.onInterrupt base)
        }

applyModelMiddleware :: [ModelMiddleware] -> ([A.Message] -> IO (Either A.AgentError A.Response)) -> [A.Message] -> IO (Either A.AgentError A.Response)
applyModelMiddleware middleware model = foldr wrap model middleware
  where
    wrap middlewareFunction next msgs = middlewareFunction msgs (\_ -> pure ()) (next msgs)

applyModelStream :: [ModelMiddleware] -> ([A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)) -> [A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)
applyModelStream middleware stream = foldr wrap stream middleware
  where
    wrap middlewareFunction next msgs cb = middlewareFunction msgs cb (next msgs cb)

checkCancellation :: Options -> String -> IO Bool
checkCancellation options label = case candidateCancellation options of
    Nothing -> pure False
    Just predicate -> predicate label

applyEvidence :: RunState -> ClassifiedError -> ClassifiedError
applyEvidence snapshot classified
    | classifiedCode classified == "TOOL_RESULT" && runInvoked snapshot = withEffect Committed classified
    | otherwise = classified

wrapGenerate :: Options -> IORef RunState -> ([A.Message] -> IO (Either A.AgentError A.Response)) -> [A.Message] -> IO (Either A.AgentError A.Response)
wrapGenerate options state handler messages = do
    cancelled <- checkCancellation options "before-model"
    if cancelled
        then rejectCancellation state
        else wrapIO ModelGenerate state (handler messages)

wrapStream :: Options -> IORef RunState -> ([A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)) -> [A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)
wrapStream options state handler messages callback = do
    cancelled <- checkCancellation options "before-model"
    if cancelled
        then rejectCancellation state
        else wrapIO ModelStream state (handler messages callback)

wrapIO :: Boundary -> IORef RunState -> IO (Either A.AgentError a) -> IO (Either A.AgentError a)
wrapIO boundary state action = do
    outcome <- try action
    case outcome of
        Left exception -> do
            let classified = classifyException boundary exception
            recordPrimary state classified
            pure (Left (toAgentError classified))
        Right (Left err) -> do
            let classified = classifyAgentError boundary err
            recordPrimary state classified
            pure (Left (toAgentError classified))
        Right (Right value) -> pure (Right value)

wrapInvoke :: Options -> IORef RunState -> [String] -> (A.ToolCall -> IO (Either A.AgentError Json)) -> A.ToolCall -> IO (Either A.AgentError Json)
wrapInvoke options state names handler call
    | A.toolCallName call `notElem` names = rejectTool state
    | otherwise = do
        outcome <- try (handler call) :: IO (Either SomeException (Either A.AgentError Json))
        case outcome of
            Left exception -> do
                let classified = classifyException ToolInvoke exception
                recordPrimary state classified
                reportToolResult options call (Left (toAgentError classified))
                pure (Left (toAgentError classified))
            Right (Left err) -> do
                let classified = classifyAgentError ToolInvoke err
                recordPrimary state classified
                reportToolResult options call (Left err)
                pure (Left err)
            Right (Right value) -> do
                markInvoked state
                reportToolResult options call (Right value)
                pure (Right value)

reportToolResult :: Options -> A.ToolCall -> Either A.AgentError Json -> IO ()
reportToolResult options call result = case candidateToolResultSink options of
    Nothing -> pure ()
    Just sink -> ignoreException (sink call result)

scopeGate :: IORef RunState -> [String] -> Maybe (A.ToolCall -> IO (Either A.AgentError A.ToolCall)) -> A.ToolCall -> IO (Either A.AgentError A.ToolCall)
scopeGate state names original call
    | A.toolCallName call `notElem` names = rejectTool state
    | otherwise = case original of
        Nothing -> pure (Right call)
        Just handler -> do
            outcome <- try (handler call) :: IO (Either SomeException (Either A.AgentError A.ToolCall))
            case outcome of
                Left exception -> do
                    let classified = classifyException MiddlewareInvoke exception
                    recordPrimary state classified
                    pure (Left (toAgentError classified))
                Right (Left err) -> do
                    let classified = classifyAgentError MiddlewareInvoke err
                    recordPrimary state classified
                    pure (Left (toAgentError classified))
                Right (Right value) -> pure (Right value)

rejectTool :: IORef RunState -> IO (Either A.AgentError a)
rejectTool state = do
    let classified = withEffect NoEffect (classifyAgentError ToolAuthorize (A.AgentError "AGENT_TOOL_NOT_ALLOWED" "candidate: tool not in scope"))
    recordPrimary state classified
    pure (Left (toAgentError classified))

rejectCancellation :: IORef RunState -> IO (Either A.AgentError a)
rejectCancellation state = do
    let classified = candidateError "AGENT_CANCELLED" "lifecycle" "run.execute"
    recordPrimary state classified
    pure (Left (toAgentError classified))

wrapDelta :: IORef RunState -> (String -> IO ()) -> String -> IO ()
wrapDelta state handler delta = do
    outcome <- try (handler delta) :: IO (Either SomeException ())
    case outcome of
        Left exception -> do
            let classified = classifyException StreamDeliver exception
            recordPrimary state classified
            throwIO (CandidateFailure classified)
        Right () -> pure ()

wrapStreamPart :: IORef RunState -> (A.StreamPart -> IO (Either A.AgentError ())) -> A.StreamPart -> IO (Either A.AgentError ())
wrapStreamPart state handler part = do
    outcome <- try (handler part) :: IO (Either SomeException (Either A.AgentError ()))
    case outcome of
        Left exception -> do
            let classified = classifyException StreamDeliver exception
            recordPrimary state classified
            pure (Left (toAgentError classified))
        Right (Left err) -> do
            let classified = classifyAgentError StreamDeliver err
            recordPrimary state classified
            pure (Left (toAgentError classified))
        Right (Right ()) -> pure (Right ())

wrapDecision :: IORef RunState -> A.InterruptHandler -> A.InterruptHandler
wrapDecision state handler interrupt = do
    outcome <- try (handler interrupt) :: IO (Either SomeException A.InterruptDecision)
    case outcome of
        Left exception -> do
            let classified = classifyException HookInvoke exception
            recordPrimary state classified
            throwIO (CandidateFailure classified)
        Right decision -> pure decision

wrapInterrupt :: IORef RunState -> A.InterruptApproval -> A.InterruptApproval
wrapInterrupt state handler interrupt = do
    outcome <- try (handler interrupt) :: IO (Either SomeException Bool)
    case outcome of
        Left exception -> do
            let classified = classifyException HookInvoke exception
            recordPrimary state classified
            throwIO (CandidateFailure classified)
        Right approved -> pure approved

wrapEmit :: Options -> IORef RunState -> (String -> IO (Either A.AgentError ())) -> String -> IO (Either A.AgentError ())
wrapEmit options state handler name
    | name == "run.failed" = do
        snapshot <- readIORef state
        if runSuppressFailure snapshot
            then pure (Right ())
            else do
                case runPrimary snapshot of
                    Just classified | classifiedCode classified == "AGENT_CANCELLED" ->
                        emitCancellationProjection options
                    _ -> pure ()
                case (runPrimary snapshot, candidateFailureSink options) of
                    (Just classified, Just sink) -> ignoreException (sink (projection classified))
                    _ -> pure ()
                deliver "run.failed"
    | name == "run.completed" = do
        cancelled <- checkCancellation options "before-terminal"
        if cancelled
            then do
                let classified = candidateError "AGENT_CANCELLED" "lifecycle" "run.execute"
                recordPrimary state classified
                pure (Left (toAgentError classified))
            else deliver "run.completed"
    | otherwise = deliver name
  where
    deliver eventName = do
        outcome <- try (handler eventName) :: IO (Either SomeException (Either A.AgentError ()))
        case outcome of
            Left exception -> do
                let classified = classifyException SinkEmit exception
                recordPrimary state classified
                if eventName == "run.completed" then suppressFailure state else pure ()
                pure (Left (toAgentError classified))
            Right (Left err) -> do
                let classified = classifyAgentError SinkEmit err
                recordPrimary state classified
                if eventName == "run.completed" then suppressFailure state else pure ()
                pure (Left (toAgentError classified))
            Right (Right ()) -> pure (Right ())

emitCancellationProjection :: Options -> IO ()
emitCancellationProjection options =
    case A.onStream base of
        Nothing -> pure ()
        Just handler -> do
            now <- getPOSIXTime
            let part = A.StreamPart
                    (A.runId base)
                    (A.sessionId base)
                    "values"
                    0
                    (JObject
                        [ ("status", JString "cancelled")
                        , ("reason", JString "AGENT_CANCELLED")
                        ])
                    (formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ" (posixSecondsToUTCTime now))
            outcome <- try (handler part) :: IO (Either SomeException (Either A.AgentError ()))
            case outcome of
                Left _ -> pure ()
                Right _ -> pure ()
  where
    base = candidateBase options

ignoreException :: IO () -> IO ()
ignoreException action = do
    outcome <- try action :: IO (Either SomeException ())
    case outcome of
        Left _ -> pure ()
        Right () -> pure ()

recordPrimary :: IORef RunState -> ClassifiedError -> IO ()
recordPrimary ref classified =
    atomicModifyIORef' ref $ \state ->
        (state { runPrimary = case runPrimary state of
            Nothing -> Just classified
            existing -> existing }, ())

markInvoked :: IORef RunState -> IO ()
markInvoked ref = atomicModifyIORef' ref $ \state -> (state { runInvoked = True }, ())

suppressFailure :: IORef RunState -> IO ()
suppressFailure ref = atomicModifyIORef' ref $ \state -> (state { runSuppressFailure = True }, ())

runCleanup :: Maybe (IO ()) -> IO ()
runCleanup Nothing = pure ()
runCleanup (Just action) = ignoreException action

toAgentError :: ClassifiedError -> A.AgentError
toAgentError classified = A.AgentError (classifiedCode classified) (classifiedCode classified)
