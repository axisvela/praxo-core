{-# LANGUAGE ScopedTypeVariables #-}
module Praxo.Contract04.DelegationAgent
  ( DelegationAgentSpec(..)
  , defaultDelegationAgentSpec
  , DelegationTask
  , DelegationTaskResult(..)
  , launchDelegationAgent
  , delegationTaskState
  , delegationTaskWait
  , delegationTaskParent
  , delegationPause
  , delegationResume
  , runDelegatedAgent
  ) where

import Control.Concurrent (MVar, forkIO, modifyMVar, newEmptyMVar, newMVar, putMVar, readMVar, takeMVar)
import Control.Exception (SomeException, fromException, throwIO, try)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (nub, sort)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import System.IO.Unsafe (unsafePerformIO)
import System.Timeout (timeout)

import qualified Praxo.Agent as A
import Praxo.Contract04.Delegation
import Praxo.Json (Json)

data DelegationAgentSpec = DelegationAgentSpec
  { delegationAgentTools :: [String]
  , delegationAgentDeniedTools :: [String]
  , delegationAgentPolicy :: Maybe DelegationPolicy
  , delegationAgentModel :: [A.Message] -> IO (Either A.AgentError A.Response)
  , delegationAgentPrompt :: String
  , delegationAgentHistory :: [A.Message]
  , delegationAgentRequest :: Maybe Json
  , delegationAgentInterruptOn :: [String]
  , delegationAgentOnInterruptDecision :: Maybe A.InterruptHandler
  , delegationAgentBeforeTool :: Maybe (A.ToolCall -> IO (Either A.AgentError A.ToolCall))
  , delegationAgentRunId :: String
  , delegationAgentSessionId :: String
  , delegationAgentMaxSteps :: Int
  }

defaultDelegationAgentSpec :: ([A.Message] -> IO (Either A.AgentError A.Response)) -> String -> DelegationAgentSpec
defaultDelegationAgentSpec model prompt = DelegationAgentSpec
  { delegationAgentTools = []
  , delegationAgentDeniedTools = []
  , delegationAgentPolicy = Nothing
  , delegationAgentModel = model
  , delegationAgentPrompt = prompt
  , delegationAgentHistory = []
  , delegationAgentRequest = Nothing
  , delegationAgentInterruptOn = []
  , delegationAgentOnInterruptDecision = Nothing
  , delegationAgentBeforeTool = Nothing
  , delegationAgentRunId = "run-delegation"
  , delegationAgentSessionId = "session-delegation"
  , delegationAgentMaxSteps = 8
  }

data DelegationTask = DelegationTask
  { delegationTaskKey :: String
  , delegationTaskNode :: DelegationNode
  , delegationTaskStatusRef :: IORef String
  , delegationTaskResultRef :: IORef (Maybe DelegationTaskResult)
  , delegationTaskDone :: MVar ()
  }

data DelegationTaskResult = DelegationTaskResult
  { delegationTaskResultState :: String
  , delegationTaskResultRun :: Maybe A.RunResult
  , delegationTaskResultError :: Maybe A.AgentError
  } deriving (Eq, Show)

data TaskRecord = TaskRecord
  { taskRecord :: DelegationTask
  , taskRecordRun :: IO (Either A.AgentError A.RunResult)
  }

data SchedulerState = SchedulerState
  { schedulerWorkers :: Int
  , schedulerCapacity :: Int
  , schedulerQueue :: [String]
  , schedulerRunning :: Int
  , schedulerPaused :: Bool
  , schedulerClosed :: Bool
  , schedulerRecords :: Map.Map String TaskRecord
  , schedulerSequence :: Int
  }

{-# NOINLINE schedulerTableRef #-}
schedulerTableRef :: MVar (Map.Map Integer (MVar SchedulerState))
schedulerTableRef = unsafePerformIO (newMVar Map.empty)

schedulerLockFor :: DelegationManager -> IO (MVar SchedulerState)
schedulerLockFor manager =
    modifyMVar schedulerTableRef $ \table ->
        case Map.lookup (delegationManagerIdentity manager) table of
            Just lock -> pure (table, lock)
            Nothing -> do
                lock <- newMVar SchedulerState
                    { schedulerWorkers = delegationWorkerCount manager
                    , schedulerCapacity = delegationQueueCapacity manager
                    , schedulerQueue = []
                    , schedulerRunning = 0
                    , schedulerPaused = False
                    , schedulerClosed = False
                    , schedulerRecords = Map.empty
                    , schedulerSequence = 0
                    }
                delegationRegisterCancelHook manager (cancelQueuedTasks manager)
                pure (Map.insert (delegationManagerIdentity manager) lock table, lock)

classificationError :: String -> A.AgentError
classificationError reason = A.AgentError "AGENT_INVALID_OPTIONS" ("governed delegation " ++ reason)

outcomeError :: String -> String -> A.AgentError
outcomeError outcome unit = case outcome of
    "scope-denied" -> A.AgentError (if unit == "childRuns" then "AGENT_INVALID_OPTIONS" else "AGENT_TOOL_NOT_ALLOWED")
        ("governed delegation " ++ outcome)
    "policy-denied" -> A.AgentError "AGENT_POLICY_DENIED" ("governed delegation " ++ outcome)
    "policy-error" -> A.AgentError "POLICY_ERROR" ("governed delegation " ++ outcome)
    "cancelled" -> A.AgentError "AGENT_CANCELLED" ("governed delegation " ++ outcome)
    "budget-denied" -> A.AgentError code ("governed delegation " ++ outcome)
      where
        code = if unit == "modelCalls" then "AGENT_MODEL_CALL_LIMIT"
               else if unit == "toolCalls" then "AGENT_TOOL_CALL_LIMIT"
               else "AGENT_INVALID_OPTIONS"
    _ -> classificationError outcome

exceptionAgentError :: String -> SomeException -> A.AgentError
exceptionAgentError fallbackCode exception = case fromException exception of
    Just preserved -> preserved
    Nothing -> A.AgentError fallbackCode "delegation callback failed"

tryCallback :: forall a. IO (Either A.AgentError a) -> String -> IO (Either A.AgentError a)
tryCallback action fallback = do
    outcome <- try action :: IO (Either SomeException (Either A.AgentError a))
    pure $ case outcome of
        Left exception -> Left (exceptionAgentError fallback exception)
        Right value -> value

delegationAgentPolicyHook :: DelegationManager -> DelegationNode -> A.Action -> Bool
delegationAgentPolicyHook manager node action = unsafePerformIO $ do
    let unit = if A.actionKind action == "tool.invoke" then "toolCalls" else "modelCalls"
        toolName = if unit == "toolCalls" then Just (A.actionToolName action) else Nothing
    outcome <- delegationAuthorizeCode manager node unit toolName (Just action)
    case outcome of
        "allowed" -> pure True
        "policy-denied" -> pure False
        "policy-error" -> throwIO (A.AgentError "POLICY_ERROR" "delegation policy backend error")
        "cancelled" -> throwIO (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled")
        "scope-denied" -> throwIO (A.AgentError "AGENT_TOOL_NOT_ALLOWED" "tool outside frozen delegation scope")
        _ -> pure False
{-# NOINLINE delegationAgentPolicyHook #-}

runDelegatedAgent :: DelegationManager -> DelegationNode -> DelegationAgentSpec -> IO (Either A.AgentError A.RunResult)
runDelegatedAgent manager node spec = do
    depth <- delegationNodeDepth manager node
    if depth < 0
        then pure (Left (classificationError "parent-denied"))
        else do
            tools <- delegationNodeTools manager node
            let scopeNames = if null tools then ["\x01praxo.contract04.empty-scope"] else sort (nub tools)
                sessionId = delegationAgentSessionId spec
                modelCallback messages = budgetModel manager node (delegationAgentModel spec) messages
                options = A.AgentOptions
                    { A.generate = modelCallback
                    , A.invoke = budgetInvoke manager node sessionId
                    , A.emit = \_ -> pure (Right ())
                    , A.maxSteps = if delegationAgentMaxSteps spec > 0 then delegationAgentMaxSteps spec else 8
                    , A.maxTokens = 0
                    , A.policy = Just (delegationAgentPolicyHook manager node)
                    , A.allowedTools = scopeNames
                    , A.requirePolicy = True
                    , A.requireToolScope = True
                    , A.runId = delegationAgentRunId spec
                    , A.sessionId = sessionId
                    , A.interruptOn = delegationAgentInterruptOn spec
                    , A.onInterruptDecision = delegationAgentOnInterruptDecision spec
                    , A.onInterrupt = Nothing
                    , A.beforeTool = delegationAgentBeforeTool spec
                    , A.onDelta = Nothing
                    , A.generateStream = Nothing
                    , A.onStream = Nothing
                    , A.deadline = Nothing
                    , A.outcomeLedger = Nothing
                    }
            A.runAgent options (delegationAgentHistory spec) (delegationAgentPrompt spec)
  where
    budgetModel mgr target inner messages = do
        canceled <- delegationNodeIsCancelled mgr target
        if canceled
            then pure (Left (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled"))
            else do
                outcome <- delegationCall mgr (Just target) "modelCalls" Nothing Nothing
                case outcome of
                    "dispatched" -> do
                        canceledAfter <- delegationNodeIsCancelled mgr target
                        if canceledAfter
                            then pure (Left (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled"))
                            else do
                                result <- tryCallback (inner messages) "AGENT_MODEL_FAILED"
                                canceledEnd <- delegationNodeIsCancelled mgr target
                                if canceledEnd
                                    then pure (Left (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled"))
                                    else pure result
                    other -> pure (Left (outcomeError other "modelCalls"))
    budgetInvoke mgr target sessionValue call = do
        canceled <- delegationNodeIsCancelled mgr target
        if canceled
            then pure (Left (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled"))
            else do
                let toolName = A.toolCallName call
                    action = A.Action "tool.invoke" sessionValue toolName (A.toolCallArguments call)
                outcome <- delegationCall mgr (Just target) "toolCalls" (Just toolName) (Just action)
                case outcome of
                    "dispatched" -> do
                        canceledAfter <- delegationNodeIsCancelled mgr target
                        if canceledAfter
                            then pure (Left (A.AgentError "AGENT_CANCELLED" "delegation node is cancelled"))
                            else do
                                frozen <- delegationFrozenTool mgr toolName
                                case frozen of
                                    Nothing -> pure (Left (A.AgentError "TOOL_NOT_FOUND" ("tool not found: " ++ toolName)))
                                    Just (DelegationTool invokeTool) -> tryCallback (invokeTool call) "TOOL_INVOCATION_FAILED"
                    other -> pure (Left (outcomeError other "toolCalls"))


launchDelegationAgent
    :: DelegationManager
    -> Maybe DelegationNode
    -> DelegationAgentSpec
    -> IO (Either A.AgentError DelegationTask)
launchDelegationAgent manager parent spec = do
    lock <- schedulerLockFor manager
    capacityOk <- modifyMVar lock $ \state -> do
        let queued = length [ key | key <- schedulerQueue state
                           , maybe False (\record -> "queued" == readStatus (taskRecord record)) (Map.lookup key (schedulerRecords state)) ]
        pure (state, queued + schedulerRunning state < schedulerCapacity state + schedulerWorkers state)
    if not capacityOk
        then pure (Left (outcomeError "queue-denied" "childRuns"))
        else do
            admission <- delegationAdmit manager parent (delegationAgentTools spec) Nothing
                (delegationAgentDeniedTools spec) (delegationAgentPolicy spec) (delegationAgentRequest spec)
            case delegationAdmissionNode admission of
                Nothing -> pure (Left (outcomeError (delegationAdmissionOutcome admission) "childRuns"))
                Just childNode -> do
                    statusRef <- newIORef "queued"
                    resultRef <- newIORef Nothing
                    done <- newEmptyMVar
                    let runAction = runDelegatedAgent manager childNode spec
                    (task, starts) <- modifyMVar lock $ \state -> do
                        let nextSequence = schedulerSequence state + 1
                            taskKey = "task-" ++ show nextSequence
                            task = DelegationTask taskKey childNode statusRef resultRef done
                            record = TaskRecord task runAction
                            inserted = state
                                { schedulerSequence = nextSequence
                                , schedulerRecords = Map.insert taskKey record (schedulerRecords state)
                                , schedulerQueue = schedulerQueue state ++ [taskKey]
                                }
                        (pumped, startRecords) <- pumpLocked inserted
                        pure (pumped, (task, startRecords))
                    startTaskRecords manager lock starts
                    pure (Right task)

readStatus :: DelegationTask -> String
readStatus task = unsafePerformIO (readIORef (delegationTaskStatusRef task))
{-# NOINLINE readStatus #-}

pumpLocked :: SchedulerState -> IO (SchedulerState, [TaskRecord])
pumpLocked state
    | schedulerPaused state || schedulerClosed state || schedulerRunning state >= schedulerWorkers state =
        pure (state, [])
    | otherwise = case schedulerQueue state of
        [] -> pure (state, [])
        key:rest -> do
            let queueAfter = state { schedulerQueue = rest }
            case Map.lookup key (schedulerRecords state) of
                Nothing -> pumpLocked queueAfter
                Just record -> do
                    let task = taskRecord record
                    status <- readIORef (delegationTaskStatusRef task)
                    if status /= "queued"
                        then pumpLocked queueAfter
                        else do
                            writeIORef (delegationTaskStatusRef task) "running"
                            let started = queueAfter
                                    { schedulerRunning = schedulerRunning state + 1
                                    }
                            (finalState, more) <- pumpLocked started
                            pure (finalState, record : more)

startTaskRecords :: DelegationManager -> MVar SchedulerState -> [TaskRecord] -> IO ()
startTaskRecords manager lock records = mapM_ startOne records
  where
    startOne record = do
        let task = taskRecord record
        _ <- forkIO $ do
            outcome <- try (taskRecordRun record) :: IO (Either SomeException (Either A.AgentError A.RunResult))
            canceled <- delegationNodeIsCancelled manager (delegationTaskNode task)
            starts <- modifyMVar lock $ \state -> do
                let resultValue = case outcome of
                        Left exception -> Left (exceptionAgentError "EXECUTION_INTERNAL" exception)
                        Right value -> value
                    finalState = if canceled
                        then "cancelled"
                        else case resultValue of
                            Right _ -> "completed"
                            Left _ -> "failed"
                    taskResult = if canceled
                        then DelegationTaskResult "cancelled" Nothing Nothing
                        else DelegationTaskResult
                            { delegationTaskResultState = finalState
                            , delegationTaskResultRun = either (const Nothing) Just resultValue
                            , delegationTaskResultError = either Just (const Nothing) resultValue
                            }
                (pumped, more) <- pumpLocked state
                    { schedulerRunning = max 0 (schedulerRunning state - 1) }
                currentStatus <- readIORef (delegationTaskStatusRef task)
                if currentStatus == "running"
                    then do
                        writeIORef (delegationTaskStatusRef task) finalState
                        writeIORef (delegationTaskResultRef task) (Just taskResult)
                        putMVar (delegationTaskDone task) ()
                        pure (pumped, more)
                    else pure (pumped, more)
            startTaskRecords manager lock starts
        pure ()

cancelQueuedTasks :: DelegationManager -> [Int] -> IO ()
cancelQueuedTasks manager canceledIds = do
    table <- readMVar schedulerTableRef
    case Map.lookup (delegationManagerIdentity manager) table of
        Nothing -> pure ()
        Just lock -> modifyMVar lock $ \state ->
            let affected = [ key
                           | (key, record) <- Map.toList (schedulerRecords state)
                           , readStatus (taskRecord record) == "queued"
                           , delegationNodeIdentity (delegationTaskNode (taskRecord record)) `elem` canceledIds
                           ]
                mark record = do
                    let task = taskRecord record
                    writeIORef (delegationTaskStatusRef task) "cancelled"
                    writeIORef (delegationTaskResultRef task)
                        (Just (DelegationTaskResult "cancelled" Nothing Nothing))
                    putMVar (delegationTaskDone task) ()
                updated = state { schedulerQueue = filter (`notElem` affected) (schedulerQueue state) }
            in do
                mapM_ (\key -> case Map.lookup key (schedulerRecords state) of
                    Just record -> mark record
                    Nothing -> pure ()) affected
                pure (updated, ())

delegationTaskState :: DelegationTask -> IO String
delegationTaskState task = readIORef (delegationTaskStatusRef task)

delegationTaskParent :: DelegationTask -> DelegationNode
delegationTaskParent = delegationTaskNode

delegationTaskWait :: DelegationTask -> IO DelegationTaskResult
delegationTaskWait task = do
    waited <- timeout 10000000 (readMVar (delegationTaskDone task))
    case waited of
        Nothing -> fail "contract04 delegation task wait timed out"
        Just () -> do
            stored <- readIORef (delegationTaskResultRef task)
            pure $ fromMaybe (DelegationTaskResult "failed" Nothing Nothing) stored

delegationPause :: DelegationManager -> IO ()
delegationPause manager = do
    lock <- schedulerLockFor manager
    modifyMVar lock $ \state -> pure (state { schedulerPaused = True }, ())

delegationResume :: DelegationManager -> IO ()
delegationResume manager = do
    lock <- schedulerLockFor manager
    starts <- modifyMVar lock $ \state -> do
        let resumed = state { schedulerPaused = False }
        (pumped, records) <- pumpLocked resumed
        pure (pumped, records)
    startTaskRecords manager lock starts
