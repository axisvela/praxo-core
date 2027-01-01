module PraxoCorrelation.Mapping
  ( mapRef
  , mapNomivelaEvidence
  , mapEidovelaContext
  , mapSymbivelaRecord
  , mapRheovelaRecord
  , mapAegivelaRecord
  , mapHarmovelaEnvelope
  , mapOntovelaAssertion
  , mapOntovelaEffect
  , mapKelivelaRecord
  ) where

import Data.Char (isSpace)

import Praxo.Json (Json(..))
import PraxoCorrelation.Types

productTypes :: [(String, [(String, String)])]
productTypes =
  [ ("nomivela",
      [ ("registryAgent", "registryAgent"), ("namespace", "namespace")
      , ("instance", "instance"), ("evidence", "external") ])
  , ("eidovela", [("verifiedContext", "principal")])
  , ("symbivela", [("approval", "approval"), ("humanDecision", "humanDecision")])
  , ("rheovela", [("process", "process"), ("event", "event")])
  , ("aegivela",
      [ ("policyEvaluation", "policyEvaluation"), ("policyDecision", "policyDecision")
      , ("approval", "approval"), ("grant", "grant"), ("evidence", "external") ])
  , ("harmovela", [("envelope", "correlation"), ("event", "event")])
  , ("kelivela", [("sandbox", "sandbox"), ("operation", "operation")])
  , ("ontovela",
      [ ("twin", "twin"), ("assertion", "assertion"), ("snapshot", "snapshot")
      , ("effect", "effect"), ("receipt", "receipt") ])
  ]

trimText :: String -> String
trimText = reverse . dropWhile isSpace . reverse . dropWhile isSpace

recordObject :: String -> Json -> Either CorrelationError Json
recordObject label value = case value of
  JObject _ -> Right value
  _ -> invalid (label ++ " must be an object")

textField :: Json -> String -> String -> Either CorrelationError String
textField record key label = case lookupField key record of
  Just (JString text)
    | not (null text) && text == trimText text && not (hasControl text) ->
        Right text
  _ -> invalid (label ++ " must be a non-empty trimmed string")

mapRef :: Json -> Json -> Json -> Bool -> Either CorrelationError Json
mapRef productValue kindValue recordValue trusted = do
  product <- case productValue of
    JString text -> Right text
    _ -> invalid "unknown product"
  mapping <- case lookup product productTypes of
    Just entries -> Right entries
    Nothing -> invalid ("unknown product: " ++ product)
  (kind, coreType) <- case kindValue of
    JString text -> case lookup text mapping of
      Just core -> Right (text, core)
      Nothing -> invalid ("unknown " ++ product ++ " mapping kind: " ++ text)
    _ -> invalid ("unknown " ++ product ++ " mapping kind")
  record <- recordObject "product record" recordValue
  identifier <- textField record "id" "id"
  versionFields <- case lookupField "version" record of
    Nothing -> Right []
    Just _ -> do
      version <- textField record "version" "version"
      Right [("version", JString version)]
  verified <- case lookupField "verified" record of
    Nothing -> Right False
    Just (JBool flag) -> Right flag
    _ -> invalid "verified must be boolean"
  let effective = if trusted then verified else False
      fields = [("source", JString product), ("type", JString coreType),
                ("id", JString identifier)] ++ versionFields ++
               [("verified", JBool effective)]
  validateRef (JObject fields) (Just [coreType]) (not trusted)

mapNomivelaEvidence :: Json -> Either CorrelationError Json
mapNomivelaEvidence recordValue = do
  record <- recordObject "NOMIVELA evidence" recordValue
  source <- textField record "source" "evidence source"
  correlationId <- textField record "correlationId" "evidence correlationId"
  evidenceValue <- case lookupField "id" record of
    Just value@(JString _) | jsonTruthy value -> Right value
    Just value | jsonTruthy value -> invalid "NOMIVELA evidence id must be a string"
    _ -> Right (JString (source ++ ":" ++ correlationId))
  let versionFields = case lookupField "version" record of
        Just value -> [("version", value)]
        Nothing -> []
  mapRef (JString "nomivela") (JString "evidence")
    (JObject (("id", evidenceValue) : versionFields)) False

mapEidovelaContext :: Json -> Json -> Either CorrelationError Json
mapEidovelaContext recordValue profileValue = do
  record <- recordObject "EIDOVELA verified context" recordValue
  profile <- case profileValue of
    JString text | text `elem` ["v2", "v3"] -> Right text
    _ -> invalid "EIDOVELA profile must be v2 or v3"
  issuer <- textField record "issuer" "EIDOVELA issuer"
  subjectId <- case lookupField "subjectRef" record of
    Just subject@(JObject _) -> textField subject "id" "EIDOVELA subjectRef.id"
    Just (JString _) -> textField record "subjectRef" "EIDOVELA subjectRef"
    _ -> invalid "EIDOVELA verified context requires subjectRef"
  namespace <- if profile == "v3"
    then do
      if hasField "tenant_id" record
        then invalid "EIDOVELA v3 uses namespace, not legacy tenant_id"
        else pure ()
      fmap Just (textField record "namespace" "EIDOVELA v3 namespace")
    else Right Nothing
  let nsText = maybe "-" id namespace
      composite = issuer ++ ":" ++ nsText ++ ":" ++ subjectId
      verifiedRaw = maybe (JBool False) id (lookupField "verified" record)
      inner = JObject
        [ ("id", JString composite)
        , ("version", JString profile)
        , ("verified", verifiedRaw)
        ]
  principal <- mapRef (JString "eidovela") (JString "verifiedContext") inner False
  let base =
        [ ("profile", JString profile)
        , ("issuer", JString issuer)
        , ("principalRef", principal)
        , ("namespace", maybe JNull JString namespace)
        ]
  extra <- if profile == "v2" && hasField "tenant_id" record
    then case lookupField "tenant_id" record of
      Just (JString raw) | not (null (trimText raw)) ->
        Right [("rawTenantClaim", JString raw)]
      _ -> invalid "EIDOVELA raw tenant_id invalid"
    else Right []
  Right (JObject (base ++ extra))

mapSymbivelaRecord :: Json -> Either CorrelationError Json
mapSymbivelaRecord recordValue = do
  record <- recordObject "SYMBIVELA record" recordValue
  case lookupField "kind" record of
    Just (JString "approval") ->
      mapIdentifier record "approval_id" "approval"
    Just (JString "humanDecision") ->
      mapIdentifier record "decision_id" "humanDecision"
    _ -> invalid "unknown SYMBIVELA mapping kind"
  where
    mapIdentifier record primary kind = do
      identifier <- case lookupField primary record of
        Just value | jsonTruthy value -> Right value
        _ -> case lookupField "id" record of
          Just value -> Right value
          Nothing -> Right JNull
      let versionFields = case lookupField "version" record of
            Just value -> [("version", value)]
            Nothing -> []
      mapRef (JString "symbivela") (JString kind)
        (JObject (("id", identifier) : versionFields)) False

mapRheovelaRecord :: Json -> Either CorrelationError Json
mapRheovelaRecord recordValue = do
  record <- recordObject "RHEOVELA record" recordValue
  ref <- case lookupField "kind" record of
    Just (JString "process") -> do
      identifier <- case lookupField "stream_id" record of
        Just value | jsonTruthy value -> Right value
        _ -> case lookupField "id" record of
          Just value -> Right value
          Nothing -> Right JNull
      mapRef (JString "rheovela") (JString "process")
        (JObject [("id", identifier)]) False
    Just (JString "event") -> do
      identifier <- textField record "id" "id"
      mapRef (JString "rheovela") (JString "event")
        (JObject [("id", JString identifier)]) False
    _ -> invalid "unknown RHEOVELA mapping kind"
  Right (JObject [("ref", ref), ("orderingAuthority", JString "rheovela")])

mapAegivelaRecord :: Json -> Either CorrelationError Json
mapAegivelaRecord recordValue = do
  record <- recordObject "AEGIVELA record" recordValue
  kind <- textField record "kind" "kind"
  if kind `notElem` ["policyEvaluation", "policyDecision", "approval", "grant", "evidence"]
    then invalid "unknown AEGIVELA mapping kind"
    else pure ()
  let identifier = maybe JNull id (lookupField "id" record)
      versionFields = case lookupField "version" record of
        Just value -> [("version", value)]
        Nothing -> []
  ref <- mapRef (JString "aegivela") (JString kind)
    (JObject (("id", identifier) : versionFields)) False
  Right (JObject [("ref", ref)])

mapHarmovelaEnvelope :: Json -> Either CorrelationError Json
mapHarmovelaEnvelope recordValue = do
  record <- recordObject "Harmovela envelope" recordValue
  envelopeId <- textField record "id" "id"
  _ <- textField record "source" "source"
  eventRef <- mapRef (JString "harmovela") (JString "event")
    (JObject [("id", JString envelopeId)]) False
  correlationFields <- if hasField "correlation_id" record
    then do
      correlationId <- textField record "correlation_id" "correlation_id"
      Right [("correlationRef", JObject
        [ ("source", JString "harmovela"), ("type", JString "correlation")
        , ("id", JString correlationId), ("verified", JBool False) ])]
    else Right []
  links <- if hasField "causation_id" record
    then do
      causationId <- textField record "causation_id" "causation_id"
      Right [JObject
        [ ("type", JString "triggered-by")
        , ("target", JObject
            [ ("source", JString "harmovela"), ("type", JString "event")
            , ("id", JString causationId), ("verified", JBool False) ])
        ]]
    else Right []
  Right (JObject
    ([ ("eventRef", eventRef), ("causalLinks", JArray links) ] ++ correlationFields))

validateObserved :: Json -> String -> Either CorrelationError ()
validateObserved record label = do
  case lookupField "sourceVerified" record of
    Just (JBool True) -> Right ()
    _ -> invalid (label ++ ": observed state requires sourceVerified")
  case lookupField "sourceClass" record of
    Just (JString "independent-observer") -> Right ()
    _ -> invalid (label ++ ": observed state requires independent-observer")
  evidence <- case lookupField "evidenceRef" record of
    Just value@(JObject fields) | not (null fields) -> Right value
    _ -> invalid (label ++ ": observed state requires evidenceRef")
  _ <- validateRef evidence Nothing False
  Right ()

mapOntovelaAssertion :: Json -> Either CorrelationError Json
mapOntovelaAssertion recordValue = do
  record <- recordObject "ONTOVELA StateAssertion" recordValue
  assertionId <- textField record "id" "id"
  _ <- textField record "source" "source"
  stateKind <- textField record "stateKind" "stateKind"
  if stateKind `notElem` worldStateKinds
    then invalid "ONTOVELA stateKind not in frozen enum"
    else pure ()
  let basisValue = maybe (JString "ready") id (lookupField "basisStatus" record)
  basisStatus <- case basisValue of
    JString text | text `elem` worldBasisStatuses -> Right text
    _ -> invalid "ONTOVELA basisStatus not in frozen enum"
  if basisStatus == "ready" && stateKind `notElem` realBasisAllowedKinds
    then invalid "ONTOVELA ready basis requires observed, reported or derived state"
    else pure ()
  if stateKind == "observed"
    then validateObserved record "ONTOVELA assertion"
    else pure ()
  ref <- mapRef (JString "ontovela") (JString "assertion")
    (JObject [("id", JString assertionId)]) False
  evidenceFields <- case lookupField "evidenceRef" record of
    Nothing -> Right []
    Just raw -> do
      evidence <- validateRef raw Nothing True
      Right [("evidenceRef", evidence)]
  Right (JObject
    ([ ("assertionRef", ref), ("stateKind", JString stateKind)
     , ("basisStatus", JString basisStatus) ] ++ evidenceFields))

mapOntovelaEffect :: Json -> Either CorrelationError Json
mapOntovelaEffect recordValue = do
  record <- recordObject "ONTOVELA effect" recordValue
  effectId <- textField record "effectId" "effectId"
  stateKind <- textField record "stateKind" "stateKind"
  if stateKind `notElem` worldStateKinds
    then invalid "ONTOVELA effect stateKind is required and must be in frozen enum"
    else pure ()
  if stateKind == "observed"
    then validateObserved record "ONTOVELA effect"
    else pure ()
  evidenceRaw <- case lookupField "evidenceRef" record of
    Just value@(JObject _) -> Right value
    _ -> invalid "ONTOVELA effect requires evidenceRef"
  effectRef <- mapRef (JString "ontovela") (JString "effect")
    (JObject [("id", JString effectId)]) False
  assertionId <- case lookupField "assertionId" record of
    Just value | jsonTruthy value -> case value of
      JString text -> Right text
      _ -> invalid "ONTOVELA assertionId must be a string"
    _ -> Right ("effect:" ++ effectId)
  assertionRef <- mapRef (JString "ontovela") (JString "assertion")
    (JObject [("id", JString assertionId)]) False
  evidence <- validateRef evidenceRaw Nothing True
  Right (JObject
    [ ("effectRef", effectRef), ("assertionRef", assertionRef)
    , ("stateKind", JString stateKind), ("evidenceRef", evidence) ])

mapKelivelaRecord :: Json -> Either CorrelationError Json
mapKelivelaRecord recordValue = do
  record <- recordObject "Kelivela record" recordValue
  ref <- case lookupField "kind" record of
    Just (JString "sandbox") -> do
      identifier <- textField record "id" "id"
      mapRef (JString "kelivela") (JString "sandbox")
        (JObject [("id", JString identifier)]) False
    Just (JString "operation") -> do
      identifier <- textField record "id" "id"
      mapRef (JString "kelivela") (JString "operation")
        (JObject [("id", JString identifier)]) False
    _ -> invalid "unknown Kelivela mapping kind"
  Right (JObject [("ref", ref)])
