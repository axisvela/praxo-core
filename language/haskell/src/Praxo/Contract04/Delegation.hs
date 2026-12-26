module Praxo.Contract04.Delegation
  ( DelegationLimits(..)
  , DelegationTool(..)
  , DelegationPolicy
  , DelegationManagerConfig(..)
  , defaultDelegationManagerConfig
  , DelegationManager
  , DelegationNode
  , DelegationAdmission(..)
  , DelegationReservation(..)
  , DelegationReservationResult(..)
  , DelegationCancelHook
  , parseDelegationLimitsJson
  , parseDelegationMaxDepthJson
  , newDelegationManager
  , delegationRoot
  , delegationAdmit
  , delegationAuthorizeCode
  , delegationReserve
  , delegationDispatch
  , delegationRelease
  , delegationCall
  , delegationCancel
  , delegationConsumed
  , delegationEffects
  , delegationNodeDepth
  , delegationNodeTools
  , delegationNodeIsCancelled
  , delegationFrozenTool
  , delegationRegisterCancelHook
  , delegationWorkerCount
  , delegationQueueCapacity
  , delegationManagerIdentity
  , delegationNodeIdentity
  ) where

import Control.Concurrent.MVar (MVar, modifyMVar, newMVar, readMVar)
import Control.Exception (SomeException, evaluate, try)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.List (nub, sort)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Maybe (fromMaybe)
import Data.Ratio (denominator, numerator)
import System.IO.Unsafe (unsafePerformIO)

import qualified Praxo.Agent as A
import Praxo.Json (Json(..))

data DelegationLimits = DelegationLimits
  { delegationLimitChildRuns :: Int
  , delegationLimitModelCalls :: Int
  , delegationLimitToolCalls :: Int
  } deriving (Eq, Show)

newtype DelegationTool = DelegationTool
  { delegationToolInvoke :: A.ToolCall -> IO (Either A.AgentError Json)
  }

type DelegationPolicy = A.Action -> Bool

type DelegationCancelHook = [Int] -> IO ()

data DelegationManagerConfig = DelegationManagerConfig
  { delegationManagerMaxDepth :: Int
  , delegationManagerLimits :: DelegationLimits
  , delegationManagerTools :: [String]
  , delegationManagerDelegable :: [String]
  , delegationManagerCeiling :: [String]
  , delegationManagerToolBindings :: [(String, DelegationTool)]
  , delegationManagerPolicies :: [DelegationPolicy]
  , delegationManagerDeniedTools :: [String]
  , delegationManagerPolicyError :: Bool
  , delegationManagerWorkers :: Int
  , delegationManagerQueueCapacity :: Int
  }

defaultDelegationManagerConfig :: DelegationManagerConfig
defaultDelegationManagerConfig = DelegationManagerConfig
  { delegationManagerMaxDepth = 1
  , delegationManagerLimits = DelegationLimits 1 1 1
  , delegationManagerTools = []
  , delegationManagerDelegable = []
  , delegationManagerCeiling = []
  , delegationManagerToolBindings = []
  , delegationManagerPolicies = []
  , delegationManagerDeniedTools = []
  , delegationManagerPolicyError = False
  , delegationManagerWorkers = 1
  , delegationManagerQueueCapacity = 64
  }

data DelegationNode = DelegationNode
  { delegationNodeManagerToken :: Integer
  , delegationNodeId :: Int
  } deriving (Eq, Show)

data DelegationManager = DelegationManager
  { delegationManagerToken :: Integer
  , delegationManagerLock :: MVar DelegationState
  , delegationManagerCancelHooks :: MVar [DelegationCancelHook]
  , delegationManagerWorkerCount :: Int
  , delegationManagerQueueCapacityValue :: Int
  }

data NodeData = NodeData
  { nodeDataParent :: Maybe Int
  , nodeDataDepth :: Int
  , nodeDataTools :: [String]
  , nodeDataDelegable :: [String]
  , nodeDataDenied :: [String]
  , nodeDataPolicies :: [DelegationPolicy]
  , nodeDataPolicyError :: Bool
  , nodeDataCancelled :: Bool
  }

data ReservationData = ReservationData
  { reservationDataNode :: Int
  , reservationDataUnit :: String
  , reservationDataTool :: Maybe String
  , reservationDataAction :: Maybe A.Action
  , reservationDataKey :: String
  }

data DelegationState = DelegationState
  { stateMaxDepth :: Int
  , stateLimits :: DelegationLimits
  , stateConsumed :: DelegationLimits
  , stateEffects :: Int
  , stateNodes :: Map.Map Int NodeData
  , stateIdentities :: Map.Map String Int
  , stateReservations :: Map.Map String ReservationData
  , stateUsedReservations :: Set.Set String
  , stateSequence :: Int
  , stateFrozenTools :: Map.Map String DelegationTool
  }

data DelegationAdmission = DelegationAdmission
  { delegationAdmissionOutcome :: String
  , delegationAdmissionNode :: Maybe DelegationNode
  } deriving (Eq, Show)

data DelegationReservation = DelegationReservation
  { delegationReservationManager :: Integer
  , delegationReservationKey :: String
  } deriving (Eq, Show)

data DelegationReservationResult = DelegationReservationResult
  { delegationReservationOutcome :: String
  , delegationReservationHandle :: Maybe DelegationReservation
  } deriving (Eq, Show)

{-# NOINLINE nextTokenRef #-}
nextTokenRef :: IORef Integer
nextTokenRef = unsafePerformIO (newIORef 0)

nextManagerToken :: IO Integer
nextManagerToken = atomicModifyIORef' nextTokenRef (\value -> (value + 1, value + 1))

parsePortableInteger :: String -> Json -> Either A.AgentError Int
parsePortableInteger label (JNumber value)
    | denominator value == 1 =
        let integer = toInteger (numerator value)
        in if integer >= 0 && integer <= 2147483647
            then Right (fromInteger integer)
            else Left (A.AgentError "AGENT_INVALID_OPTIONS" ("invalid portable integer: " ++ label))
parsePortableInteger label _ =
    Left (A.AgentError "AGENT_INVALID_OPTIONS" ("invalid portable integer: " ++ label))

parseDelegationMaxDepthJson :: Json -> Either A.AgentError Int
parseDelegationMaxDepthJson = parsePortableInteger "maxDepth"

parseDelegationLimitsJson :: Json -> Either A.AgentError DelegationLimits
parseDelegationLimitsJson (JObject fields) = do
    let keys = map fst fields
        required = ["childRuns", "modelCalls", "toolCalls"]
    if length keys /= 3 || any (`notElem` required) keys || any (`notElem` keys) required
        then Left (A.AgentError "AGENT_INVALID_OPTIONS" "three explicit budgets required")
        else do
            childRuns <- maybe (Left missing) (parsePortableInteger "childRuns") (lookup "childRuns" fields)
            modelCalls <- maybe (Left missing) (parsePortableInteger "modelCalls") (lookup "modelCalls" fields)
            toolCalls <- maybe (Left missing) (parsePortableInteger "toolCalls") (lookup "toolCalls" fields)
            Right (DelegationLimits childRuns modelCalls toolCalls)
  where
    missing = A.AgentError "AGENT_INVALID_OPTIONS" "three explicit budgets required"
parseDelegationLimitsJson _ =
    Left (A.AgentError "AGENT_INVALID_OPTIONS" "three explicit budgets required")

uniqueSorted :: [String] -> [String]
uniqueSorted = sort . nub

intersectNames :: [String] -> [String] -> [String]
intersectNames left right = uniqueSorted [ item | item <- left, item `elem` right ]

limitFor :: DelegationLimits -> String -> Int
limitFor limits unit = case unit of
    "childRuns" -> delegationLimitChildRuns limits
    "modelCalls" -> delegationLimitModelCalls limits
    "toolCalls" -> delegationLimitToolCalls limits
    _ -> 0

consumedFor :: DelegationLimits -> String -> Int
consumedFor = limitFor

incrementLimits :: String -> DelegationLimits -> DelegationLimits
incrementLimits unit limits = case unit of
    "childRuns" -> limits { delegationLimitChildRuns = delegationLimitChildRuns limits + 1 }
    "modelCalls" -> limits { delegationLimitModelCalls = delegationLimitModelCalls limits + 1 }
    "toolCalls" -> limits { delegationLimitToolCalls = delegationLimitToolCalls limits + 1 }
    _ -> limits

newDelegationManager :: DelegationManagerConfig -> IO (Either A.AgentError DelegationManager)
newDelegationManager config
    | delegationManagerMaxDepth config < 0 || delegationManagerMaxDepth config > 2147483647 =
        pure (Left (A.AgentError "AGENT_INVALID_OPTIONS" "invalid explicit depth"))
    | any (\value -> value < 0 || value > 2147483647)
        [ delegationLimitChildRuns (delegationManagerLimits config)
        , delegationLimitModelCalls (delegationManagerLimits config)
        , delegationLimitToolCalls (delegationManagerLimits config)
        ] = pure (Left (A.AgentError "AGENT_INVALID_OPTIONS" "invalid explicit budget"))
    | delegationManagerWorkers config < 1 || delegationManagerWorkers config > 1024 =
        pure (Left (A.AgentError "AGENT_INVALID_OPTIONS" "invalid worker bound"))
    | delegationManagerQueueCapacity config < 1 || delegationManagerQueueCapacity config > 2147483647 =
        pure (Left (A.AgentError "AGENT_INVALID_OPTIONS" "invalid queue capacity"))
    | otherwise = do
        token <- nextManagerToken
        let frozen = intersectNames (delegationManagerTools config) (delegationManagerCeiling config)
            toolMap = Map.fromList [ (name, tool) | (name, tool) <- delegationManagerToolBindings config, name `elem` frozen ]
            rootData = NodeData
                { nodeDataParent = Nothing
                , nodeDataDepth = 0
                , nodeDataTools = frozen
                , nodeDataDelegable = uniqueSorted (delegationManagerDelegable config)
                , nodeDataDenied = uniqueSorted (delegationManagerDeniedTools config)
                , nodeDataPolicies = delegationManagerPolicies config
                , nodeDataPolicyError = delegationManagerPolicyError config
                , nodeDataCancelled = False
                }
            initial = DelegationState
                { stateMaxDepth = delegationManagerMaxDepth config
                , stateLimits = delegationManagerLimits config
                , stateConsumed = DelegationLimits 0 0 0
                , stateEffects = 0
                , stateNodes = Map.singleton 0 rootData
                , stateIdentities = Map.singleton "root" 0
                , stateReservations = Map.empty
                , stateUsedReservations = Set.empty
                , stateSequence = 0
                , stateFrozenTools = toolMap
                }
        lock <- newMVar initial
        hooks <- newMVar []
        pure (Right (DelegationManager token lock hooks
            (delegationManagerWorkers config) (delegationManagerQueueCapacity config)))

delegationRoot :: DelegationManager -> DelegationNode
delegationRoot manager = DelegationNode (delegationManagerToken manager) 0

nodeOwned :: DelegationManager -> DelegationState -> Maybe DelegationNode -> Maybe Int
nodeOwned manager state (Just (DelegationNode token nodeId))
    | token == delegationManagerToken manager && Map.member nodeId (stateNodes state) = Just nodeId
nodeOwned _ _ _ = Nothing

available :: DelegationState -> String -> Bool
available state unit =
    let held = length [ () | item <- Map.elems (stateReservations state), reservationDataUnit item == unit ]
    in consumedFor (stateConsumed state) unit + held < limitFor (stateLimits state) unit

delegationAdmit
    :: DelegationManager
    -> Maybe DelegationNode
    -> [String]
    -> Maybe String
    -> [String]
    -> Maybe DelegationPolicy
    -> Maybe Json
    -> IO DelegationAdmission
delegationAdmit manager parent tools identity deniedTools childPolicy request =
    modifyMVar (delegationManagerLock manager) $ \state ->
        if resetRequested request
            then pure (state, DelegationAdmission "reset-denied" Nothing)
            else case nodeOwned manager state parent of
                Nothing -> pure (state, DelegationAdmission "parent-denied" Nothing)
                Just parentId ->
                    let parentData = stateNodes state Map.! parentId
                    in if nodeDataCancelled parentData
                        then pure (state, DelegationAdmission "cancelled" Nothing)
                        else
                            let (childKey, sequenceAfterKey) = case identity of
                                    Just provided | not (null provided) -> (provided, stateSequence state)
                                    _ ->
                                        let next = stateSequence state + 1
                                        in ("child-" ++ show next, next)
                            in if Map.member childKey (stateIdentities state)
                                then pure (state, DelegationAdmission "identity-denied" Nothing)
                                else if nodeDataDepth parentData + 1 > stateMaxDepth state
                                    then pure (state, DelegationAdmission "depth-denied" Nothing)
                                    else
                                        let requested = uniqueSorted tools
                                            allowedScope = intersectNames (nodeDataTools parentData) (nodeDataDelegable parentData)
                                        in if any (`notElem` allowedScope) requested
                                            then pure (state, DelegationAdmission "scope-denied" Nothing)
                                            else if consumedFor (stateConsumed state) "childRuns" >= delegationLimitChildRuns (stateLimits state)
                                                then pure (state, DelegationAdmission "budget-denied" Nothing)
                                                else
                                                    let newNodeId = if Map.null (stateNodes state) then 0 else fst (Map.findMax (stateNodes state)) + 1
                                                        childData = NodeData
                                                            { nodeDataParent = Just parentId
                                                            , nodeDataDepth = nodeDataDepth parentData + 1
                                                            , nodeDataTools = requested
                                                            , nodeDataDelegable = intersectNames requested (nodeDataDelegable parentData)
                                                            , nodeDataDenied = uniqueSorted (nodeDataDenied parentData ++ deniedTools)
                                                            , nodeDataPolicies = nodeDataPolicies parentData ++ maybe [] (: []) childPolicy
                                                            , nodeDataPolicyError = nodeDataPolicyError parentData
                                                            , nodeDataCancelled = False
                                                            }
                                                        updated = state
                                                            { stateConsumed = incrementLimits "childRuns" (stateConsumed state)
                                                            , stateNodes = Map.insert newNodeId childData (stateNodes state)
                                                            , stateIdentities = Map.insert childKey newNodeId (stateIdentities state)
                                                            , stateSequence = sequenceAfterKey
                                                            }
                                                    in pure (updated,
                                                        DelegationAdmission "admitted" (Just (DelegationNode (delegationManagerToken manager) newNodeId)))
  where
    resetRequested (Just (JObject fields)) =
        any (`elem` ["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy"]) (map fst fields)
    resetRequested _ = False

authorizeInState
    :: DelegationManager
    -> DelegationState
    -> Maybe DelegationNode
    -> String
    -> Maybe String
    -> Maybe A.Action
    -> IO String
authorizeInState manager state node unit tool maybeAction = case nodeOwned manager state node of
    Nothing -> pure "parent-denied"
    Just nodeId ->
        let nodeData = stateNodes state Map.! nodeId
        in if nodeDataCancelled nodeData
            then pure "cancelled"
            else if unit /= "modelCalls" && unit /= "toolCalls"
                then pure "unit-denied"
                else if unit == "toolCalls" && maybe True (`notElem` nodeDataTools nodeData) tool
                    then pure "scope-denied"
                    else if nodeDataPolicyError nodeData
                        then pure "policy-error"
                        else if unit == "toolCalls" && maybe False (`elem` nodeDataDenied nodeData) tool
                            then pure "policy-denied"
                            else evaluatePolicies nodeData
  where
    evaluatePolicies nodeData = go (nodeDataPolicies nodeData)
    go [] = pure "allowed"
    go (policy:rest) = do
        let action = buildAction unit tool maybeAction
        outcome <- try (evaluate (policy action)) :: IO (Either SomeException Bool)
        case outcome of
            Right True -> go rest
            Right False -> pure "policy-denied"
            Left _ -> pure "policy-error"

buildAction :: String -> Maybe String -> Maybe A.Action -> A.Action
buildAction unit tool maybeAction =
    let provided = maybeAction
        defaultKind = if unit == "modelCalls" then "model.generate" else "tool.invoke"
        kind = case provided of
            Just action | not (null (A.actionKind action)) -> A.actionKind action
            _ -> defaultKind
        sessionValue = maybe "" A.actionSessionId provided
        toolName = case tool of
            Just name | not (null name) -> name
            _ -> maybe "" A.actionToolName provided
        arguments = maybe (JObject []) A.actionArguments provided
    in A.Action kind sessionValue toolName arguments

delegationAuthorizeCode :: DelegationManager -> DelegationNode -> String -> Maybe String -> Maybe A.Action -> IO String
delegationAuthorizeCode manager node unit tool action = do
    state <- readMVar (delegationManagerLock manager)
    authorizeInState manager state (Just node) unit tool action

delegationReserve
    :: DelegationManager
    -> Maybe DelegationNode
    -> String
    -> String
    -> Maybe String
    -> Maybe A.Action
    -> IO DelegationReservationResult
delegationReserve manager node unit key tool action = do
    state <- readMVar (delegationManagerLock manager)
    auth <- authorizeInState manager state node unit tool action
    if auth /= "allowed"
        then pure (DelegationReservationResult auth Nothing)
        else modifyMVar (delegationManagerLock manager) $ \current ->
            case nodeOwned manager current node of
                Nothing -> pure (current, DelegationReservationResult "parent-denied" Nothing)
                Just nodeId ->
                    let nodeData = currentNodes current Map.! nodeId
                    in if nodeDataCancelled nodeData
                        then pure (current, DelegationReservationResult "cancelled" Nothing)
                        else if Set.member key (stateUsedReservations current)
                            then pure (current, DelegationReservationResult "reservation-denied" Nothing)
                            else if not (available current unit)
                                then pure (current, DelegationReservationResult "budget-denied" Nothing)
                                else
                                    let saved = ReservationData nodeId unit tool action key
                                        updated = current
                                            { stateReservations = Map.insert key saved (stateReservations current)
                                            , stateUsedReservations = Set.insert key (stateUsedReservations current)
                                            }
                                    in pure (updated, DelegationReservationResult "reserved"
                                        (Just (DelegationReservation (delegationManagerToken manager) key)))
  where
    currentNodes = stateNodes

delegationDispatch :: DelegationManager -> Maybe DelegationReservation -> IO String
delegationDispatch _ Nothing = pure "reservation-denied"
delegationDispatch manager (Just reservation)
    | delegationReservationManager reservation /= delegationManagerToken manager = pure "reservation-denied"
    | otherwise = do
        popped <- modifyMVar (delegationManagerLock manager) $ \state ->
            case Map.lookup (delegationReservationKey reservation) (stateReservations state) of
                Nothing -> pure (state, Nothing)
                Just saved -> pure (state { stateReservations = Map.delete (delegationReservationKey reservation) (stateReservations state) }, Just saved)
        case popped of
            Nothing -> pure "reservation-denied"
            Just saved -> do
                state <- readMVar (delegationManagerLock manager)
                let nodeHandle = DelegationNode (delegationManagerToken manager) (reservationDataNode saved)
                auth <- authorizeInState manager state (Just nodeHandle) (reservationDataUnit saved)
                    (reservationDataTool saved) (reservationDataAction saved)
                if auth /= "allowed"
                    then pure auth
                    else modifyMVar (delegationManagerLock manager) $ \current ->
                        let unit = reservationDataUnit saved
                            updated = current
                                { stateConsumed = incrementLimits unit (stateConsumed current)
                                , stateEffects = stateEffects current + if unit == "toolCalls" then 1 else 0
                                }
                        in pure (updated, "dispatched")

delegationRelease :: DelegationManager -> Maybe DelegationReservation -> IO String
delegationRelease _ Nothing = pure "reservation-denied"
delegationRelease manager (Just reservation)
    | delegationReservationManager reservation /= delegationManagerToken manager = pure "reservation-denied"
    | otherwise = modifyMVar (delegationManagerLock manager) $ \state ->
        let key = delegationReservationKey reservation
        in if Map.member key (stateReservations state)
            then pure (state { stateReservations = Map.delete key (stateReservations state) }, "released")
            else pure (state, "reservation-denied")

delegationCall
    :: DelegationManager
    -> Maybe DelegationNode
    -> String
    -> Maybe String
    -> Maybe A.Action
    -> IO String
delegationCall manager node unit tool action = do
    key <- modifyMVar (delegationManagerLock manager) $ \state ->
        let next = stateSequence state + 1
        in pure (state { stateSequence = next }, "call-" ++ show next)
    reserved <- delegationReserve manager node unit key tool action
    case delegationReservationOutcome reserved of
        "reserved" -> delegationDispatch manager (delegationReservationHandle reserved)
        other -> pure other

delegationCancel :: DelegationManager -> Maybe DelegationNode -> IO String
delegationCancel manager node = do
    (canceledIds, outcome) <- modifyMVar (delegationManagerLock manager) $ \state ->
        case nodeOwned manager state node of
            Nothing -> pure (state, ([], "parent-denied"))
            Just nodeId ->
                let canceledIds = [ nodeKey
                                  | (nodeKey, nodeData) <- Map.toList (stateNodes state)
                                  , isDescendantOrSelf nodeId nodeKey (stateNodes state) nodeData
                                  ]
                    nodesUpdated = Map.mapWithKey
                        (\nodeKey dataValue -> if nodeKey `elem` canceledIds
                            then dataValue { nodeDataCancelled = True } else dataValue)
                        (stateNodes state)
                    reservationsUpdated = Map.filter
                        (\item -> reservationDataNode item `notElem` canceledIds)
                        (stateReservations state)
                    updated = state { stateNodes = nodesUpdated, stateReservations = reservationsUpdated }
                in pure (updated, (canceledIds, "cancelled"))
    if outcome == "cancelled"
        then do
            hooks <- readMVar (delegationManagerCancelHooks manager)
            mapM_ (\hook -> do _ <- try (hook canceledIds) :: IO (Either SomeException ()); pure ()) hooks
            pure outcome
        else pure outcome
  where
    isDescendantOrSelf root key nodes nodeData
        | key == root = True
        | otherwise = case nodeDataParent nodeData of
            Nothing -> False
            Just parentId -> case Map.lookup parentId nodes of
                Nothing -> False
                Just parentData -> isDescendantOrSelf root parentId nodes parentData

delegationConsumed :: DelegationManager -> IO DelegationLimits
delegationConsumed manager = stateConsumed <$> readMVar (delegationManagerLock manager)

delegationEffects :: DelegationManager -> IO Int
delegationEffects manager = stateEffects <$> readMVar (delegationManagerLock manager)

delegationNodeDepth :: DelegationManager -> DelegationNode -> IO Int
delegationNodeDepth manager node = do
    state <- readMVar (delegationManagerLock manager)
    pure $ case nodeOwned manager state (Just node) of
        Just nodeId -> nodeDataDepth (stateNodes state Map.! nodeId)
        Nothing -> -1

delegationNodeTools :: DelegationManager -> DelegationNode -> IO [String]
delegationNodeTools manager node = do
    state <- readMVar (delegationManagerLock manager)
    pure $ case nodeOwned manager state (Just node) of
        Just nodeId -> nodeDataTools (stateNodes state Map.! nodeId)
        Nothing -> []

delegationNodeIsCancelled :: DelegationManager -> DelegationNode -> IO Bool
delegationNodeIsCancelled manager node = do
    state <- readMVar (delegationManagerLock manager)
    pure $ case nodeOwned manager state (Just node) of
        Just nodeId -> nodeDataCancelled (stateNodes state Map.! nodeId)
        Nothing -> True

delegationFrozenTool :: DelegationManager -> String -> IO (Maybe DelegationTool)
delegationFrozenTool manager name = Map.lookup name . stateFrozenTools <$> readMVar (delegationManagerLock manager)

delegationRegisterCancelHook :: DelegationManager -> DelegationCancelHook -> IO ()
delegationRegisterCancelHook manager hook =
    modifyMVar (delegationManagerCancelHooks manager) $ \hooks -> pure (hooks ++ [hook], ())

delegationWorkerCount :: DelegationManager -> Int
delegationWorkerCount = delegationManagerWorkerCount

delegationQueueCapacity :: DelegationManager -> Int
delegationQueueCapacity = delegationManagerQueueCapacityValue

delegationManagerIdentity :: DelegationManager -> Integer
delegationManagerIdentity = delegationManagerToken

delegationNodeIdentity :: DelegationNode -> Int
delegationNodeIdentity = delegationNodeId
