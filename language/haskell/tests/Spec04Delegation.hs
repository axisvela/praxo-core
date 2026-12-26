module Spec04Delegation (runSpec04Delegation) where

import Control.Monad (forM_, unless)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (sort)
import qualified Data.Map.Strict as Map
import Data.Ratio (denominator, numerator)

import qualified Praxo.Agent as A
import Praxo.Contract04.Delegation
import Praxo.Json (Json(..), asArray, asString, equalJson, field, parseJson)

import Spec04Support

runSpec04Delegation :: IO ()
runSpec04Delegation = do
    fixture <- delegationFixture
    let baseRoot = field "root" fixture
        cases = asArray (field "cases" fixture)
    stepsRef <- newIORef (0 :: Int)
    forM_ cases $ \item -> do
        let mergedRoot = case field "root" item of
                JObject _ -> deepPatch04 baseRoot (field "root" item)
                _ -> baseRoot
        manager <- managerFromRoot04 mergedRoot
        nodesRef <- newIORef (Map.singleton "root" (delegationRoot manager))
        reservationsRef <- newIORef (Map.empty :: Map.Map String DelegationReservation)
        forM_ (asArray (field "steps" item)) $ \step -> do
            outcome <- applyTraceStep manager nodesRef reservationsRef step
            assert04 (asString (field "id" item) ++ " step outcome")
                (outcome == asString (field "expect" step))
            modifyIORefRef stepsRef (+ 1)
        consumed <- delegationConsumed manager
        effects <- delegationEffects manager
        let expected = field "expect" item
        assert04 (asString (field "id" item) ++ " effects")
            (effects == jsonInt04 "effects" 0 expected)
        let expectedConsumed = field "consumed" expected
        assert04 (asString (field "id" item) ++ " consumed childRuns")
            (delegationLimitChildRuns consumed == jsonInt04 "childRuns" 0 expectedConsumed)
        assert04 (asString (field "id" item) ++ " consumed modelCalls")
            (delegationLimitModelCalls consumed == jsonInt04 "modelCalls" 0 expectedConsumed)
        assert04 (asString (field "id" item) ++ " consumed toolCalls")
            (delegationLimitToolCalls consumed == jsonInt04 "toolCalls" 0 expectedConsumed)
    stepCount <- readIORef stepsRef
    assert04 "delegation trace count 17" (length cases == 17)
    putStrLn ("SPEC04 delegation traces=17 steps=" ++ show stepCount ++ " passed")
    edgeChecks <- delegationEdges04
    putStrLn ("SPEC04 delegation root/reservation edges=" ++ show edgeChecks ++ " passed")

modifyIORefRef :: IORef Int -> (Int -> Int) -> IO ()
modifyIORefRef ref function = do
    current <- readIORef ref
    writeIORef ref (function current)

jsonInt04 :: String -> Int -> Json -> Int
jsonInt04 key fallback value = case field key value of
    JNumber number | denominator number == 1 -> fromInteger (numerator number)
    _ -> fallback

jsonBool04 :: String -> Bool -> Json -> Bool
jsonBool04 key fallback value = case field key value of
    JBool flag -> flag
    _ -> fallback

managerFromRoot04 :: Json -> IO DelegationManager
managerFromRoot04 root = do
    let maxDepthResult = parseDelegationMaxDepthJson (field "maxDepth" root)
        limitsResult = parseDelegationLimitsJson (field "limits" root)
    maxDepth <- case maxDepthResult of Left err -> fail ("invalid maxDepth: " ++ A.errorMessage err); Right value -> pure value
    limits <- case limitsResult of Left err -> fail ("invalid limits: " ++ A.errorMessage err); Right value -> pure value
    let identifier = "trace"
        config = defaultDelegationManagerConfig
            { delegationManagerMaxDepth = maxDepth
            , delegationManagerLimits = limits
            , delegationManagerTools = jsonStringArray04 (field "tools" root)
            , delegationManagerDelegable = jsonStringArray04 (field "delegable" root)
            , delegationManagerCeiling = jsonStringArray04 (field "ceiling" root)
            , delegationManagerToolBindings = []
            , delegationManagerPolicies = []
            , delegationManagerDeniedTools = jsonStringArray04 (field "deniedTools" root)
            , delegationManagerPolicyError = jsonBool04 "policyError" False root
            , delegationManagerWorkers = 1
            , delegationManagerQueueCapacity = 64
            }
    _ <- pure identifier
    outcome <- newDelegationManager config
    case outcome of
        Left err -> fail ("manager creation failed: " ++ A.errorMessage err)
        Right manager -> pure manager

applyTraceStep
    :: DelegationManager
    -> IORef (Map.Map String DelegationNode)
    -> IORef (Map.Map String DelegationReservation)
    -> Json
    -> IO String
applyTraceStep manager nodesRef reservationsRef step = do
    nodes <- readIORef nodesRef
    reservations <- readIORef reservationsRef
    let operation = asString (field "op" step)
        identifier = jsonOptionalString04 "id" step
        reservationKey = jsonOptionalString04 "reservation" step
        lookupNode name = name >>= (`Map.lookup` nodes)
        lookupReservation name = name >>= (`Map.lookup` reservations)
    case operation of
        "launch" -> do
            let parent = lookupNode (jsonOptionalString04 "parent" step)
                tools = jsonStringArray04 (field "tools" step)
                denied = jsonStringArray04 (field "deniedTools" step)
            admission <- delegationAdmit manager parent tools identifier denied Nothing (Just step)
            case (delegationAdmissionOutcome admission, delegationAdmissionNode admission, identifier) of
                ("admitted", Just node, Just key) -> do
                    writeIORef nodesRef (Map.insert key node nodes)
                    pure (delegationAdmissionOutcome admission)
                _ -> pure (delegationAdmissionOutcome admission)
        "reserve" -> do
            let node = lookupNode identifier
                unit = asString (field "unit" step)
                tool = jsonOptionalString04 "tool" step
                key = maybe "" id reservationKey
            result <- delegationReserve manager node unit key tool Nothing
            case (delegationReservationOutcome result, delegationReservationHandle result, reservationKey) of
                (_, Just handle, Just storedKey) -> writeIORef reservationsRef (Map.insert storedKey handle reservations)
                _ -> pure ()
            pure (delegationReservationOutcome result)
        "dispatch" -> delegationDispatch manager (lookupReservation reservationKey)
        "release" -> delegationRelease manager (lookupReservation reservationKey)
        "cancel" -> delegationCancel manager (lookupNode identifier)
        "call" -> do
            let node = lookupNode identifier
                unit = asString (field "unit" step)
                tool = jsonOptionalString04 "tool" step
            delegationCall manager node unit tool Nothing
        _ -> fail ("unknown trace operation: " ++ operation)

delegationEdges04 :: IO Int
delegationEdges04 = do
    let invalidLimits = [ "{}"
                        , "{\"childRuns\":1,\"modelCalls\":1}"
                        , "{\"childRuns\":true,\"modelCalls\":1,\"toolCalls\":1}"
                        , "{\"childRuns\":1.5,\"modelCalls\":1,\"toolCalls\":1}"
                        , "{\"childRuns\":-1,\"modelCalls\":1,\"toolCalls\":1}"
                        , "{\"childRuns\":2147483648,\"modelCalls\":1,\"toolCalls\":1}"
                        , "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1,\"other\":1}"
                        ]
    forM_ invalidLimits $ \text -> do
        limitsValue <- parseOrFail text
        assert04 ("invalid explicit root limits " ++ text)
            (case parseDelegationLimitsJson limitsValue of
                Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS"
                Right _ -> False)
    let invalidDepths = ["null", "true", "0.5", "-1", "2147483648"]
    forM_ invalidDepths $ \text -> do
        depthValue <- parseOrFail text
        assert04 ("invalid depth " ++ text)
            (case parseDelegationMaxDepthJson depthValue of
                Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS"
                Right _ -> False)
    manager <- newManager04 1 (DelegationLimits 1 1 1) ["read"] ["read"] ["read"] []
    let root = delegationRoot manager
    first <- delegationReserve manager (Just root) "modelCalls" "once" Nothing Nothing
    assert04 "release reservation" (delegationReservationOutcome first == "reserved")
    released <- delegationRelease manager (delegationReservationHandle first)
    assert04 "release outcome" (released == "released")
    reused <- delegationReserve manager (Just root) "modelCalls" "once" Nothing Nothing
    assert04 "released identity cannot be reused" (delegationReservationOutcome reused == "reservation-denied")
    dispatchedReleased <- delegationDispatch manager (delegationReservationHandle first)
    assert04 "released handle cannot dispatch" (dispatchedReleased == "reservation-denied")
    foreignManager <- newManager04 1 (DelegationLimits 1 1 1) ["read"] ["read"] ["read"] []
    foreignAdmission <- delegationAdmit manager (Just (delegationRoot foreignManager)) [] Nothing [] Nothing Nothing
    assert04 "foreign parent handle denied" (delegationAdmissionOutcome foreignAdmission == "parent-denied")
    let snapshotPolicy action =
            A.actionKind action /= "tool.invoke" || case A.actionArguments action of
                JObject fields -> lookup "value" fields == Just (JString "original")
                _ -> False
    snapshotManager <- newManagerWithPolicies04 1 (DelegationLimits 1 1 1) ["read"] ["read"] ["read"] [snapshotPolicy]
    let snapshotRoot = delegationRoot snapshotManager
        originalAction = A.Action "tool.invoke" "snapshot" "read" (JObject [("value", JString "original")])
    reserved <- delegationReserve snapshotManager (Just snapshotRoot) "toolCalls" "snapshot" (Just "read") (Just originalAction)
    assert04 "snapshot reservation outcome" (delegationReservationOutcome reserved == "reserved")
    dispatched <- delegationDispatch snapshotManager (delegationReservationHandle reserved)
    assert04 "reservation owns private argument snapshot" (dispatched == "dispatched")
    pure 6

newManager04
    :: Int
    -> DelegationLimits
    -> [String]
    -> [String]
    -> [String]
    -> [DelegationPolicy]
    -> IO DelegationManager
newManager04 = newManagerWithPolicies04

newManagerWithPolicies04
    :: Int
    -> DelegationLimits
    -> [String]
    -> [String]
    -> [String]
    -> [DelegationPolicy]
    -> IO DelegationManager
newManagerWithPolicies04 maxDepth limits tools delegable ceiling policies = do
    let config = defaultDelegationManagerConfig
            { delegationManagerMaxDepth = maxDepth
            , delegationManagerLimits = limits
            , delegationManagerTools = tools
            , delegationManagerDelegable = delegable
            , delegationManagerCeiling = ceiling
            , delegationManagerPolicies = policies
            }
    outcome <- newDelegationManager config
    case outcome of
        Left err -> fail ("edge manager creation failed: " ++ A.errorMessage err)
        Right manager -> pure manager

parseOrFail :: String -> IO Json
parseOrFail text = case parseJson text of
    Right value -> pure value
    Left problem -> fail ("invalid test JSON " ++ text ++ ": " ++ problem)

_unusedDelegationImports :: ([String] -> Int, Json -> Bool)
_unusedDelegationImports = (length . sort, \value -> case value of JNull -> True; _ -> False)
