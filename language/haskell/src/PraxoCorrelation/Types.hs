module PraxoCorrelation.Types
  ( CorrelationError(..)
  , errorCode
  , specVersion
  , profileName
  , propagationVersion
  , propagationKind
  , mcpMetaKey
  , invalidCode
  , conflictCode
  , invalid
  , conflict
  , lookupField
  , hasField
  , stringField
  , isObject
  , objectFields
  , setField
  , putField
  , removeField
  , jsonTruthy
  , canonicalJson
  , utf8Length
  , byteLength
  , hasControl
  , validIdText
  , validIdJson
  , validSessionIdText
  , validateRef
  , projectRef
  , projectRefValue
  , validateLink
  , validateSnapshot
  , validateSnapshotUntrusted
  , validateSnapshotInternal
  , refKey
  , linkKey
  , causalEdges
  , refTypes
  , effectCertainties
  , worldStateKinds
  , worldBasisStatuses
  , realBasisAllowedKinds
  ) where

import Data.Char (isSpace, ord)
import Data.List (intercalate)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Ratio (denominator, numerator)
import Numeric (showHex)

import Praxo.Json (Json(..))

data CorrelationError = CorrelationError
  { correlationErrorCode :: String
  , correlationErrorMessage :: String
  } deriving (Eq, Show)

errorCode :: CorrelationError -> String
errorCode = correlationErrorCode

specVersion, profileName, propagationVersion, propagationKind, mcpMetaKey :: String
specVersion = "0.5.0"
profileName = "execution-correlation"
propagationVersion = "0.5.0"
propagationKind = "praxo/correlation"
mcpMetaKey = "praxo.correlation/0.5.0"

invalidCode, conflictCode :: String
invalidCode = "AGENT_CORRELATION_INVALID"
conflictCode = "AGENT_CORRELATION_CONFLICT"

invalid :: String -> Either CorrelationError a
invalid detail = Left (CorrelationError invalidCode detail)

conflict :: String -> Either CorrelationError a
conflict detail = Left (CorrelationError conflictCode detail)

refTypes :: [String]
refTypes =
  [ "scope", "correlation", "session", "process", "checkpoint", "run", "event"
  , "namespace", "registryAgent", "principal", "instance", "policyEvaluation"
  , "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt"
  , "operation", "twin", "assertion", "snapshot", "sandbox", "external"
  ]

causalEdges :: Map.Map String [String]
causalEdges = Map.fromList
  [ ("triggered-by", ["event", "operation", "process"])
  , ("retry-of", ["run", "operation"])
  , ("resume-of", ["run", "checkpoint"])
  , ("compensates", ["effect", "operation"])
  , ("authorized-by", ["policyDecision"])
  , ("approved-by", ["approval"])
  , ("human-decided-by", ["humanDecision"])
  , ("evaluated-by", ["policyEvaluation"])
  , ("observes", ["effect", "receipt", "assertion"])
  , ("links-run", ["run"])
  ]

effectCertainties, worldStateKinds, worldBasisStatuses, realBasisAllowedKinds :: [String]
effectCertainties = ["not-started", "proven-no-effect", "committed", "unknown"]
worldStateKinds = ["observed", "reported", "derived", "inferred", "predicted", "simulated"]
worldBasisStatuses = ["ready", "stale", "unknown", "conflicted"]
realBasisAllowedKinds = ["observed", "reported", "derived"]

lookupField :: String -> Json -> Maybe Json
lookupField key (JObject fields) = go (reverse fields)
  where
    go [] = Nothing
    go ((name, value):rest)
      | name == key = Just value
      | otherwise = go rest
lookupField _ _ = Nothing

hasField :: String -> Json -> Bool
hasField key value = case lookupField key value of
  Just _ -> True
  Nothing -> False

stringField :: String -> Json -> Maybe String
stringField key value = case lookupField key value of
  Just (JString text) -> Just text
  _ -> Nothing

isObject :: Json -> Bool
isObject (JObject _) = True
isObject _ = False

objectFields :: Json -> [(String, Json)]
objectFields (JObject fields) = fields
objectFields _ = []

setField :: String -> Json -> [(String, Json)] -> [(String, Json)]
setField key value fields =
  let replaced = map (\(name, item) -> if name == key then (key, value) else (name, item)) fields
  in if any ((== key) . fst) fields then replaced else fields ++ [(key, value)]

putField :: String -> Json -> Json -> Json
putField key value (JObject fields) = JObject (setField key value fields)
putField _ value _ = value

removeField :: String -> [(String, Json)] -> [(String, Json)]
removeField key = filter ((/= key) . fst)

jsonTruthy :: Json -> Bool
jsonTruthy JNull = False
jsonTruthy (JBool value) = value
jsonTruthy (JString value) = not (null value)
jsonTruthy (JNumber value) = value /= 0
jsonTruthy (JArray items) = not (null items)
jsonTruthy (JObject fields) = not (null fields)

escapeJsonChar :: Char -> String
escapeJsonChar '"' = "\\\""
escapeJsonChar '\\' = "\\\\"
escapeJsonChar '\b' = "\\b"
escapeJsonChar '\f' = "\\f"
escapeJsonChar '\n' = "\\n"
escapeJsonChar '\r' = "\\r"
escapeJsonChar '\t' = "\\t"
escapeJsonChar character
  | ord character < 32 =
      let digits = showHex (ord character) ""
      in "\\u" ++ replicate (4 - length digits) '0' ++ digits
  | otherwise = [character]

quoteJson :: String -> String
quoteJson text = "\"" ++ concatMap escapeJsonChar text ++ "\""

canonicalJson :: Json -> String
canonicalJson JNull = "null"
canonicalJson (JBool True) = "true"
canonicalJson (JBool False) = "false"
canonicalJson (JString text) = quoteJson text
canonicalJson (JNumber number)
  | denominator number == 1 = show (numerator number)
  | otherwise = show (fromRational number :: Double)
canonicalJson (JArray items) = "[" ++ intercalate "," (map canonicalJson items) ++ "]"
canonicalJson (JObject fields) =
  let ordered = Map.toAscList (Map.fromList fields)
  in "{" ++ intercalate ","
      [ quoteJson key ++ ":" ++ canonicalJson value | (key, value) <- ordered ] ++ "}"

utf8Length :: String -> Int
utf8Length = length . encodeUTF8

encodeUTF8 :: String -> [Int]
encodeUTF8 = concatMap encodeChar
  where
    encodeChar character
      | code < 0x80 = [code]
      | code < 0x800 = [0xc0 + code `div` 64, 0x80 + code `mod` 64]
      | code < 0x10000 =
          [ 0xe0 + code `div` 4096
          , 0x80 + (code `div` 64) `mod` 64
          , 0x80 + code `mod` 64
          ]
      | otherwise =
          [ 0xf0 + code `div` 262144
          , 0x80 + (code `div` 4096) `mod` 64
          , 0x80 + (code `div` 64) `mod` 64
          , 0x80 + code `mod` 64
          ]
      where code = ord character

byteLength :: Json -> Int
byteLength (JString text) = utf8Length text
byteLength value = utf8Length (canonicalJson value)

hasControl :: String -> Bool
hasControl = any (\character -> let code = ord character in code < 32 || code == 127)

trimSpace :: String -> String
trimSpace = reverse . dropWhile isSpace . reverse . dropWhile isSpace

isLowerAscii :: Char -> Bool
isLowerAscii character = character >= 'a' && character <= 'z'

isUpperAscii :: Char -> Bool
isUpperAscii character = character >= 'A' && character <= 'Z'

isDigitAscii :: Char -> Bool
isDigitAscii character = character >= '0' && character <= '9'

isAlphaNumAscii :: Char -> Bool
isAlphaNumAscii character =
  isLowerAscii character || isUpperAscii character || isDigitAscii character

validIdText :: String -> Either CorrelationError String
validIdText value
  | null value || value /= trimSpace value = invalid "id must be a non-empty trimmed string"
  | length value > 128 || hasControl value = invalid "id exceeds length or contains control characters"
  | not (all (\character -> isAlphaNumAscii character || character `elem` "._:-") value) =
      invalid "id format rejected"
  | otherwise = Right value

validIdJson :: Json -> Either CorrelationError String
validIdJson (JString text) = validIdText text
validIdJson _ = invalid "id must be a non-empty trimmed string"

validSessionIdText :: String -> Either CorrelationError String
validSessionIdText value
  | null value || length value > 128 || value /= trimSpace value || hasControl value =
      invalid "sessionId invalid"
  | otherwise = Right value

validSource :: String -> Bool
validSource value = case value of
  [] -> False
  (first:rest) ->
    length value <= 64 &&
    (isLowerAscii first || isDigitAscii first) &&
    all (\c -> isLowerAscii c || isDigitAscii c || c `elem` "._-") rest

validRefType :: String -> Bool
validRefType value = case value of
  [] -> False
  (first:rest) ->
    length value <= 64 &&
    isLowerAscii first &&
    all isAlphaNumAscii rest

validateRef :: Json -> Maybe [String] -> Bool -> Either CorrelationError Json
validateRef value expectedTypes untrusted = case value of
  JObject fields -> do
    let allowed = Set.fromList ["source", "type", "id", "version", "verified"]
        present = Set.fromList (map fst fields)
    if not (Set.isSubsetOf present allowed)
      then invalid "ref contains unknown fields"
      else pure ()
    source <- case lookupField "source" value of
      Just (JString text) | validSource text -> Right text
      _ -> invalid "ref source invalid"
    refType <- case lookupField "type" value of
      Just (JString text) | validRefType text && text `elem` refTypes -> Right text
      _ -> invalid "ref type not in frozen enum"
    case expectedTypes of
      Just allowedTypes | refType `notElem` allowedTypes ->
        invalid "ref type not allowed for this field or edge"
      _ -> pure ()
    identifier <- case lookupField "id" value of
      Just (JString text)
        | not (null text) && text == trimSpace text &&
          length text <= 256 && not (hasControl text) -> Right text
      _ -> invalid "ref id invalid"
    versionFields <- case lookupField "version" value of
      Nothing -> Right []
      Just (JString text)
        | not (null text) && length text <= 64 && not (hasControl text) ->
            Right [("version", JString text)]
      _ -> invalid "ref version invalid"
    verified <- case lookupField "verified" value of
      Nothing -> Right False
      Just (JBool flag) -> Right flag
      _ -> invalid "ref verified must be a boolean"
    let effective = if untrusted then False else verified
    Right (JObject ([("source", JString source), ("type", JString refType),
                     ("id", JString identifier)] ++ versionFields ++
                    [("verified", JBool effective)]))
  _ -> invalid "ref must be an object"

projectRefValue :: Json -> Json
projectRefValue value =
  let fields = case lookupField "version" value of
        Just version -> [("source", pick "source"), ("type", pick "type"),
                         ("id", pick "id"), ("version", version)]
        Nothing -> [("source", pick "source"), ("type", pick "type"),
                    ("id", pick "id")]
  in JObject fields
  where
    pick key = case lookupField key value of
      Just item -> item
      Nothing -> JNull

projectRef :: Json -> Either CorrelationError Json
projectRef value = do
  validated <- validateRef value Nothing False
  Right (projectRefValue validated)

validateLink :: Json -> Bool -> Either CorrelationError Json
validateLink value untrusted = case value of
  JObject fields -> do
    let names = Set.fromList (map fst fields)
    if length fields /= 2 || names /= Set.fromList ["type", "target"]
      then invalid "causal link must have exactly type and target"
      else pure ()
    linkType <- case lookupField "type" value of
      Just (JString text) -> Right text
      _ -> invalid "causal edge type not in frozen enum"
    allowed <- case Map.lookup linkType causalEdges of
      Just types -> Right types
      Nothing -> invalid "causal edge type not in frozen enum"
    target <- case lookupField "target" value of
      Just raw -> validateRef raw (Just allowed) untrusted
      Nothing -> invalid "causal link must have exactly type and target"
    Right (JObject [("type", JString linkType), ("target", target)])
  _ -> invalid "causal link must have exactly type and target"

snapshotFields :: Set.Set String
snapshotFields = Set.fromList
  [ "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"
  , "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"
  , "domainRefs", "causalLinks"
  ]

snapshotStringFields :: [String]
snapshotStringFields =
  ["runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"]

snapshotRefFields :: [(String, [String])]
snapshotRefFields =
  [ ("scopeRef", ["scope"])
  , ("correlationRef", ["correlation"])
  , ("sessionRef", ["session"])
  , ("processRef", ["process"])
  , ("checkpointRef", ["checkpoint"])
  ]

refKey :: Json -> (String, String, String, Maybe String)
refKey value =
  ( pickString "source", pickString "type", pickString "id"
  , case lookupField "version" value of
      Just (JString text) -> Just text
      _ -> Nothing
  )
  where
    pickString key = case lookupField key value of
      Just (JString text) -> text
      _ -> ""

linkKey :: Json -> (String, (String, String, String, Maybe String))
linkKey value =
  ( pickType, refKey target )
  where
    pickType = case lookupField "type" value of
      Just (JString text) -> text
      _ -> ""
    target = case lookupField "target" value of
      Just item -> item
      Nothing -> JObject []

validateSnapshotInternal :: Bool -> Json -> Either CorrelationError Json
validateSnapshotInternal untrusted value = case value of
  JObject fields -> do
    let present = Set.fromList (map fst fields)
    if not (Set.isSubsetOf present snapshotFields)
      then invalid "snapshot contains unknown fields"
      else pure ()
    stringResults <- fmap concat $ mapM (validateStringField value) snapshotStringFields
    let withStrings = foldl (\acc (key, item) -> setField key item acc) [] stringResults
        runValue = stringField "runId" (JObject withStrings)
        parentValue = stringField "parentRunId" (JObject withStrings)
    case (runValue, parentValue) of
      (Just runId, Just parentId) | runId == parentId ->
        invalid "run cannot be its own parent"
      _ -> pure ()
    refResults <- fmap concat $ mapM (validateRefField untrusted value) snapshotRefFields
    let withRefs = foldl (\acc (key, item) -> setField key item acc) withStrings refResults
    withDomain <- case lookupField "domainRefs" value of
      Nothing -> Right withRefs
      Just raw -> do
        items <- case raw of
          JArray entries | length entries <= 32 -> Right entries
          _ -> invalid "domainRefs exceeds limit"
        validated <- mapM (\item -> validateRef item Nothing untrusted) items
        let deduped = dedupeRefs validated
        Right (if null deduped then withRefs else setField "domainRefs" (JArray deduped) withRefs)
    withLinks <- case lookupField "causalLinks" value of
      Nothing -> Right withDomain
      Just raw -> do
        items <- case raw of
          JArray entries | length entries <= 16 -> Right entries
          _ -> invalid "causalLinks exceeds limit"
        validated <- mapM (\item -> validateLink item untrusted) items
        let deduped = dedupeLinks validated
        Right (if null deduped then withDomain else setField "causalLinks" (JArray deduped) withDomain)
    if byteLength (JObject withLinks) > 4096
      then invalid "snapshot exceeds byte budget"
      else Right (JObject withLinks)
  _ -> invalid "snapshot must be an object"

validateStringField :: Json -> String -> Either CorrelationError [(String, Json)]
validateStringField snapshot key = case lookupField key snapshot of
  Nothing -> Right []
  Just item ->
    let validated = if key == "sessionId"
          then case item of
            JString text -> validSessionIdText text
            _ -> invalid "sessionId invalid"
          else validIdJson item
    in fmap (\text -> [(key, JString text)]) validated

validateRefField :: Bool -> Json -> (String, [String])
                 -> Either CorrelationError [(String, Json)]
validateRefField untrusted snapshot (key, allowedTypes) =
  case lookupField key snapshot of
    Nothing -> Right []
    Just JNull -> invalid (key ++ " must be omitted when absent, not null")
    Just raw -> do
      validated <- validateRef raw (Just allowedTypes) untrusted
      Right [(key, validated)]

dedupeRefs :: [Json] -> [Json]
dedupeRefs = go Set.empty
  where
    go _ [] = []
    go seen (item:rest) =
      let key = refKey item
      in if Set.member key seen
          then go seen rest
          else item : go (Set.insert key seen) rest

dedupeLinks :: [Json] -> [Json]
dedupeLinks = go Set.empty
  where
    go _ [] = []
    go seen (item:rest) =
      let key = linkKey item
      in if Set.member key seen
          then go seen rest
          else item : go (Set.insert key seen) rest

validateSnapshot :: Json -> Either CorrelationError Json
validateSnapshot = validateSnapshotInternal False

validateSnapshotUntrusted :: Json -> Either CorrelationError Json
validateSnapshotUntrusted = validateSnapshotInternal True
