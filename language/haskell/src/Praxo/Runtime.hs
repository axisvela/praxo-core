module Praxo.Runtime
    ( MemoryRecord(..), MemoryStore, newMemoryStore, memoryPut, memorySearch
    , Event(..), Sink(..), newSink, multiSink, filterSink, piiRedactedSink, emitSink, emitSinkEither, sinkKinds, sinkKindLists
    , streamKinds
    , newCheckpoint, registerCheckpoint, checkpointMarshal, checkpointUnmarshal
    , PathGrant(..), PathChecker(..), Decision(..), normalizePath, pathChecker, pathCheck, pathAllowed
    , ContextBudget(..), ContextMessage(..), estimateTokens, compactContext, messageWire
    ) where

import Control.Exception (IOException, throw, try)
import Data.Char (toLower)
import Data.List (intercalate, isInfixOf, sortBy)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import Data.Ord (comparing)
import Praxo.Agent (AgentError(..))
import Praxo.Json (Json(..), asString, encodeJson, field, parseJson)
import Praxo.Pii (redactEventValue)
import System.Directory (canonicalizePath, doesPathExist, getCurrentDirectory, getSymbolicLinkTarget, pathIsSymbolicLink)
import System.FilePath (isAbsolute, takeDirectory, takeFileName, (</>))
import System.Info (os)

data MemoryRecord = MemoryRecord
    { recordId :: String
    , recordFrame :: String
    , recordContent :: String
    , recordCreatedAt :: String
    } deriving (Eq, Show)

data MemoryStore = MemoryStore
    { storeRecords :: Map String [MemoryRecord]
    , storeSequence :: Int
    } deriving (Eq, Show)

newMemoryStore :: MemoryStore
newMemoryStore = MemoryStore Map.empty 0

memoryPut :: MemoryStore -> String -> MemoryRecord -> (MemoryStore, MemoryRecord)
memoryPut store session record =
    let (withId, nextSequence) =
            if null (recordId record)
                then (record { recordId = "mem-" ++ show (storeSequence store) ++ "-" ++ show (length current) }, storeSequence store + 1)
                else (record, storeSequence store)
        withTime = if null (recordCreatedAt withId) then withId { recordCreatedAt = show nextSequence } else withId
        current = Map.findWithDefault [] session (storeRecords store)
        updated = store { storeRecords = Map.insert session (current ++ [withTime]) (storeRecords store), storeSequence = nextSequence }
    in (updated, withTime)

memorySearch :: MemoryStore -> String -> String -> Int -> [MemoryRecord]
memorySearch store session query limit =
    let needle = map toLower query
        records = Map.findWithDefault [] session (storeRecords store)
        matches = filter (\record -> null needle || needle `isInfixOf` map toLower (recordContent record)) records
        ordered = sortBy (flip (comparing recordCreatedAt)) matches
    in if limit > 0 then take limit ordered else ordered

data Event = Event
    { eventKind :: String
    , eventSessionId :: String
    , eventRunId :: Maybe String
    , eventData :: Json
    } deriving (Eq, Show)

data Sink = RecordSink [String] | MultiSink [Sink] | FilterSink Sink [String] | PiiRedactedSink Sink deriving (Eq, Show)

newSink :: Sink
newSink = RecordSink []

multiSink :: [Sink] -> Sink
multiSink = MultiSink

filterSink :: Sink -> [String] -> Sink
filterSink = FilterSink

piiRedactedSink :: Sink -> Sink
piiRedactedSink = PiiRedactedSink

emitSink :: Sink -> Event -> Sink
emitSink sink event = either throw id (emitSinkEither sink event)

emitSinkEither :: Sink -> Event -> Either AgentError Sink
emitSinkEither (MultiSink sinks) event = MultiSink <$> mapM (`emitSinkEither` event) sinks
emitSinkEither (FilterSink target predicate) event
    | null predicate || eventKind event `elem` predicate =
        FilterSink <$> emitSinkEither target event <*> pure predicate
    | otherwise = Right (FilterSink target predicate)
emitSinkEither (PiiRedactedSink target) event = do
    dataValue <- redactEventValue (eventData event)
    PiiRedactedSink <$> emitSinkEither target (event { eventData = dataValue })
emitSinkEither (RecordSink kinds) event = Right (RecordSink (kinds ++ [eventKind event]))

sinkKinds :: Sink -> [String]
sinkKinds (RecordSink kinds) = kinds
sinkKinds (FilterSink target _) = sinkKinds target
sinkKinds (PiiRedactedSink target) = sinkKinds target
sinkKinds (MultiSink _) = []

sinkKindLists :: Sink -> [[String]]
sinkKindLists (MultiSink sinks) = map sinkKinds sinks
sinkKindLists sink = [sinkKinds sink]

streamKinds :: [String]
streamKinds = ["values", "updates", "messages", "tasks", "debug", "checkpoint"]

type CheckpointAllowlist = [String]

newCheckpoint :: CheckpointAllowlist
newCheckpoint = []

registerCheckpoint :: CheckpointAllowlist -> String -> Either String CheckpointAllowlist
registerCheckpoint _ "" = Left "CHECKPOINT_ERROR"
registerCheckpoint allowlist kind = Right (allowlist ++ [kind | kind `notElem` allowlist])

checkpointMarshal :: CheckpointAllowlist -> String -> Json -> Either String String
checkpointMarshal allowlist kind value
    | kind `elem` allowlist = encodeJson (JObject [("type", JString kind), ("data", value)])
    | otherwise = Left "CHECKPOINT_TYPE_NOT_ALLOWED"

checkpointUnmarshal :: CheckpointAllowlist -> String -> Either String Json
checkpointUnmarshal allowlist raw = do
    envelope <- either (const (Left "CHECKPOINT_ERROR")) Right (parseJson raw)
    let kind = asString (field "type" envelope)
    if kind `elem` allowlist
        then Right (field "data" envelope)
        else Left "CHECKPOINT_TYPE_NOT_ALLOWED"

data PathGrant = PathGrant { grantRoot :: String, grantAccess :: String } deriving (Eq, Show)
newtype PathChecker = PathChecker [PathGrant] deriving (Eq, Show)
data Decision = Decision { decisionAllowed :: Bool, decisionReason :: String } deriving (Eq, Show)

normalizePath :: String -> String
normalizePath value =
    let path = map (\c -> if c == '\\' then '/' else c) value
        (prefix, body, absolute) =
            case path of
                drive : ':' : rest -> let isAbs = take 1 rest == "/" in (drive : ":" ++ if isAbs then "/" else "", rest, isAbs)
                '/' : _ -> ("/", path, True)
                _ -> ("", path, False)
        parts = reduce absolute (splitSlash body)
        result = prefix ++ intercalate "/" parts
    in if os == "mingw32" then map toLower result else result

splitSlash :: String -> [String]
splitSlash "" = [""]
splitSlash text = case break (== '/') text of
    (part, []) -> [part]
    (part, _ : rest) -> part : splitSlash rest

reduce :: Bool -> [String] -> [String]
reduce absolute = foldl step []
  where
    step acc "" = acc
    step acc "." = acc
    step acc ".."
        | null acc = if absolute then [] else [".."]
        | last acc == ".." = acc ++ [".."]
        | otherwise = init acc
    step acc part = acc ++ [part]

pathChecker :: [PathGrant] -> IO (Either String PathChecker)
pathChecker grants = do
    checked <- mapM checkGrant grants
    pure $ case sequence checked of
        Left code -> Left code
        Right resolved -> Right (PathChecker resolved)
  where
    checkGrant grant
        | null (grantRoot grant) = pure (Left "POLICY_ERROR")
        | grantAccess grant `notElem` ["read", "write", "readwrite"] = pure (Left "POLICY_ERROR")
        | otherwise = do
            resolved <- canonicalize (grantRoot grant)
            pure $ case resolved of
                Left code -> Left code
                Right root -> Right grant { grantRoot = root }

pathCheck :: PathChecker -> String -> String -> IO (Either String Decision)
pathCheck (PathChecker grants) target need
    | need `notElem` ["read", "write", "readwrite"] = pure (Left "POLICY_ERROR")
    | null grants = pure (Right (Decision False "no allowed roots"))
    | otherwise = do
        resolved <- canonicalize target
        pure $ case resolved of
            Left code -> Left code
            Right value -> decide value
  where
    decide resolved
        | any matches grants = Right (Decision True "allowed")
        | any (\grant -> within (grantRoot grant) resolved) grants = Right (Decision False "insufficient grant")
        | otherwise = Right (Decision False "outside roots")
      where
        matches grant = within (grantRoot grant) resolved && allows (grantAccess grant) need
        within root value =
            let prefix = if not (null root) && last root == '/' then root else root ++ "/"
            in root == value || (length value > length root && prefix `isPrefixOf` value)

allows :: String -> String -> Bool
allows "readwrite" _ = True
allows "read" "read" = True
allows "write" "write" = True
allows _ _ = False

pathAllowed :: PathChecker -> String -> String -> IO Bool
pathAllowed checker target need = do
    result <- pathCheck checker target need
    pure $ case result of
        Right decision -> decisionAllowed decision
        Left _ -> False

canonicalize :: String -> IO (Either String String)
canonicalize value = do
    current <- getCurrentDirectory
    let anchored = if isAbsolute value then value else current </> value
    resolved <- resolveSteps 0 anchored
    pure (fmap normalizePath resolved)
  where
    resolveSteps steps path
        | steps > 256 = pure (Left "POLICY_ERROR")
        | otherwise = do
            exists <- doesPathExist path
            if exists
                then do
                    result <- try (canonicalizePath path) :: IO (Either IOException FilePath)
                    pure $ case result of
                        Left _ -> Left "POLICY_ERROR"
                        Right resolved -> Right (normalizePath resolved)
                else do
                    linkResult <- try (pathIsSymbolicLink path) :: IO (Either IOException Bool)
                    let isLink = either (const False) id linkResult
                    if isLink
                        then do
                            targetResult <- try (getSymbolicLinkTarget path) :: IO (Either IOException FilePath)
                            case targetResult of
                                Left _ -> pure (Left "POLICY_ERROR")
                                Right target -> do
                                    let combined = if isAbsolute target then target else takeDirectory path </> target
                                    resolveSteps (steps + 1) combined
                        else do
                            let parent = takeDirectory path
                            if parent == path
                                then pure (Right path)
                                else do
                                    parentResult <- resolveSteps (steps + 1) parent
                                    pure $ case parentResult of
                                        Left code -> Left code
                                        Right resolvedParent ->
                                            case takeFileName path of
                                                ".." -> Right (takeDirectory resolvedParent)
                                                "." -> Right resolvedParent
                                                "" -> Right resolvedParent
                                                name -> Right (resolvedParent </> name)

isPrefixOf :: String -> String -> Bool
isPrefixOf prefix value = take (length prefix) value == prefix

data ContextBudget = ContextBudget { budgetMaxTokens :: Int, budgetKeepRecent :: Int } deriving (Eq, Show)
data ContextMessage = ContextMessage
    { messageRole :: String
    , messageContent :: String
    , messageBlocks :: [String]
    , messageCalls :: [(String, Json)]
    , messageToolId :: Maybe String
    } deriving (Eq, Show)

estimateTokens :: [ContextMessage] -> Int
estimateTokens = sum . map messageTokens
  where
    messageTokens message = 4
        + length (messageContent message) `div` 4
        + length (fromMaybe "" (messageToolId message)) `div` 4
        + sum [4 + length block `div` 4 | block <- messageBlocks message]
        + sum [4 + length name `div` 4 + length (render arguments) `div` 4 | (name, arguments) <- messageCalls message]
    render value = either (const "") id (encodeJson value)

compactContext :: ContextBudget -> [ContextMessage] -> ([ContextMessage], Bool)
compactContext budget messages
    | budgetMaxTokens budget <= 0 || estimateTokens messages <= budgetMaxTokens budget = (messages, True)
    | otherwise =
        let (system, rest) = partitionSystem messages
            system' = filter (not . isCompaction . messageContent) system
        in case fitSystem system' (budgetMaxTokens budget) of
            Nothing -> ([], False)
            Just fitted ->
                let keep = if budgetKeepRecent budget > 0 then budgetKeepRecent budget else 4
                    start = alignStart rest (max (length rest - keep) 0)
                    marker = ContextMessage "system" ("[context compacted: " ++ show start ++ " older messages omitted]") [] [] Nothing
                    kept = drop start rest
                    output = fitted ++ (if start > 0 then [marker] else []) ++ kept
                in shrink output kept fitted marker start (budgetMaxTokens budget)
  where
    isCompaction value = take 19 value == "[context compacted:"

partitionSystem :: [ContextMessage] -> ([ContextMessage], [ContextMessage])
partitionSystem messages = (filter isSystem messages, filter (not . isSystem) messages)
  where isSystem message = messageRole message == "system"

fitSystem :: [ContextMessage] -> Int -> Maybe [ContextMessage]
fitSystem [] _ = Just []
fitSystem system maxTokens
    | estimateTokens system <= maxTokens = Just system
    | otherwise =
        case system of
            (first:rest) ->
                let trimmed = first { messageContent = truncateToTokens (messageContent first) (maxTokens - 4) }
                    candidate = trimmed : rest
                in if estimateTokens candidate <= maxTokens then Just candidate else Nothing

truncateToTokens :: String -> Int -> String
truncateToTokens text tokens
    | tokens <= 0 = ""
    | length text <= limit = text
    | limit <= 16 = take limit text
    | otherwise = take (limit - 16) text ++ "\n[truncated]"
  where limit = tokens * 4

alignStart :: [ContextMessage] -> Int -> Int
alignStart _ 0 = 0
alignStart rest start
    | messageRole (rest !! start) == "tool" = alignStart rest (start - 1)
    | otherwise = start

shrink :: [ContextMessage] -> [ContextMessage] -> [ContextMessage] -> ContextMessage -> Int -> Int -> ([ContextMessage], Bool)
shrink output kept system marker start maxTokens
    | estimateTokens output > maxTokens && length kept > 1 =
        if messageRole (kept !! 1) == "tool"
            then (output, False)
            else
                let kept' = drop 1 kept
                    output' = system ++ (if start > 0 then [marker] else []) ++ kept'
                in shrink output' kept' system marker start maxTokens
    | otherwise = (output, estimateTokens output <= maxTokens)

messageWire :: ContextMessage -> Json
messageWire message =
    let base = [("role", JString (messageRole message))]
        content = if not (null (messageContent message)) || null (messageBlocks message) && null (messageCalls message) && messageToolId message == Nothing
            then [("content", JString (messageContent message))]
            else []
        blocks = if null (messageBlocks message) then [] else [("contentBlocks", JArray [JObject [("type", JString "text"), ("text", JString block)] | block <- messageBlocks message])]
        calls = if null (messageCalls message) then [] else [("toolCalls", JArray [JObject [("id", JString ""), ("name", JString name), ("arguments", arguments)] | (name, arguments) <- messageCalls message])]
        toolId = maybe [] (\value -> [("toolId", JString value)]) (messageToolId message)
    in JObject (base ++ content ++ blocks ++ calls ++ toolId)
