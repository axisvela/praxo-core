module PraxoCorrelation.Propagation
  ( validateTraceparent
  , formatTraceparent
  , validateTracestate
  , encodeObservation
  , decodeObservation
  , encodeEnvelope
  , decodeEnvelope
  , encodeWorker
  , decodeWorker
  , encodeMcpMeta
  , decodeMcpMeta
  , adoptContext
  , adoptWorkerContext
  , adoptMcpContext
  ) where

import Data.Char (isSpace, ord, toLower)
import Data.List (foldl', intercalate)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set

import Praxo.Json (Json(..), parseJson)
import PraxoCorrelation.Types

isLowerHex :: Char -> Bool
isLowerHex c =
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

hexValue :: Char -> Int
hexValue c
  | c >= '0' && c <= '9' = ord c - ord '0'
  | otherwise = ord c - ord 'a' + 10

isZeroHex :: String -> Bool
isZeroHex text = not (null text) && all (== '0') text

splitOn :: Char -> String -> [String]
splitOn delimiter = go
  where
    go input = case break (== delimiter) input of
      (part, []) -> [part]
      (part, _:rest) -> part : go rest

trimText :: String -> String
trimText = reverse . dropWhile isSpace . reverse . dropWhile isSpace

parseTraceparentText :: String -> Either CorrelationError (String, String, String, Bool)
parseTraceparentText text
  | length text > 55 =
      invalid "traceparent must be a string of at most 55 characters"
  | otherwise = case splitOn '-' text of
      [version, traceId, spanId, flags]
        | version == "00"
          && length traceId == 32 && all isLowerHex traceId
          && length spanId == 16 && all isLowerHex spanId
          && length flags == 2 && all isLowerHex flags ->
              if isZeroHex traceId
                then invalid "traceparent trace-id must not be all zero"
                else if isZeroHex spanId
                  then invalid "traceparent parent-id must not be all zero"
                  else
                    let flagsValue = hexValue (flags !! 0) * 16 + hexValue (flags !! 1)
                    in Right (traceId, spanId, flags, odd flagsValue)
      _ -> invalid "traceparent must be strict lowercase version 00"

validateTraceparent :: Json -> Either CorrelationError Json
validateTraceparent value = case value of
  JString text -> do
    (traceId, spanId, flags, sampled) <- parseTraceparentText text
    Right (JObject
      [ ("version", JString "00")
      , ("traceId", JString traceId)
      , ("spanId", JString spanId)
      , ("flags", JString flags)
      , ("sampled", JBool sampled)
      ])
  _ -> invalid "traceparent must be a string of at most 55 characters"

formatTraceparentText :: Json -> Json -> Json -> Either CorrelationError String
formatTraceparentText traceIdValue spanIdValue flagsValue = do
  traceId <- case traceIdValue of
    JString text | length text == 32 && all isLowerHex text && not (isZeroHex text) ->
      Right text
    _ -> invalid "trace-id must be 32 lowercase hex characters"
  spanId <- case spanIdValue of
    JString text | length text == 16 && all isLowerHex text && not (isZeroHex text) ->
      Right text
    _ -> invalid "span-id must be 16 lowercase hex characters"
  flags <- case flagsValue of
    JString text | length text == 2 && all isLowerHex text -> Right text
    _ -> invalid "trace flags must be 2 lowercase hex characters"
  let formatted = "00-" ++ traceId ++ "-" ++ spanId ++ "-" ++ flags
  _ <- parseTraceparentText formatted
  Right formatted

formatTraceparent :: Json -> Json -> Json -> Either CorrelationError Json
formatTraceparent traceId spanId flags =
  fmap JString (formatTraceparentText traceId spanId flags)

validTraceStateKey :: String -> Bool
validTraceStateKey key = validLegacy key || validTenant key
  where
    validLegacy text = case text of
      [] -> False
      (first:rest) ->
        length text <= 256 && isLowerChar first &&
        all (\c -> isLowerChar c || isDigitChar c || c `elem` "*/_:-") rest
    validTenant text = case break (=='@') text of
      (prefix, '@':suffix) -> validTenantPrefix prefix && validSystem suffix
      _ -> False
    validTenantPrefix prefix = case prefix of
      [] -> False
      (first:rest) ->
        (isLowerChar first || isDigitChar first) &&
        all (\c -> isLowerChar c || isDigitChar c || c `elem` "_-") rest
    validSystem system = case system of
      [] -> False
      (first:rest) ->
        isLowerChar first && length rest <= 255 &&
        all (\c -> isLowerChar c || isDigitChar c || c `elem` "_*-") rest
    isLowerChar c = c >= 'a' && c <= 'z'
    isDigitChar c = c >= '0' && c <= '9'

validTraceStateValue :: String -> Bool
validTraceStateValue value =
  not (null value)
  && head value /= ' '
  && last value /= ' '
  && all (\c -> ord c >= 0x20 && ord c <= 0x7e && c /= ',' && c /= '=') value

validateTracestate :: Json -> Either CorrelationError Json
validateTracestate value = case value of
  JNull -> Right (JArray [])
  JString text -> do
    if hasControl text then invalid "tracestate contains control characters" else pure ()
    if utf8Length text > 512 then invalid "tracestate exceeds byte limit" else pure ()
    if all isSpace text then invalid "tracestate must not be empty when present" else pure ()
    let members = splitOn ',' text
    if length members > 32 then invalid "tracestate exceeds member limit" else pure ()
    parsed <- foldMembers Set.empty [] members
    Right (JArray (reverse parsed))
  _ -> invalid "tracestate must be a string"
  where
    foldMembers _ acc [] = Right acc
    foldMembers seen acc (member:rest) = do
      let item = trimText member
      (key, val) <- case break (=='=') item of
        (keyPart, '=':valPart) -> Right (keyPart, valPart)
        _ -> invalid "tracestate member missing '='"
      if not (validTraceStateKey key) then invalid "tracestate key invalid" else pure ()
      if Set.member key seen then invalid "duplicate tracestate key" else pure ()
      if not (validTraceStateValue val) then invalid "tracestate value invalid" else pure ()
      let entry = JObject [("key", JString key), ("value", JString val)]
      foldMembers (Set.insert key seen) (entry:acc) rest

formatTracestateJson :: [Json] -> String
formatTracestateJson items = intercalate "," (map render items)
  where
    render item =
      let key = maybe "" id (stringField "key" item)
          val = maybe "" id (stringField "value" item)
      in key ++ "=" ++ val

encodeObservation :: Json -> Json -> Json -> Json -> Json
                  -> Either CorrelationError Json
encodeObservation traceIdValue spanIdValue flagsValue traceStateValue traceparentValue = do
  (traceId, spanId, flags) <- if traceparentValue /= JNull
    then do
      parsed <- validateTraceparent traceparentValue
      if traceIdValue /= JNull || spanIdValue /= JNull
        then invalid "provide traceparent or trace_id/span_id, not both"
        else pure ()
      Right
        ( maybe JNull JString (stringField "traceId" parsed)
        , maybe JNull JString (stringField "spanId" parsed)
        , maybe JNull JString (stringField "flags" parsed)
        )
    else Right (traceIdValue, spanIdValue, flagsValue)
  traceparentText <- formatTraceparentText traceId spanId flags
  let base = [("traceparent", JString traceparentText)]
  if traceStateValue == JNull
    then Right (JObject base)
    else do
      parsedState <- validateTracestate traceStateValue
      case parsedState of
        JArray items | not (null items) ->
          Right (JObject (base ++ [("tracestate", JString (formatTracestateJson items))]))
        _ -> Right (JObject base)

decodeObservation :: Json -> Either CorrelationError Json
decodeObservation headers = case headers of
  JObject fields -> do
    lowered <- foldl' step (Right Map.empty) fields
    rawTraceparent <- case Map.lookup "traceparent" lowered of
      Just text -> Right text
      Nothing -> invalid "traceparent header is required"
    parsed <- validateTraceparent (JString rawTraceparent)
    parsedState <- case Map.lookup "tracestate" lowered of
      Nothing -> Right (JArray [])
      Just raw -> validateTracestate (JString raw)
    let traceId = maybe JNull JString (stringField "traceId" parsed)
        spanId = maybe JNull JString (stringField "spanId" parsed)
        flags = maybe JNull JString (stringField "flags" parsed)
        sampled = case lookupField "sampled" parsed of
          Just flag -> flag
          Nothing -> JBool False
        stateValue = case parsedState of
          JArray items | not (null items) ->
            JString (formatTracestateJson items)
          _ -> JNull
    Right (JObject
      [ ("traceId", traceId), ("spanId", spanId), ("flags", flags)
      , ("sampled", sampled), ("tracestate", stateValue)
      ])
  _ -> invalid "headers must be an object"
  where
    step (Left problem) _ = Left problem
    step (Right acc) (key, value) = case value of
      JString text
        | hasControl text -> invalid "header value contains control characters"
        | otherwise -> Right (Map.insert (map toLower key) text acc)
      _ -> invalid "header names and values must be strings"

encodeEnvelope :: Json -> Either CorrelationError Json
encodeEnvelope snapshot = do
  validated <- validateSnapshot snapshot
  runId <- case lookupField "runId" validated of
    Just value@(JString _) -> Right value
    _ -> invalid "propagated snapshot requires runId and rootRunId"
  rootRunId <- case lookupField "rootRunId" validated of
    Just value@(JString _) -> Right value
    _ -> invalid "propagated snapshot requires runId and rootRunId"
  let base =
        [ ("kind", JString propagationKind)
        , ("version", JString propagationVersion)
        , ("runId", runId)
        , ("rootRunId", rootRunId)
        ]
      withSession = case lookupField "sessionId" validated of
        Just item -> setField "sessionId" item base
        Nothing -> base
      withRefs = foldl' (\acc key -> case lookupField key validated of
          Just item -> setField key (projectRefValue item) acc
          Nothing -> acc) withSession
        ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
  withDomain <- case lookupField "domainRefs" validated of
    Nothing -> Right withRefs
    Just (JArray items) ->
      if length items > 8
        then invalid "domainRefs exceeds propagation limit"
        else Right (setField "domainRefs" (JArray (map projectRefValue items)) withRefs)
    _ -> invalid "domainRefs exceeds propagation limit"
  withLinks <- case lookupField "causalLinks" validated of
    Nothing -> Right withDomain
    Just (JArray links) ->
      if length links > 8
        then invalid "causalLinks exceeds propagation limit"
        else
          let projected = map (\link ->
                let linkType = maybe JNull id (lookupField "type" link)
                    target = maybe (JObject []) projectRefValue (lookupField "target" link)
                in JObject [("type", linkType), ("target", target)]) links
          in Right (setField "causalLinks" (JArray projected) withDomain)
    _ -> invalid "causalLinks exceeds propagation limit"
  if byteLength (JObject withLinks) > 4096
    then invalid "envelope exceeds byte budget"
    else Right (JObject withLinks)

clearRefVerified :: Json -> Json
clearRefVerified value = case value of
  JObject fields -> JObject (setField "verified" (JBool False) fields)
  _ -> value

clearLinkVerified :: Json -> Json
clearLinkVerified link = case lookupField "target" link of
  Just target -> putField "target" (clearRefVerified target) link
  Nothing -> link

decodeEnvelope :: Json -> Either CorrelationError Json
decodeEnvelope value = case value of
  JObject fields -> do
    let allowed = Set.fromList
          [ "kind", "version", "runId", "rootRunId", "sessionId"
          , "correlationRef", "sessionRef", "processRef", "checkpointRef"
          , "domainRefs", "causalLinks"
          ]
    if not (Set.fromList (map fst fields) `Set.isSubsetOf` allowed)
      then invalid "envelope contains unknown fields"
      else pure ()
    case (lookupField "kind" value, lookupField "version" value) of
      (Just (JString kind), Just (JString version))
        | kind == propagationKind && version == propagationVersion -> pure ()
      _ -> invalid "envelope kind or version mismatch"
    if byteLength value > 4096 then invalid "envelope exceeds byte budget" else pure ()
    let stringFields = [ (key, item)
                       | key <- ["runId", "rootRunId", "sessionId"]
                       , Just item <- [lookupField key value] ]
        refFields = [ (key, item)
                    | key <- ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
                    , Just item <- [lookupField key value] ]
    if not (hasField "runId" (JObject stringFields) && hasField "rootRunId" (JObject stringFields))
      then invalid "envelope requires runId and rootRunId"
      else pure ()
    domainFields <- case lookupField "domainRefs" value of
      Nothing -> Right []
      Just (JArray items) | length items <= 8 -> Right [("domainRefs", JArray items)]
      _ -> invalid "envelope domainRefs exceeds propagation limit"
    linkFields <- case lookupField "causalLinks" value of
      Nothing -> Right []
      Just (JArray items) | length items <= 8 -> Right [("causalLinks", JArray items)]
      _ -> invalid "envelope causalLinks exceeds propagation limit"
    let snapshotFields = stringFields ++ refFields ++ domainFields ++ linkFields
    validated <- validateSnapshotInternal True (JObject snapshotFields)
    let fieldsUpdated = map (\(key, item) ->
          if key `elem` ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
            then (key, clearRefVerified item)
            else if key == "domainRefs"
              then (key, case item of
                JArray refs -> JArray (map clearRefVerified refs)
                _ -> item)
              else if key == "causalLinks"
                then (key, case item of
                  JArray links -> JArray (map clearLinkVerified links)
                  _ -> item)
                else (key, item)) (objectFields validated)
    Right (JObject fieldsUpdated)
  _ -> invalid "envelope must be an object"

encodeWorker :: Json -> Either CorrelationError String
encodeWorker snapshot = do
  envelope <- encodeEnvelope snapshot
  let encoded = canonicalJson envelope
  if utf8Length encoded > 4096
    then invalid "worker envelope exceeds byte budget"
    else Right encoded

decodeWorker :: Json -> Either CorrelationError Json
decodeWorker payload = case payload of
  JString text -> do
    if utf8Length text > 4096
      then invalid "worker envelope exceeds byte budget"
      else pure ()
    case parseJson text of
      Left _ -> invalid "worker payload is not valid JSON"
      Right dataValue -> decodeEnvelope dataValue
  _ -> invalid "worker payload must be a JSON string"

encodeMcpMeta :: Json -> Either CorrelationError Json
encodeMcpMeta snapshot = do
  envelope <- encodeEnvelope snapshot
  Right (JObject [(mcpMetaKey, envelope)])

decodeMcpMeta :: Json -> Either CorrelationError Json
decodeMcpMeta meta = case meta of
  JObject _ -> case lookupField mcpMetaKey meta of
    Just entry -> decodeEnvelope entry
    Nothing -> invalid "MCP _meta missing correlation entry"
  _ -> invalid "MCP _meta must be an object"

adoptContext :: Json -> Json -> Json -> Json -> Either CorrelationError Json
adoptContext incoming localRunValue sessionValue hostScopeValue = do
  validatedIncoming <- validateSnapshotUntrusted incoming
  incomingRunId <- requireRunId validatedIncoming
  localRunId <- validIdJson localRunValue
  if localRunId == incomingRunId
    then invalid "adopted runId must differ from propagated runId"
    else pure ()
  let base = [ ("runId", JString localRunId), ("rootRunId", JString localRunId) ]
      withSession =
        if sessionValue /= JNull
          then setField "sessionId" sessionValue base
          else case lookupField "sessionId" validatedIncoming of
            Just item -> setField "sessionId" item base
            Nothing -> base
      withRefs = foldl' (\acc key -> case lookupField key validatedIncoming of
          Just item ->
            let projected = clearRefVerified (projectRefValue item)
            in setField key projected acc
          Nothing -> acc) withSession
        ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
  withScope <- if hostScopeValue == JNull
    then Right withRefs
    else do
      scope <- validateRef hostScopeValue (Just ["scope"]) False
      Right (setField "scopeRef" scope withRefs)
  withDomain <- case lookupField "domainRefs" validatedIncoming of
    Nothing -> Right withScope
    Just (JArray refs) ->
      let projected = map (\item -> clearRefVerified (projectRefValue item)) (take 8 refs)
      in Right (setField "domainRefs" (JArray projected) withScope)
    _ -> invalid "domainRefs exceeds limit"
  let incomingLinks = case lookupField "causalLinks" validatedIncoming of
        Just (JArray links) -> links
        _ -> []
      preserved = map (\link ->
        let linkType = maybe JNull id (lookupField "type" link)
            target = maybe (JObject []) (clearRefVerified . projectRefValue)
                       (lookupField "target" link)
        in JObject [("type", linkType), ("target", target)]) incomingLinks
      newLink = JObject
        [ ("type", JString "links-run")
        , ("target", JObject
            [ ("source", JString "praxo-core"), ("type", JString "run")
            , ("id", JString incomingRunId), ("verified", JBool False) ])
        ]
      appended = if any (\item -> linkKey item == linkKey newLink) preserved
        then preserved
        else preserved ++ [newLink]
      withLinks = if null appended
        then withDomain
        else setField "causalLinks" (JArray appended) withDomain
  if length appended > 16
    then invalid "adopted causalLinks exceed snapshot limit"
    else validateSnapshot (JObject withLinks)
  where
    requireRunId objectValue = case lookupField "runId" objectValue of
      Just (JString text) -> Right text
      _ -> invalid "propagated context has no runId"

adoptWorkerContext :: Json -> Json -> Json -> Json -> Either CorrelationError Json
adoptWorkerContext payload localRunId sessionValue hostScopeValue = do
  incoming <- decodeWorker payload
  adoptContext incoming localRunId sessionValue hostScopeValue

adoptMcpContext :: Json -> Json -> Json -> Json -> Either CorrelationError Json
adoptMcpContext meta localRunId sessionValue hostScopeValue = do
  incoming <- decodeMcpMeta meta
  adoptContext incoming localRunId sessionValue hostScopeValue
