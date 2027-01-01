module PraxoCorrelation.State
  ( startRun
  , startAction
  , startAttempt
  , authorizeRetry
  , resumeRun
  , addCausalLink
  , addDomainRef
  , resolveContext
  , project
  ) where

import Data.List (foldl')
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set

import Praxo.Json (Json(..))
import PraxoCorrelation.Types

hostRefFields :: [(String, [String])]
hostRefFields =
  [ ("scopeRef", ["scope"])
  , ("correlationRef", ["correlation"])
  , ("sessionRef", ["session"])
  , ("processRef", ["process"])
  ]

requireString :: Json -> String -> String -> Either CorrelationError String
requireString objectValue key message = case lookupField key objectValue of
  Just (JString text) -> Right text
  _ -> invalid message

startRun :: Maybe Json -> Json -> Json -> Json -> Either CorrelationError Json
startRun parent runIdValue sessionIdValue hostValue = do
  runId <- validIdJson runIdValue
  hostFields <- case hostValue of
    JNull -> Right []
    JObject fields -> Right fields
    _ -> invalid "host context must be an object"
  let hostMap = Map.fromList hostFields
      allowedHost = Set.fromList (map fst hostRefFields)
  if not (Set.fromList (map fst hostFields) `Set.isSubsetOf` allowedHost)
    then invalid "host context contains non-host keys"
    else pure ()
  hostValidated <- fmap concat $ mapM (\(key, allowed) ->
      case Map.lookup key hostMap of
        Nothing -> Right []
        Just raw -> do
          ref <- validateRef raw (Just allowed) False
          Right [(key, ref)]
    ) hostRefFields
  baseFields <- case parent of
    Nothing ->
      let fields = [("runId", JString runId), ("rootRunId", JString runId)]
      in if sessionIdValue == JNull
          then Right fields
          else Right (setField "sessionId" sessionIdValue fields)
    Just parentValue -> do
      parentValidated <- validateSnapshot parentValue
      parentRunId <- requireString parentValidated "runId" "parent run has no runId"
      if parentRunId == runId
        then invalid "spawn runId must differ from parent runId"
        else pure ()
      let root = case stringField "rootRunId" parentValidated of
            Just text | not (null text) -> text
            _ -> parentRunId
          fields = [("runId", JString runId), ("rootRunId", JString root),
                    ("parentRunId", JString parentRunId)]
          copiedRefs = [ (key, item)
                       | key <- ["scopeRef", "sessionRef", "correlationRef", "processRef"]
                       , Just item <- [lookupField key parentValidated] ]
          withRefs = foldl' (\acc (key, item) -> setField key item acc) fields copiedRefs
          inherited = if sessionIdValue == JNull
            then case lookupField "sessionId" parentValidated of
              Just item -> setField "sessionId" item withRefs
              Nothing -> withRefs
            else setField "sessionId" sessionIdValue withRefs
      Right inherited
  let withHost = foldl' (\acc (key, item) -> setField key item acc) baseFields hostValidated
  validateSnapshot (JObject withHost)

startAction :: Json -> Json -> Either CorrelationError Json
startAction snapshot actionValue = do
  validated <- validateSnapshot snapshot
  actionId <- validIdJson actionValue
  let fields = removeField "attemptId" (objectFields validated)
      updated = setField "actionId" (JString actionId) fields
  validateSnapshot (JObject updated)

startAttempt :: Json -> Json -> Either CorrelationError Json
startAttempt snapshot attemptValue = do
  validated <- validateSnapshot snapshot
  case stringField "actionId" validated of
    Nothing -> invalid "attempt requires actionId"
    Just _ -> pure ()
  attemptId <- validIdJson attemptValue
  case stringField "attemptId" validated of
    Just current | current == attemptId -> invalid "attemptId must be fresh per dispatch"
    _ -> pure ()
  let updated = setField "attemptId" (JString attemptId) (objectFields validated)
  validateSnapshot (JObject updated)

authorizeRetry :: Json -> Either CorrelationError Json
authorizeRetry value = case value of
  JObject _ -> do
    certainty <- case lookupField "effectCertainty" value of
      Just (JString text) | text `elem` effectCertainties -> Right text
      _ -> invalid "unknown effectCertainty"
    mapM_ checkBool ["idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent"]
    let flag key = case lookupField key value of
          Just (JBool True) -> True
          _ -> False
        idempotent = flag "idempotent"
        hasKey = flag "hasIdempotencyKey"
        reconciled = flag "reconciled"
        absent = flag "effectConfirmedAbsent"
    let (allowed, reason)
          | certainty == "committed" = (False, "committed-effect")
          | certainty `elem` ["not-started", "proven-no-effect"] = (True, "no-effect-evidence")
          | reconciled && absent = (True, "reconciled-absent")
          | idempotent && hasKey = (True, "idempotency-key")
          | otherwise = (False, "unknown-effect-no-idempotency")
    Right (JObject [("allowRetry", JBool allowed), ("reason", JString reason)])
  _ -> invalid "retry input must be an object"
  where
    checkBool key = case lookupField key value of
      Nothing -> Right ()
      Just (JBool _) -> Right ()
      _ -> invalid (key ++ " must be boolean")

resumeRun :: Json -> Json -> Maybe Json -> Json -> Maybe Json
          -> Either CorrelationError Json
resumeRun previous newRunValue checkpointRef relationValue hostScopeRef = do
  p <- validateSnapshot previous
  previousRunId <- requireString p "runId" "previous run has no runId"
  newRunId <- validIdJson newRunValue
  if newRunId == previousRunId
    then invalid "resume must mint a new runId"
    else pure ()
  relation <- case relationValue of
    JString text | text `elem` ["resume-of", "retry-of"] -> Right text
    _ -> invalid "resume relation must be resume-of or retry-of"
  let runTarget = JObject
        [ ("source", JString "praxo-core"), ("type", JString "run")
        , ("id", JString previousRunId), ("verified", JBool True) ]
      firstLink = JObject [("type", JString relation), ("target", runTarget)]
      baseFields =
        [ ("runId", JString newRunId)
        , ("rootRunId", JString newRunId)
        ]
      copied = [ (key, item)
               | key <- ["sessionId", "correlationRef", "processRef"]
               , Just item <- [lookupField key p] ]
  (checkpointFields, links) <- case checkpointRef of
    Nothing -> Right ([], [firstLink])
    Just raw -> do
      validated <- validateRef raw (Just ["checkpoint"]) False
      let link = JObject [("type", JString relation), ("target", validated)]
      Right ([("checkpointRef", validated)], [firstLink, link])
  scopeFields <- case hostScopeRef of
    Nothing -> Right []
    Just raw -> do
      validated <- validateRef raw (Just ["scope"]) False
      Right [("scopeRef", validated)]
  let fields = foldl' (\acc (key, item) -> setField key item acc)
        baseFields (copied ++ checkpointFields ++ scopeFields)
      withLinks = setField "causalLinks" (JArray links) fields
  validateSnapshot (JObject withLinks)

addCausalLink :: Json -> Json -> Bool -> Either CorrelationError Json
addCausalLink snapshot linkValue untrusted = do
  validated <- validateSnapshot snapshot
  item <- validateLink linkValue untrusted
  let links = case lookupField "causalLinks" validated of
        Just (JArray items) -> items
        _ -> []
  if any (\existing -> linkKey existing == linkKey item) links
    then validateSnapshot validated
    else do
      if length links >= 16 then invalid "causalLinks limit reached" else pure ()
      let updated = setField "causalLinks" (JArray (links ++ [item])) (objectFields validated)
      validateSnapshot (JObject updated)

refVerified :: Json -> Bool
refVerified value = case lookupField "verified" value of
  Just (JBool flag) -> flag
  _ -> False

setVerified :: Bool -> Json -> Json
setVerified flag value = case value of
  JObject fields -> JObject (setField "verified" (JBool flag) fields)
  _ -> value

addDomainRef :: Json -> Json -> Bool -> Either CorrelationError Json
addDomainRef snapshot refValue untrusted = do
  validated <- validateSnapshot snapshot
  item <- validateRef refValue Nothing untrusted
  let refs = case lookupField "domainRefs" validated of
        Just (JArray items) -> items
        _ -> []
      key = refKey item
      existingIndex = [index | (index, existing) <- zip [0..] refs, refKey existing == key]
  case existingIndex of
    (index:_) -> do
      let existing = refs !! index
          updatedItem = setVerified (refVerified existing && refVerified item) existing
          updatedRefs = take index refs ++ [updatedItem] ++ drop (index + 1) refs
          updated = setField "domainRefs" (JArray updatedRefs) (objectFields validated)
      validateSnapshot (JObject updated)
    [] -> do
      if length refs >= 32 then invalid "domainRefs limit reached" else pure ()
      let updated = setField "domainRefs" (JArray (refs ++ [item])) (objectFields validated)
      validateSnapshot (JObject updated)

mergeRefPair :: Json -> Json -> Json
mergeRefPair a b = case b of
  JObject _ -> setVerified (refVerified a && refVerified b) b
  _ -> b

resolveContext :: Maybe Json -> Maybe Json -> Bool -> Either CorrelationError Json
resolveContext explicit ambient untrustedExplicit = do
  if explicit == Nothing && ambient == Nothing
    then invalid "no context provided"
    else pure ()
  a <- case ambient of
    Nothing -> Right Nothing
    Just value -> fmap Just (validateSnapshot value)
  e <- case explicit of
    Nothing -> Right Nothing
    Just value -> fmap Just (validateSnapshotInternal untrustedExplicit value)
  case (a, e) of
    (Just aValue, Nothing) -> Right (JObject (objectFields aValue))
    (Nothing, Just eValue) -> Right (JObject (objectFields eValue))
    (Just aValue, Just eValue) -> do
      mapM_ (\key -> case (stringField key aValue, stringField key eValue) of
          (Just left, Just right) | left /= right ->
            conflict ("explicit and ambient disagree on " ++ key)
          _ -> pure ()) ["runId", "rootRunId", "sessionId", "parentRunId"]
      mapM_ (\key -> case (lookupField key aValue, lookupField key eValue) of
          (Just left, Just right) | refKey left /= refKey right ->
            conflict ("explicit and ambient disagree on " ++ key)
          _ -> pure ()) ["scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"]
      let baseFields = objectFields aValue
          withStrings = foldl' (\acc key ->
              if hasField key (JObject acc)
                then acc
                else case lookupField key eValue of
                  Just item -> setField key item acc
                  Nothing -> acc) baseFields ["runId", "rootRunId", "sessionId", "parentRunId"]
          withActions = foldl' (\acc key ->
              case lookupField key eValue of
                Just item -> setField key item acc
                Nothing -> acc) withStrings ["actionId", "attemptId"]
          withRefs = foldl' (\acc key ->
              case (lookupField key aValue, lookupField key eValue) of
                (Just left, Just right) -> setField key (mergeRefPair left right) acc
                (_, Just right) -> setField key right acc
                _ -> acc) withActions
              ["scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"]
          mergedDomain = mergeDomainRefs
            (maybe [] id (lookupArray "domainRefs" aValue))
            (maybe [] id (lookupArray "domainRefs" eValue))
          withDomain = case mergedDomain of
            [] -> removeField "domainRefs" withRefs
            items -> setField "domainRefs" (JArray items) withRefs
          mergedLinks = mergeCausalLinks
            (maybe [] id (lookupArray "causalLinks" aValue))
            (maybe [] id (lookupArray "causalLinks" eValue))
          withLinks = case mergedLinks of
            [] -> removeField "causalLinks" withDomain
            items -> setField "causalLinks" (JArray items) withDomain
      validateSnapshot (JObject withLinks)
    _ -> invalid "no context provided"
  where
    lookupArray key objectValue = case lookupField key objectValue of
      Just (JArray items) -> Just items
      _ -> Nothing

mergeDomainRefs :: [Json] -> [Json] -> [Json]
mergeDomainRefs aItems eItems =
  let step (entries, order) item =
        let key = refKey item
        in if key `Set.member` Set.fromList order
            then (Map.insert key item entries, order)
            else (Map.insert key item entries, order ++ [key])
      (entries0, order0) = foldl' step (Map.empty, []) aItems
      merged = foldl' (\entries item ->
        let key = refKey item
        in if key `Map.member` entries
            then let existing = entries Map.! key
                     combined = setVerified (refVerified existing || refVerified item) existing
                 in Map.insert key combined entries
            else Map.insert key item entries) entries0 eItems
      newOrder = foldl' (\order item ->
        let key = refKey item
        in if key `elem` order then order else order ++ [key]) order0 eItems
  in map (merged Map.!) newOrder

mergeCausalLinks :: [Json] -> [Json] -> [Json]
mergeCausalLinks aItems eItems =
  let combined = aItems ++ eItems
      step (entries, order) link =
        let key = linkKey link
        in if key `Set.member` Set.fromList order
            then (Map.insert key link entries, order)
            else (Map.insert key link entries, order ++ [key])
      (entries, order) = foldl' step (Map.empty, []) combined
  in map (entries Map.!) order

project :: Json -> Bool -> Bool -> Either CorrelationError Json
project snapshot includeScope includeDomain = do
  validated <- validateSnapshot snapshot
  let initial = [("specVersion", JString specVersion)]
      withStrings = foldl' (\acc key -> case lookupField key validated of
          Just item -> setField key item acc
          Nothing -> acc) initial
        ["runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"]
      withRefs = foldl' (\acc key -> case lookupField key validated of
          Just item -> setField key (projectRefValue item) acc
          Nothing -> acc) withStrings
        ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
      withScope = if includeScope
        then case lookupField "scopeRef" validated of
          Just item -> setField "scopeRef" (projectRefValue item) withRefs
          Nothing -> withRefs
        else withRefs
      withDomain = if includeDomain
        then case lookupField "domainRefs" validated of
          Just (JArray items) -> setField "domainRefs" (JArray (map projectRefValue items)) withScope
          _ -> withScope
        else withScope
      withLinks = case lookupField "causalLinks" validated of
        Just (JArray links) ->
          let projected = map (\link ->
                let linkType = case lookupField "type" link of
                      Just item -> item
                      Nothing -> JNull
                    target = case lookupField "target" link of
                      Just item -> projectRefValue item
                      Nothing -> JObject []
                in JObject [("type", linkType), ("target", target)]) links
          in setField "causalLinks" (JArray projected) withDomain
        _ -> withDomain
  Right (JObject withLinks)
