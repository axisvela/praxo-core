module Spec04DelegationAgent (runSpec04DelegationAgent) where

import Control.Concurrent (newEmptyMVar, putMVar, takeMVar)
import Control.Monad (forM_)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef)
import System.Timeout (timeout)
import qualified Data.Map.Strict as Map

import qualified Praxo.Agent as A
import Praxo.Contract04.Delegation
import Praxo.Contract04.DelegationAgent
import Praxo.Json (Json(..), parseJson)

import Spec04Support

runSpec04DelegationAgent :: IO ()
runSpec04DelegationAgent = do
    sharedBudgetAcrossDescendants
    modelLimitBlocksSibling
    toolLimitBlocksBeforeInvocation
    inheritedPolicyCannotBeReplaced
    childPolicyNarrowingScopeAndReset
    frozenToolIdentity
    failedDispatchNoRefund
    finalHitlEditReauthorized
    queuedCancellation
    queuedCancellationReleasesCapacity
    runningCancellation
    runningCancellationDefersLateResult
    concurrentAdmission
    putStrLn "SPEC04 real Agent tests=13 concurrency=1 admitted=4 denied=20 passed"

newManager04
    :: Int
    -> DelegationLimits
    -> [DelegationPolicy]
    -> [(String, DelegationTool)]
    -> Int
    -> Int
    -> IO DelegationManager
newManager04 maxDepth limits policies tools workers capacity = do
    let config = defaultDelegationManagerConfig
            { delegationManagerMaxDepth = maxDepth
            , delegationManagerLimits = limits
            , delegationManagerTools = ["read", "write"]
            , delegationManagerDelegable = ["read"]
            , delegationManagerCeiling = ["read", "write"]
            , delegationManagerToolBindings = tools
            , delegationManagerPolicies = policies
            , delegationManagerWorkers = workers
            , delegationManagerQueueCapacity = capacity
            }
    outcome <- newDelegationManager config
    case outcome of
        Left err -> fail ("real agent manager creation failed: " ++ A.errorMessage err)
        Right manager -> pure manager

effectsManager04 :: Int -> DelegationLimits -> [DelegationPolicy] -> IO (DelegationManager, IORef Int)
effectsManager04 maxDepth limits policies = do
    effects <- newIORef (0 :: Int)
    let tool name = (name, DelegationTool (\_ -> do
            _ <- atomicModifyIORef' effects (\value -> let next = value + 1 in (next, next))
            pure (Right (JString name))))
        tools = [tool "read", tool "write"]
    manager <- newManager04 maxDepth limits policies tools 1 64
    pure (manager, effects)

assertConsumed04 :: DelegationManager -> Int -> Int -> Int -> String -> IO ()
assertConsumed04 manager childRuns modelCalls toolCalls label = do
    consumed <- delegationConsumed manager
    assert04 label
        (delegationLimitChildRuns consumed == childRuns
            && delegationLimitModelCalls consumed == modelCalls
            && delegationLimitToolCalls consumed == toolCalls)

startChild04 :: DelegationManager -> DelegationNode -> DelegationAgentSpec -> IO (Either A.AgentError DelegationTask)
startChild04 manager parent spec = launchDelegationAgent manager (Just parent) spec

makeToolSpec04 :: String -> String -> String -> IO DelegationAgentSpec
makeToolSpec04 tool session prompt = do
    model <- oneToolModel04 tool (JObject [("text", JString "hello")])
    pure ((defaultDelegationAgentSpec (runScriptModel04 model) prompt)
        { delegationAgentTools = [tool]
        , delegationAgentSessionId = session
        })

sharedBudgetAcrossDescendants :: IO ()
sharedBudgetAcrossDescendants = do
    (manager, effects) <- effectsManager04 2 (DelegationLimits 2 4 2) []
    let root = delegationRoot manager
    spec1 <- makeToolSpec04 "read" "child" "go"
    task1 <- expectTask "child launch" (startChild04 manager root spec1)
    result1 <- delegationTaskWait task1
    assert04 "real Agent child succeeds" (delegationTaskResultState result1 == "completed")
    count1 <- readIORef effects
    assert04 "child tool effect" (count1 == 1)
    assertConsumed04 manager 1 2 1 "actual model/tool budget"
    childNode <- pure (delegationTaskParent task1)
    depth <- delegationNodeDepth manager childNode
    assert04 "task exposes parent node" (depth == 1)
    spec2 <- makeToolSpec04 "read" "descendant" "go"
    task2 <- expectTask "descendant launch" (startChild04 manager childNode spec2)
    result2 <- delegationTaskWait task2
    assert04 "real descendant shares budget" (delegationTaskResultState result2 == "completed")
    count2 <- readIORef effects
    assert04 "descendant tool effect" (count2 == 2)
    assertConsumed04 manager 2 4 2 "root ledger shared"
    overflowModel <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let overflowSpec = (defaultDelegationAgentSpec (runScriptModel04 overflowModel) "go")
            { delegationAgentTools = ["read"] }
    denied <- startChild04 manager root overflowSpec
    case denied of
        Left err -> do
            assert04 "exhausted admission code" (A.errorCode err == "AGENT_INVALID_OPTIONS")
            calls <- scriptModelCalls04 overflowModel
            assert04 "exhausted admission no model effects" (calls == 0)
        Right _ -> fail "exhausted admission unexpectedly admitted"
    count3 <- readIORef effects
    assert04 "exhausted admission no tool effects" (count3 == 2)

expectTask :: String -> IO (Either A.AgentError DelegationTask) -> IO DelegationTask
expectTask label action = do
    outcome <- action
    case outcome of
        Left err -> fail (label ++ " failed: " ++ A.errorCode err ++ " " ++ A.errorMessage err)
        Right task -> pure task

modelLimitBlocksSibling :: IO ()
modelLimitBlocksSibling = do
    (manager, _) <- effectsManager04 2 (DelegationLimits 2 2 1) []
    let root = delegationRoot manager
    spec1 <- makeToolSpec04 "read" "a" "go"
    task1 <- expectTask "first sibling launch" (startChild04 manager root spec1)
    result1 <- delegationTaskWait task1
    assert04 "first sibling completes" (delegationTaskResultState result1 == "completed")
    model2 <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let spec2 = (defaultDelegationAgentSpec (runScriptModel04 model2) "go")
            { delegationAgentTools = ["read"]
            , delegationAgentSessionId = "b"
            }
    task2 <- expectTask "second sibling launch" (startChild04 manager root spec2)
    result2 <- delegationTaskWait task2
    assert04 "shared actual model limit"
        (delegationTaskResultState result2 == "failed"
            && fmap A.errorCode (delegationTaskResultError result2) == Just "AGENT_MODEL_CALL_LIMIT")
    calls <- scriptModelCalls04 model2
    assert04 "shared actual model limit no model call" (calls == 0)

toolLimitBlocksBeforeInvocation :: IO ()
toolLimitBlocksBeforeInvocation = do
    (manager, effects) <- effectsManager04 2 (DelegationLimits 2 4 1) []
    let root = delegationRoot manager
    spec1 <- makeToolSpec04 "read" "t1" "go"
    task1 <- expectTask "first tool child launch" (startChild04 manager root spec1)
    result1 <- delegationTaskWait task1
    assert04 "first tool child completes" (delegationTaskResultState result1 == "completed")
    beforeEffects <- readIORef effects
    spec2 <- makeToolSpec04 "read" "t2" "go"
    task2 <- expectTask "second tool child launch" (startChild04 manager root spec2)
    result2 <- delegationTaskWait task2
    assert04 "tool limit before actual invocation"
        (delegationTaskResultState result2 == "failed"
            && fmap A.errorCode (delegationTaskResultError result2) == Just "AGENT_TOOL_CALL_LIMIT")
    afterEffects <- readIORef effects
    assert04 "tool limit no invocation" (afterEffects == beforeEffects)

inheritedPolicyCannotBeReplaced :: IO ()
inheritedPolicyCannotBeReplaced =
    forM_ [False, True] $ \errorBackend -> do
        let inherited action
                | A.actionKind action /= "tool.invoke" = True
                | errorBackend = error "backend failed"
                | otherwise = False
        (manager, effects) <- effectsManager04 2 (DelegationLimits 2 4 2) [inherited]
        let root = delegationRoot manager
        model <- oneToolModel04 "read" (JObject [("text", JString "hello")])
        let spec = (defaultDelegationAgentSpec (runScriptModel04 model) "go")
                { delegationAgentTools = ["read"]
                , delegationAgentPolicy = Just allowPolicy04
                }
        task <- expectTask "inherited policy launch" (startChild04 manager root spec)
        result <- delegationTaskWait task
        let expectedCode = if errorBackend then "POLICY_ERROR" else "AGENT_POLICY_DENIED"
        assert04 ("inherited policy cannot be replaced " ++ expectedCode)
            (delegationTaskResultState result == "failed"
                && fmap A.errorCode (delegationTaskResultError result) == Just expectedCode)
        count <- readIORef effects
        assert04 "inherited policy zero effects" (count == 0)

childPolicyNarrowingScopeAndReset :: IO ()
childPolicyNarrowingScopeAndReset = do
    (manager, effects) <- effectsManager04 2 (DelegationLimits 3 6 3) []
    let root = delegationRoot manager
    model1 <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let narrowing = (defaultDelegationAgentSpec (runScriptModel04 model1) "go")
            { delegationAgentTools = ["read"]
            , delegationAgentPolicy = Just denyToolsPolicy04
            }
    task1 <- expectTask "narrowing launch" (startChild04 manager root narrowing)
    result1 <- delegationTaskWait task1
    assert04 "child policy narrows" (delegationTaskResultState result1 == "failed")
    countAfterNarrow <- readIORef effects
    assert04 "narrowed child no tool effect" (countAfterNarrow == 0)
    let emptyModel = staticResponseModel04 "empty"
        emptySpec = (defaultDelegationAgentSpec emptyModel "go")
            { delegationAgentTools = []
            , delegationAgentSessionId = "empty"
            }
    task2 <- expectTask "empty scope launch" (startChild04 manager root emptySpec)
    result2 <- delegationTaskWait task2
    assert04 "empty tool scope is valid"
        (delegationTaskResultState result2 == "completed"
            && fmap A.runOutput (delegationTaskResultRun result2) == Just "empty")
    widening <- delegationAdmit manager (Just root) ["write"] Nothing [] Nothing Nothing
    assert04 "widening rejected before budget" (delegationAdmissionOutcome widening == "scope-denied")
    consumedBefore <- delegationConsumed manager
    let resetKeys = ["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy"]
    forM_ resetKeys $ \key -> do
        value <- pure (parseJson ("{\"" ++ key ++ "\":1}"))
        payload <- either (fail . ("bad reset json: " ++)) pure value
        resetModel <- oneToolModel04 "read" (JObject [("text", JString "hello")])
        let resetSpec = (defaultDelegationAgentSpec (runScriptModel04 resetModel) "go")
                { delegationAgentTools = []
                , delegationAgentRequest = Just payload
                }
        denied <- startChild04 manager root resetSpec
        case denied of
            Left err -> assert04 ("reset denied " ++ key) (A.errorCode err == "AGENT_INVALID_OPTIONS")
            Right _ -> fail ("reset key accepted: " ++ key)
        calls <- scriptModelCalls04 resetModel
        assert04 ("reset denied no model entry " ++ key) (calls == 0)
    consumedAfter <- delegationConsumed manager
    assert04 "reset denied no ledger change"
        (delegationLimitChildRuns consumedBefore == delegationLimitChildRuns consumedAfter)
    depthManager <- newManager04 1 (DelegationLimits 2 4 2) [] [] 1 64
    let depthRoot = delegationRoot depthManager
    depthModel <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let depthSpec = (defaultDelegationAgentSpec (runScriptModel04 depthModel) "go")
            { delegationAgentTools = ["read"] }
    depthTask <- expectTask "depth child launch" (startChild04 depthManager depthRoot depthSpec)
    _ <- delegationTaskWait depthTask
    overflowModel <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let overflowSpec = (defaultDelegationAgentSpec (runScriptModel04 overflowModel) "go")
            { delegationAgentTools = ["read"] }
    depthDenied <- startChild04 depthManager (delegationTaskParent depthTask) overflowSpec
    case depthDenied of
        Left err -> assert04 "depth overflow rejected before effects" (A.errorCode err == "AGENT_INVALID_OPTIONS")
        Right _ -> fail "depth overflow admitted"
    calls <- scriptModelCalls04 overflowModel
    assert04 "depth overflow no model entry" (calls == 0)
    foreignManager <- newManager04 1 (DelegationLimits 1 1 1) [] [] 1 64
    unknownModel <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let unknownSpec = (defaultDelegationAgentSpec (runScriptModel04 unknownModel) "go")
            { delegationAgentTools = [] }
    unknown <- startChild04 manager (delegationRoot foreignManager) unknownSpec
    case unknown of
        Left err -> assert04 "unknown parent rejected" (A.errorCode err == "AGENT_INVALID_OPTIONS")
        Right _ -> fail "unknown parent admitted"
    unknownCalls <- scriptModelCalls04 unknownModel
    assert04 "unknown parent no model entry" (unknownCalls == 0)

frozenToolIdentity :: IO ()
frozenToolIdentity = do
    original <- newIORef (0 :: Int)
    replacement <- newIORef (0 :: Int)
    registry <- newIORef (Map.fromList
        [ ("read", DelegationTool (\_ -> modifyIORef' original (+ 1) >> pure (Right (JString "original"))))
        , ("write", DelegationTool (\_ -> pure (Right (JString "write"))))
        ])
    frozenTools <- readIORef registry
    manager <- newManager04 2 (DelegationLimits 2 4 2) [] (Map.toList frozenTools) 1 64
    modifyIORef' registry (Map.insert "read" (DelegationTool (\_ -> modifyIORef' replacement (+ 1) >> pure (Right (JString "replaced")))))
    _ <- pure registry
    let root = delegationRoot manager
    spec <- makeToolSpec04 "read" "frozen" "go"
    task <- expectTask "frozen tool launch" (startChild04 manager root spec)
    result <- delegationTaskWait task
    assert04 "tool identity frozen" (delegationTaskResultState result == "completed")
    originalCount <- readIORef original
    replacementCount <- readIORef replacement
    assert04 "frozen tool original invoked" (originalCount == 1 && replacementCount == 0)
    widened <- delegationAdmit manager (Just root) ["new"] Nothing [] Nothing Nothing
    assert04 "registry cannot widen" (delegationAdmissionOutcome widened == "scope-denied")

failedDispatchNoRefund :: IO ()
failedDispatchNoRefund = do
    (manager, _) <- effectsManager04 2 (DelegationLimits 2 1 0) []
    let root = delegationRoot manager
    entered <- newIORef (0 :: Int)
    let failingModel _ = do
            _ <- atomicModifyIORef' entered (\value -> let next = value + 1 in (next, next))
            pure (Left (A.AgentError "MODEL_HTTP" "model failed"))
    let failingSpec = (defaultDelegationAgentSpec failingModel "go") { delegationAgentTools = [] }
    task1 <- expectTask "failing model launch" (startChild04 manager root failingSpec)
    result1 <- delegationTaskWait task1
    assert04 "child failure observed" (delegationTaskResultState result1 == "failed")
    let siblingModel _ = do
            _ <- atomicModifyIORef' entered (\value -> let next = value + 1 in (next, next))
            pure (Right (A.Response "no" [] 0 0))
    let siblingSpec = (defaultDelegationAgentSpec siblingModel "go") { delegationAgentTools = [] }
    task2 <- expectTask "sibling launch" (startChild04 manager root siblingSpec)
    result2 <- delegationTaskWait task2
    enteredCount <- readIORef entered
    consumed <- delegationConsumed manager
    assert04 "failed dispatch never refunds sibling budget"
        (delegationTaskResultState result2 == "failed"
            && enteredCount == 1
            && delegationLimitModelCalls consumed == 1)

finalHitlEditReauthorized :: IO ()
finalHitlEditReauthorized = do
    let textPolicy action
            | A.actionKind action /= "tool.invoke" = True
            | otherwise = case A.actionArguments action of
                JObject fields -> lookup "text" fields == Just (JString "hello")
                _ -> False
    (manager, effects) <- effectsManager04 2 (DelegationLimits 2 4 2) [textPolicy]
    let root = delegationRoot manager
    model <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let editDecision _ = pure (A.InterruptDecision A.interruptEdit
            (Just (JObject [("text", JString "changed")])) "" "")
        spec = (defaultDelegationAgentSpec (runScriptModel04 model) "go")
            { delegationAgentTools = ["read"]
            , delegationAgentInterruptOn = ["read"]
            , delegationAgentOnInterruptDecision = Just editDecision
            }
    task <- expectTask "hitl edit launch" (startChild04 manager root spec)
    result <- delegationTaskWait task
    consumed <- delegationConsumed manager
    count <- readIORef effects
    assert04 "final child HITL edit reauthorized"
        (delegationTaskResultState result == "failed"
            && fmap A.errorCode (delegationTaskResultError result) == Just "AGENT_POLICY_DENIED"
            && delegationLimitToolCalls consumed == 0
            && count == 0)

queuedCancellation :: IO ()
queuedCancellation = do
    (manager, effects) <- effectsManager04 2 (DelegationLimits 2 4 2) []
    let root = delegationRoot manager
    delegationPause manager
    model <- oneToolModel04 "read" (JObject [("text", JString "hello")])
    let spec = (defaultDelegationAgentSpec (runScriptModel04 model) "go") { delegationAgentTools = ["read"] }
    task <- expectTask "queued launch" (startChild04 manager root spec)
    canceled <- delegationCancel manager (Just root)
    assert04 "queued cancel outcome" (canceled == "cancelled")
    delegationResume manager
    result <- delegationTaskWait task
    calls <- scriptModelCalls04 model
    consumed <- delegationConsumed manager
    count <- readIORef effects
    assert04 "queued cancel has zero runner entries"
        (delegationTaskResultState result == "cancelled"
            && calls == 0
            && count == 0
            && delegationLimitChildRuns consumed == 1)

queuedCancellationReleasesCapacity :: IO ()
queuedCancellationReleasesCapacity = do
    manager <- newManager04 2 (DelegationLimits 4 4 0) [] [] 1 1
    let root = delegationRoot manager
    started <- newEmptyMVar
    release <- newEmptyMVar
    firstCalls <- newIORef (0 :: Int)
    let firstModel _ = do
            _ <- atomicModifyIORef' firstCalls (\value -> (value + 1, value + 1))
            putMVar started ()
            _ <- takeMVar release
            pure (Right (A.Response "first" [] 0 0))
        firstSpec = (defaultDelegationAgentSpec firstModel "go") { delegationAgentTools = [] }
    first <- expectTask "capacity first launch" (startChild04 manager root firstSpec)
    takeMVar started
    secondCalls <- newIORef (0 :: Int)
    let secondModel _ = do
            _ <- atomicModifyIORef' secondCalls (\value -> (value + 1, value + 1))
            pure (Right (A.Response "second" [] 0 0))
        secondSpec = (defaultDelegationAgentSpec secondModel "go") { delegationAgentTools = [] }
    second <- expectTask "capacity second launch" (startChild04 manager root secondSpec)
    _ <- delegationCancel manager (Just (delegationTaskParent second))
    secondResult <- delegationTaskWait second
    assert04 "queued capacity cancel terminal"
        (delegationTaskResultState secondResult == "cancelled")
    thirdCalls <- newIORef (0 :: Int)
    let thirdModel _ = do
            _ <- atomicModifyIORef' thirdCalls (\value -> (value + 1, value + 1))
            pure (Right (A.Response "third" [] 0 0))
        thirdSpec = (defaultDelegationAgentSpec thirdModel "go") { delegationAgentTools = [] }
    third <- expectTask "queued cancel releases capacity" (startChild04 manager root thirdSpec)
    putMVar release ()
    firstResult <- delegationTaskWait first
    thirdResult <- delegationTaskWait third
    secondCallsAfter <- readIORef secondCalls
    consumed <- delegationConsumed manager
    assert04 "queued cancel capacity reuse results"
        (delegationTaskResultState firstResult == "completed"
            && delegationTaskResultState thirdResult == "completed"
            && secondCallsAfter == 0
            && delegationLimitChildRuns consumed == 3
            && delegationLimitModelCalls consumed == 2)
    _ <- delegationCancel manager (Just (delegationTaskParent first))
    preserved <- delegationTaskWait first
    assert04 "completed terminal snapshot preserved"
        (delegationTaskResultState preserved == "completed"
            && fmap A.runOutput (delegationTaskResultRun preserved) == Just "first")

runningCancellation :: IO ()
runningCancellation = do
    (manager, _) <- effectsManager04 2 (DelegationLimits 2 4 2) []
    let root = delegationRoot manager
        model _ = do
            _ <- delegationCancel manager (Just root)
            pure (Right (A.Response "remote completed" [] 0 0))
        spec = (defaultDelegationAgentSpec model "go") { delegationAgentTools = [] }
    task <- expectTask "running cancellation launch" (startChild04 manager root spec)
    result <- delegationTaskWait task
    consumed <- delegationConsumed manager
    assert04 "running cancellation keeps dispatch debit"
        (delegationTaskResultState result == "cancelled"
            && delegationLimitModelCalls consumed == 1)
    again <- delegationTaskWait task
    assert04 "single terminal result" (delegationTaskResultState again == "cancelled")

runningCancellationDefersLateResult :: IO ()
runningCancellationDefersLateResult = do
    manager <- newManager04 2 (DelegationLimits 2 2 0) [] [] 1 2
    let root = delegationRoot manager
    started <- newEmptyMVar
    release <- newEmptyMVar
    modelCalls <- newIORef (0 :: Int)
    let blockingModel _ = do
            _ <- atomicModifyIORef' modelCalls (\value -> (value + 1, value + 1))
            putMVar started ()
            _ <- takeMVar release
            pure (Right (A.Response "late" [] 0 0))
        spec = (defaultDelegationAgentSpec blockingModel "go") { delegationAgentTools = [] }
    task <- expectTask "running blocking launch" (startChild04 manager root spec)
    takeMVar started
    _ <- delegationCancel manager (Just (delegationTaskParent task))
    early <- timeout 150000 (delegationTaskWait task)
    assert04 "running cancel not terminal before runner exit"
        (case early of Nothing -> True; Just _ -> False)
    putMVar release ()
    result <- delegationTaskWait task
    consumed <- delegationConsumed manager
    assert04 "running cancel suppresses late result"
        (delegationTaskResultState result == "cancelled"
            && delegationTaskResultRun result == Nothing
            && delegationTaskResultError result == Nothing
            && delegationLimitModelCalls consumed == 1)

concurrentAdmission :: IO ()
concurrentAdmission = do
    entered <- newIORef (0 :: Int)
    let model _ = do
            _ <- atomicModifyIORef' entered (\value -> let next = value + 1 in (next, next))
            pure (Right (A.Response "ok" [] 0 0))
    manager <- newManager04 2 (DelegationLimits 4 4 0) [] [] 4 64
    let root = delegationRoot manager
    results <- mapM (\index -> do
        let spec = (defaultDelegationAgentSpec model "go")
                { delegationAgentTools = []
                , delegationAgentSessionId = "parallel-" ++ show index
                }
        (,) index <$> startChild04 manager root spec) [1 .. 24 :: Int]
    let accepted = [ task | (_, Right task) <- results ]
        refused = [ err | (_, Left err) <- results, A.errorCode err == "AGENT_INVALID_OPTIONS" ]
    mapM_ (\task -> do
        result <- delegationTaskWait task
        assert04 "concurrent task completed" (delegationTaskResultState result == "completed")) accepted
    enteredCount <- readIORef entered
    consumed <- delegationConsumed manager
    assert04 "atomic concurrent admission exact capacity"
        (length accepted == 4 && length refused == 20 && enteredCount == 4)
    assertConsumed04 manager 4 4 0 "no concurrent oversubscription"
