module Praxo.Candidate.Runner
    ( Runner(..)
    , newRunner
    , runCandidate
    , validateOptions
    , effectiveOptions
    ) where

import Control.Exception (SomeException, throwIO, try)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.Maybe (isJust, isNothing)

import qualified Praxo.Agent as A
import Praxo.Candidate.Errors
import Praxo.Candidate.Options
import Praxo.Json (Json)

newtype Runner = Runner { runnerOptions :: Options }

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
                    store <- newIORef Nothing
                    let prepared = prepare checked store (effectiveOptions checked)
                    outcome <- try (A.runAgent prepared history prompt)
                    case outcome of
                        Left exception -> pure (Left (classifyException RunExecute exception))
                        Right (Left err) -> do
                            primary <- readIORef store
                            pure (Left (case primary of
                                Just classified | classifiedCode classified == A.errorCode err -> classified
                                _ -> classifyAgentError RunExecute err))
                        Right (Right result) -> pure (Right result)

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
        restricted = if null legacy then names else filter (`elem` legacy) names
    in base
        { A.allowedTools = restricted
        , A.requirePolicy = False
        , A.requireToolScope = False
        }

prepare :: Options -> IORef (Maybe ClassifiedError) -> A.AgentOptions -> A.AgentOptions
prepare options store base =
    base
        { A.generate = wrapGenerate store (A.generate base)
        , A.invoke = wrapInvoke (A.allowedTools base) store (A.invoke base)
        , A.emit = wrapEmit (candidateFailureSink options) store (A.emit base)
        , A.beforeTool = Just (scopeGate (A.allowedTools base) store (A.beforeTool base))
        , A.onDelta = fmap (wrapDelta store) (A.onDelta base)
        , A.generateStream = fmap (wrapStream store) (A.generateStream base)
        , A.onInterruptDecision = fmap (wrapDecision store) (A.onInterruptDecision base)
        , A.onInterrupt = fmap (wrapInterrupt store) (A.onInterrupt base)
        }

wrapGenerate :: IORef (Maybe ClassifiedError) -> ([A.Message] -> IO (Either A.AgentError A.Response)) -> [A.Message] -> IO (Either A.AgentError A.Response)
wrapGenerate store handler messages = wrapIO ModelGenerate store (handler messages)

wrapIO :: Boundary -> IORef (Maybe ClassifiedError) -> IO (Either A.AgentError a) -> IO (Either A.AgentError a)
wrapIO boundary store action = do
    outcome <- try action
    case outcome of
        Left exception -> do
            let classified = classifyException boundary exception
            recordPrimary store classified
            pure (Left (toAgentError classified))
        Right (Left err) -> do
            let classified = classifyAgentError boundary err
            recordPrimary store classified
            pure (Left (toAgentError classified))
        Right (Right value) -> pure (Right value)

wrapInvoke :: [String] -> IORef (Maybe ClassifiedError) -> (A.ToolCall -> IO (Either A.AgentError Json)) -> A.ToolCall -> IO (Either A.AgentError Json)
wrapInvoke names store handler call
    | A.toolCallName call `notElem` names = rejectTool store
    | otherwise = wrapIO ToolInvoke store (handler call)

scopeGate :: [String] -> IORef (Maybe ClassifiedError) -> Maybe (A.ToolCall -> IO (Either A.AgentError A.ToolCall)) -> A.ToolCall -> IO (Either A.AgentError A.ToolCall)
scopeGate names store original call
    | A.toolCallName call `notElem` names = rejectTool store
    | otherwise = case original of
        Nothing -> pure (Right call)
        Just handler -> wrapIO MiddlewareInvoke store (handler call)

rejectTool :: IORef (Maybe ClassifiedError) -> IO (Either A.AgentError a)
rejectTool store = do
    let classified = classifyAgentError ToolAuthorize (A.AgentError "AGENT_TOOL_NOT_ALLOWED" "candidate: tool not in scope")
    recordPrimary store classified
    pure (Left (toAgentError classified))

wrapDelta :: IORef (Maybe ClassifiedError) -> (String -> IO ()) -> String -> IO ()
wrapDelta store handler delta = do
    outcome <- try (handler delta) :: IO (Either SomeException ())
    case outcome of
        Left exception -> do
            let classified = classifyException StreamDeliver exception
            recordPrimary store classified
            throwIO (CandidateFailure classified)
        Right () -> pure ()

wrapStream :: IORef (Maybe ClassifiedError) -> ([A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)) -> [A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response)
wrapStream store handler messages callback = wrapIO ModelStream store (handler messages callback)

wrapDecision :: IORef (Maybe ClassifiedError) -> A.InterruptHandler -> A.InterruptHandler
wrapDecision store handler interrupt = do
    outcome <- try (handler interrupt) :: IO (Either SomeException A.InterruptDecision)
    case outcome of
        Left exception -> do
            let classified = classifyException HookInvoke exception
            recordPrimary store classified
            throwIO (CandidateFailure classified)
        Right decision -> pure decision

wrapInterrupt :: IORef (Maybe ClassifiedError) -> A.InterruptApproval -> A.InterruptApproval
wrapInterrupt store handler interrupt = do
    outcome <- try (handler interrupt) :: IO (Either SomeException Bool)
    case outcome of
        Left exception -> do
            let classified = classifyException HookInvoke exception
            recordPrimary store classified
            throwIO (CandidateFailure classified)
        Right approved -> pure approved

wrapEmit :: Maybe (Json -> IO ()) -> IORef (Maybe ClassifiedError) -> (String -> IO (Either A.AgentError ())) -> String -> IO (Either A.AgentError ())
wrapEmit failureSink store handler name = do
    if name == "run.failed"
        then do
            primary <- readIORef store
            case (primary, failureSink) of
                (Just classified, Just sink) -> ignoreException (sink (projection classified))
                _ -> pure ()
        else pure ()
    outcome <- try (handler name) :: IO (Either SomeException (Either A.AgentError ()))
    case outcome of
        Left exception -> do
            let classified = classifyException SinkEmit exception
            recordPrimary store classified
            pure (Left (toAgentError classified))
        Right (Left err) -> do
            let classified = classifyAgentError SinkEmit err
            recordPrimary store classified
            pure (Left (toAgentError classified))
        Right (Right ()) -> pure (Right ())

ignoreException :: IO () -> IO ()
ignoreException action = do
    outcome <- try action :: IO (Either SomeException ())
    case outcome of
        Left _ -> pure ()
        Right () -> pure ()

recordPrimary :: IORef (Maybe ClassifiedError) -> ClassifiedError -> IO ()
recordPrimary store classified =
    atomicModifyIORef' store $ \current ->
        (case current of
            Nothing -> Just classified
            Just existing -> Just existing, ())

toAgentError :: ClassifiedError -> A.AgentError
toAgentError classified = A.AgentError (classifiedCode classified) (classifiedCode classified)
