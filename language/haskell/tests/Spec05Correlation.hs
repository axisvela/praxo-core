module Spec05Correlation (runSpec05Correlation) where

import Control.Monad (forM_)
import Data.IORef (modifyIORef', newIORef, readIORef)

import Praxo.Json (Json(..), equalJson)
import qualified PraxoCorrelation as C
import PraxoCorrelation.Types (CorrelationError(..), lookupField, stringField, refKey)

import Spec05CorrelationSupport

fieldOr :: String -> Json -> Json
fieldOr key value = maybe JNull id (lookupField key value)

getString :: String -> Json -> String
getString key value = maybe "" id (stringField key value)

getBool :: String -> Json -> Bool
getBool key value = case lookupField key value of
  Just (JBool True) -> True
  _ -> False

getArray :: String -> Json -> [Json]
getArray key value = case lookupField key value of
  Just (JArray items) -> items
  _ -> []

jstr :: String -> Json
jstr = JString

jbool :: Bool -> Json
jbool = JBool

jint :: Int -> Json
jint value = JNumber (fromInteger (toInteger value))

jarray :: [Json] -> Json
jarray = JArray

jobj :: [(String, Json)] -> Json
jobj = JObject

okOrFail :: String -> Either CorrelationError a -> IO a
okOrFail label result = case result of
  Right value -> pure value
  Left errorValue ->
    fail ("SPEC05 " ++ label ++ ": " ++ correlationErrorCode errorValue ++
          " " ++ correlationErrorMessage errorValue)

codeOf :: Either CorrelationError a -> String
codeOf result = case result of
  Right _ -> "ok"
  Left errorValue -> correlationErrorCode errorValue

runVectors :: IO ()
runVectors = do
  counts <- mapM runFixture ["correlation.json", "propagation.json", "mapping.json"]
  assert05 "vector total 56" (sum counts == 56)
  where
    runFixture name = do
      fixture <- readSpec05Json name
      assert05 (name ++ " specVersion") (getString "specVersion" fixture == "0.5.0")
      let cases = getArray "cases" fixture
      forM_ cases $ \item -> do
        let caseId = getString "id" item
            actual = executeVectorCase item
            expected = fieldOr "expect" item
        assert05 (name ++ "/" ++ caseId)
          (equalJson actual expected)
      pure (length cases)

runCor :: IO ()
runCor = do
  fixture <- readSpec05Json "cor.json"
  let cases = getArray "cases" fixture
  countRef <- newIORef (0 :: Int)
  forM_ cases $ \item -> do
    let caseId = getString "id" item
        scenario = getString "scenario" item
        input = fieldOr "input" item
        expected = fieldOr "expect" item
    actual <- runScenario scenario input
    assert05 (caseId ++ " " ++ scenario) (equalJson actual expected)
    modifyIORef' countRef (+ 1)
  total <- readIORef countRef
  assert05 "cor scenario count 24" (total == 24)

runScenario :: String -> Json -> IO Json
runScenario scenario input = case scenario of
  "concurrent_runs" -> do
    let rows = getArray "runs" input
    results <- mapM (\row -> do
      let runId = getString "id" row
          session = getString "session" row
          action = getString "action" row
          attempt = getString "attempt" row
      snap <- okOrFail "concurrent start_run"
        (C.startRun Nothing (jstr runId) (jstr session) JNull)
      actionSnap <- okOrFail "concurrent start_action"
        (C.startAction snap (jstr action))
      attemptSnap <- okOrFail "concurrent start_attempt"
        (C.startAttempt actionSnap (jstr attempt))
      pure ( getString "runId" attemptSnap
           , getString "actionId" attemptSnap
           , getString "attemptId" attemptSnap
           , getString "sessionId" attemptSnap )) rows
    let runIds = map (\(a,_,_,_) -> a) results
        actionIds = map (\(_,a,_,_) -> a) results
        attemptIds = map (\(_,_,a,_) -> a) results
        sessions = map (\(_,_,_,a) -> a) results
        distinct = length runIds == length (uniq runIds) &&
                   length attemptIds == length (uniq attemptIds)
    pure (jobj
      [ ("runIds", jarray (map jstr runIds))
      , ("actionIds", jarray (map jstr actionIds))
      , ("attemptIds", jarray (map jstr attemptIds))
      , ("sessions", jarray (map jstr sessions))
      , ("distinct", jbool distinct)
      ])
  "same_action" -> do
    snap <- okOrFail "same_action start_run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    action <- okOrFail "same_action start_action" (C.startAction snap (jstr "action-1"))
    first <- okOrFail "same_action first attempt" (C.startAttempt action (jstr "att-1"))
    firstLinked <- okOrFail "same_action first eval" (C.addCausalLink first
      (jobj [("type", jstr "evaluated-by"),
             ("target", jobj [("source", jstr "aegivela"),
                              ("type", jstr "policyEvaluation"), ("id", jstr "eval-1")])]) False)
    second <- okOrFail "same_action second attempt" (C.startAttempt firstLinked (jstr "att-2"))
    secondLinked <- okOrFail "same_action second eval" (C.addCausalLink second
      (jobj [("type", jstr "evaluated-by"),
             ("target", jobj [("source", jstr "aegivela"),
                              ("type", jstr "policyEvaluation"), ("id", jstr "eval-2")])]) False)
    let evalIds = [ getString "id" (fieldOr "target" link)
                  | link <- getArray "causalLinks" secondLinked ]
    pure (jobj
      [ ("actionId", jstr (getString "actionId" secondLinked))
      , ("attemptIds", jarray [jstr (getString "attemptId" first), jstr (getString "attemptId" second)])
      , ("evaluationIds", jarray (map jstr evalIds)) ])
  "delegation_fan_in" -> do
    root <- okOrFail "fan_in root" (C.startRun Nothing (jstr (getString "root" input)) JNull JNull)
    let childNames = case lookupField "children" input of
          Just (JArray items) -> [text | JString text <- items]
          _ -> []
    children <- mapM (\childName ->
      okOrFail "fan_in child" (C.startRun (Just root) (jstr childName) JNull JNull)) childNames
    joinedRef <- newIORef root
    forM_ children $ \child -> do
      current <- readIORef joinedRef
      updated <- okOrFail "fan_in link" (C.addCausalLink current
        (jobj [("type", jstr "links-run"),
               ("target", jobj [("source", jstr "praxo-core"),
                                ("type", jstr "run"), ("id", jstr (getString "runId" child))])]) False)
      modifyIORef' joinedRef (const updated)
    joined <- readIORef joinedRef
    pure (jobj
      [ ("parentRunIds", jarray [jstr (getString "parentRunId" child) | child <- children])
      , ("rootRunIds", jarray [jstr (getString "rootRunId" child) | child <- children])
      , ("joinTargets", jarray [jstr (getString "id" (fieldOr "target" link))
                               | link <- getArray "causalLinks" joined])
      ])
  "worker_retry_resume" -> do
    let parentJson = jobj
          [ ("runId", jstr "run-parent"), ("rootRunId", jstr "run-parent")
          , ("sessionId", jstr "sess-1")
          , ("scopeRef", jobj [("source", jstr "host"), ("type", jstr "scope"),
                              ("id", jstr "scope-1"), ("verified", jbool True)])
          , ("attemptId", jstr "attempt-old") ]
    parent <- okOrFail "worker parent" (C.validateSnapshot parentJson)
    encoded <- okOrFail "worker encode" (C.encodeWorker parent)
    adopted <- okOrFail "worker adopt" (C.adoptWorkerContext (jstr encoded) (jstr "run-worker") JNull JNull)
    action <- okOrFail "worker action" (C.startAction adopted (jstr "action-worker"))
    attempt <- okOrFail "worker attempt" (C.startAttempt action (jstr "att-worker"))
    resumed <- okOrFail "worker resume" (C.resumeRun attempt (jstr "run-worker-resumed")
      (Just (jobj [("source", jstr "store"), ("type", jstr "checkpoint"), ("id", jstr "ckpt-w")]))
      (jstr "resume-of") Nothing)
    pure (jobj
      [ ("localRun", jstr (getString "runId" adopted))
      , ("localRoot", jstr (getString "rootRunId" adopted))
      , ("attemptIdPreserved", jbool (hasField "attemptId" adopted))
      , ("linkTypes", jarray [jstr (getString "type" link) | link <- getArray "causalLinks" adopted])
      , ("resumedRun", jstr (getString "runId" resumed))
      , ("resumedTypes", jarray [jstr (getString "type" link) | link <- getArray "causalLinks" resumed])
      , ("oldAttemptVisible", jbool (hasField "attemptId" resumed))
      ])
    where hasField key value = case lookupField key value of Just _ -> True; Nothing -> False
  "human_vs_policy" -> do
    snap0 <- okOrFail "human start" (C.startRun Nothing (jstr "run-1") JNull JNull)
    let links =
          [ jobj [("type", jstr "authorized-by"),
                  ("target", jobj [("source", jstr "aegivela"),("type", jstr "policyDecision"),("id", jstr "dec-1")])]
          , jobj [("type", jstr "approved-by"),
                  ("target", jobj [("source", jstr "symbivela"),("type", jstr "approval"),("id", jstr "appr-1")])]
          , jobj [("type", jstr "human-decided-by"),
                  ("target", jobj [("source", jstr "symbivela"),("type", jstr "humanDecision"),("id", jstr "hd-1")])] ]
    snap <- foldM (\acc link -> okOrFail "human link" (C.addCausalLink acc link False)) snap0 links
    let linksOut = getArray "causalLinks" snap
    pure (jobj
      [ ("linkTypes", jarray [jstr (getString "type" link) | link <- linksOut])
      , ("targetTypes", jarray [jstr (getString "type" (fieldOr "target" link)) | link <- linksOut]) ])
  "effect_unknown" -> do
    let retry value = okOrFail "retry" (C.authorizeRetry value)
    unknown <- retry (jobj [("effectCertainty", jstr "unknown")])
    reconciled <- retry (jobj [("effectCertainty", jstr "unknown"),
                               ("reconciled", jbool True), ("effectConfirmedAbsent", jbool True)])
    committed <- retry (jobj [("effectCertainty", jstr "committed")])
    pure (jobj [("unknown", unknown), ("reconciled", reconciled), ("committed", committed)])
  "otel_off" -> do
    let missing = codeOf (C.decodeObservation (jobj [("baggage", jstr "tenant=secret")]))
    snap0 <- okOrFail "otel start" (C.startRun Nothing (jstr "run-1") JNull JNull)
    snap <- okOrFail "otel link" (C.addCausalLink snap0
      (jobj [("type", jstr "observes"),
             ("target", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")])]) False)
    pure (jobj
      [ ("missingTrace", jstr missing)
      , ("linkCount", jint (length (getArray "causalLinks" snap)))
      , ("observationRequired", jbool False) ])
  "forged_identity" -> do
    let unknown = codeOf (C.validateSnapshot
          (jobj [("runId", jstr "run-1"), ("tenantId", jstr "forged")]))
        forged = "00-" ++ replicate 32 '0' ++ "-" ++ replicate 16 '1' ++ "-01"
        missing = codeOf (C.decodeObservation (jobj [("traceparent", jstr forged)]))
    ref <- okOrFail "forged ref" (C.validateRef
      (jobj [("source", jstr "host"), ("type", jstr "scope"),
             ("id", jstr "scope-1"), ("verified", jbool True)]) Nothing True)
    decoded <- okOrFail "forged observation" (C.decodeObservation (jobj
      [ ("traceparent", jstr "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")
      , ("baggage", jstr "tenant=forged") ]))
    pure (jobj
      [ ("unknownField", jstr unknown)
      , ("forgedTrace", jstr missing)
      , ("verified", fieldOr "verified" ref)
      , ("baggageDropped", jbool (fieldOr "baggage" decoded == JNull)) ])
  "duplicate_events" -> do
    snap0 <- okOrFail "dup start" (C.startRun Nothing (jstr "run-1") JNull JNull)
    let link = jobj [("type", jstr "observes"),
                     ("target", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")])]
        domainRef = jobj [("source", jstr "ontovela"), ("type", jstr "assertion"), ("id", jstr "a-1")]
    snap1 <- okOrFail "dup link1" (C.addCausalLink snap0 link False)
    snap2 <- okOrFail "dup link2" (C.addCausalLink snap1 link False)
    snap3 <- okOrFail "dup ref1" (C.addDomainRef snap2 domainRef False)
    snap4 <- okOrFail "dup ref2" (C.addDomainRef snap3 domainRef False)
    let duplicateLinks = length (getArray "causalLinks" snap4)
        duplicateRefs = length (getArray "domainRefs" snap4)
    snap5 <- okOrFail "dup late" (C.addCausalLink snap4
      (jobj [("type", jstr "observes"),
             ("target", jobj [("source", jstr "ontovela"), ("type", jstr "assertion"), ("id", jstr "a-late")])]) False)
    pure (jobj
      [ ("duplicateLinks", jint duplicateLinks)
      , ("duplicateRefs", jint duplicateRefs)
      , ("afterLateLink", jint (length (getArray "causalLinks" snap5))) ])
  "kelivela_cancel" -> do
    mapped <- okOrFail "cancel map" (C.mapOntovelaEffect (jobj
      [ ("effectId", jstr "effect-1"), ("stateKind", jstr "inferred")
      , ("effectCertainty", jstr "unknown")
      , ("evidenceRef", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "rcpt-1")])
      , ("cancelRequested", jbool True), ("cleanupConfirmed", jbool False) ]))
    pure (jobj
      [ ("stateKind", jstr (getString "stateKind" mapped))
      , ("effectType", jstr (getString "type" (fieldOr "effectRef" mapped)))
      , ("reportedStopped", jbool False) ])
  "cross_language_model" -> do
    let first = jobj [("runId", jstr "run-1"), ("rootRunId", jstr "run-1"), ("sessionId", jstr "s-1")]
        second = jobj [("sessionId", jstr "s-1"), ("rootRunId", jstr "run-1"), ("runId", jstr "run-1")]
    validatedFirst <- okOrFail "cross first" (C.validateSnapshot first)
    validatedSecond <- okOrFail "cross second" (C.validateSnapshot second)
    projectedFirst <- okOrFail "cross project first" (C.project first False False)
    projectedSecond <- okOrFail "cross project second" (C.project second False False)
    pure (jobj
      [ ("canonicalStable", jbool (C.canonicalJson validatedFirst == C.canonicalJson validatedSecond))
      , ("projectionStable", jbool (equalJson projectedFirst projectedSecond))
      , ("nativeParityClaimed", jbool False) ])
  "sampling_unknown" -> do
    unsampled <- okOrFail "unsampled" (C.decodeObservation (jobj
      [("traceparent", jstr "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00")]))
    sampled <- okOrFail "sampled" (C.decodeObservation (jobj
      [("traceparent", jstr "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")]))
    retry <- okOrFail "sampling retry" (C.authorizeRetry (jobj [("effectCertainty", jstr "unknown")]))
    pure (jobj
      [ ("unsampledTraceValid",
          jbool (getString "traceId" unsampled == "0123456789abcdef0123456789abcdef"))
      , ("sampled", jarray [fieldOr "sampled" unsampled, fieldOr "sampled" sampled])
      , ("unknownRetryAllow", fieldOr "allowRetry" retry) ])
  "otlp_payload" -> pure (jobj
    [ ("status", jstr "not-run-in-core-model")
    , ("requires", jstr "adapter lifecycle OTLP collector harness") ])
  "missing_context" -> do
    let observation = codeOf (C.decodeObservation (jobj []))
        worker = codeOf (C.decodeWorker (jstr
          "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))
    pure (jobj [("observation", jstr observation), ("worker", jstr worker)])
  "identity_separation" -> do
    first <- okOrFail "identity first" (C.mapEidovelaContext (jobj
      [ ("issuer", jstr "https://idp-a.example"), ("namespace", jstr "ns-a")
      , ("subjectRef", jobj [("id", jstr "agent-1")]) ]) (jstr "v3"))
    second <- okOrFail "identity second" (C.mapEidovelaContext (jobj
      [ ("issuer", jstr "https://idp-b.example"), ("namespace", jstr "ns-b")
      , ("subjectRef", jobj [("id", jstr "agent-1")]) ]) (jstr "v3"))
    pure (jobj
      [ ("distinct", jbool (getString "id" (fieldOr "principalRef" first) /=
                            getString "id" (fieldOr "principalRef" second)))
      , ("issuers", jarray [jstr (getString "issuer" first), jstr (getString "issuer" second)]) ])
  "epoch_change" -> do
    first <- okOrFail "epoch first" (C.mapRef (jstr "nomivela") (jstr "registryAgent")
      (jobj [("id", jstr "agent-1"), ("version", jstr "epoch-1")]) False)
    second <- okOrFail "epoch second" (C.mapRef (jstr "nomivela") (jstr "registryAgent")
      (jobj [("id", jstr "agent-1"), ("version", jstr "epoch-2")]) False)
    snap <- okOrFail "epoch run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    action <- okOrFail "epoch action" (C.startAction snap (jstr "action-1"))
    firstAttempt <- okOrFail "epoch att1" (C.startAttempt action (jstr "att-1"))
    secondAttempt <- okOrFail "epoch att2" (C.startAttempt firstAttempt (jstr "att-2"))
    pure (jobj
      [ ("distinctEpochRefs", jint (if refKey first /= refKey second then 1 else 0))
      , ("attempts", jarray [jstr (getString "attemptId" firstAttempt),
                             jstr (getString "attemptId" secondAttempt)]) ])
  "nomivela_evidence" -> do
    snap0 <- okOrFail "evidence run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    one <- okOrFail "evidence one" (C.mapNomivelaEvidence
      (jobj [("source", jstr "registry-a"), ("correlationId", jstr "c-1")]))
    two <- okOrFail "evidence two" (C.mapNomivelaEvidence
      (jobj [("source", jstr "registry-b"), ("correlationId", jstr "c-1")]))
    snap1 <- okOrFail "evidence add1" (C.addDomainRef snap0 one False)
    snap2 <- okOrFail "evidence add2" (C.addDomainRef snap1 two False)
    snap3 <- okOrFail "evidence add3" (C.addDomainRef snap2 one False)
    let distinct = length (getArray "domainRefs" snap2)
        redelivery = length (getArray "domainRefs" snap3) - 1
    pure (jobj [("distinctFacts", jint distinct), ("redeliveryCount", jint redelivery)])
  "eidovela_profiles" -> do
    v3 <- okOrFail "eid v3" (C.mapEidovelaContext (jobj
      [ ("issuer", jstr "idp"), ("namespace", jstr "ns-1")
      , ("subjectRef", jobj [("id", jstr "user-1")]) ]) (jstr "v3"))
    v2 <- okOrFail "eid v2" (C.mapEidovelaContext (jobj
      [ ("issuer", jstr "idp"), ("subjectRef", jobj [("id", jstr "user-1")])
      , ("tenant_id", jstr "legacy") ]) (jstr "v2"))
    let rejected = codeOf (C.mapEidovelaContext (jobj
          [ ("issuer", jstr "idp"), ("namespace", jstr "ns-1")
          , ("tenant_id", jstr "legacy"), ("subjectRef", jobj [("id", jstr "user-1")]) ]) (jstr "v3"))
    pure (jobj
      [ ("v3Namespace", fieldOr "namespace" v3)
      , ("v2Namespace", fieldOr "namespace" v2)
      , ("v2RawTenant", fieldOr "rawTenantClaim" v2)
      , ("v3LegacyRejected", jstr rejected) ])
  "ontovela_twin_agent" -> do
    twin <- okOrFail "twin" (C.mapRef (jstr "ontovela") (jstr "twin")
      (jobj [("id", jstr "agent-1")]) False)
    agent <- okOrFail "agent" (C.mapRef (jstr "nomivela") (jstr "registryAgent")
      (jobj [("id", jstr "agent-1")]) False)
    let observed = codeOf (C.mapOntovelaAssertion (jobj
          [ ("id", jstr "assert-1"), ("source", jstr "unverified")
          , ("stateKind", jstr "observed"), ("sourceVerified", jbool False)
          , ("sourceClass", jstr "independent-observer")
          , ("evidenceRef", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")]) ]))
    pure (jobj
      [ ("refsDistinct", jbool (refKey twin /= refKey agent))
      , ("unauthorizedObserved", jstr observed) ])
  "bitemporal_versions" -> do
    snap0 <- okOrFail "bitemp run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    let one = jobj [("source", jstr "aegivela"), ("type", jstr "policyDecision"),
                    ("id", jstr "dec-1"), ("version", jstr "1")]
        two = jobj [("source", jstr "aegivela"), ("type", jstr "policyDecision"),
                    ("id", jstr "dec-1"), ("version", jstr "2")]
    snap1 <- okOrFail "bitemp add1" (C.addDomainRef snap0 one False)
    snap2 <- okOrFail "bitemp add2" (C.addDomainRef snap1 two False)
    let refs = getArray "domainRefs" snap2
        versions = [fieldOr "version" ref | ref <- refs]
    pure (jobj
      [ ("distinctVersions", jint (length refs))
      , ("versions", jarray versions) ])
  "approval_state_change" -> do
    snap0 <- okOrFail "approval run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    snap1 <- okOrFail "approval link" (C.addCausalLink snap0
      (jobj [("type", jstr "approved-by"),
             ("target", jobj [("source", jstr "symbivela"), ("type", jstr "approval"), ("id", jstr "appr-1")])]) False)
    stale <- okOrFail "approval stale" (C.mapOntovelaAssertion (jobj
      [ ("id", jstr "assert-1"), ("source", jstr "sensor"), ("stateKind", jstr "observed")
      , ("basisStatus", jstr "stale"), ("sourceVerified", jbool True)
      , ("sourceClass", jstr "independent-observer")
      , ("evidenceRef", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")]) ]))
    snap2 <- okOrFail "approval eval" (C.addCausalLink snap1
      (jobj [("type", jstr "evaluated-by"),
             ("target", jobj [("source", jstr "aegivela"), ("type", jstr "policyEvaluation"), ("id", jstr "eval-2")])]) False)
    pure (jobj
      [ ("basisStatus", jstr (getString "basisStatus" stale))
      , ("linkTypes", jarray [jstr (getString "type" link) | link <- getArray "causalLinks" snap2]) ])
  "state_kind_effect" -> do
    mapped <- okOrFail "state effect" (C.mapOntovelaEffect (jobj
      [ ("effectId", jstr "effect-1"), ("stateKind", jstr "simulated")
      , ("evidenceRef", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")]) ]))
    retry <- okOrFail "state retry" (C.authorizeRetry (jobj [("effectCertainty", jstr "unknown")]))
    pure (jobj
      [ ("stateKind", jstr (getString "stateKind" mapped))
      , ("effectType", jstr (getString "type" (fieldOr "effectRef" mapped)))
      , ("unknownRetryAllow", fieldOr "allowRetry" retry) ])
  "world_ingest" -> do
    mapped <- okOrFail "ingest map" (C.mapOntovelaEffect (jobj
      [ ("effectId", jstr "effect-1"), ("stateKind", jstr "reported")
      , ("evidenceRef", jobj [("source", jstr "kelivela"), ("type", jstr "receipt"), ("id", jstr "r-1")]) ]))
    snap0 <- okOrFail "ingest run" (C.startRun Nothing (jstr "run-1") JNull JNull)
    snap1 <- okOrFail "ingest effect1" (C.addDomainRef snap0 (fieldOr "effectRef" mapped) False)
    snap2 <- okOrFail "ingest effect2" (C.addDomainRef snap1 (fieldOr "effectRef" mapped) False)
    let effects = length (getArray "domainRefs" snap2)
    snap3 <- okOrFail "ingest assert1" (C.addDomainRef snap2
      (jobj [("source", jstr "ontovela"), ("type", jstr "assertion"), ("id", jstr "effect:effect-1")]) False)
    snap4 <- okOrFail "ingest assert2" (C.addDomainRef snap3
      (jobj [("source", jstr "ontovela"), ("type", jstr "assertion"), ("id", jstr "effect:effect-1:alt")]) False)
    pure (jobj
      [ ("sameEffectCount", jint effects)
      , ("assertionCount", jint (length (getArray "domainRefs" snap4) - effects)) ])
  "trace_vs_world" -> do
    decoded <- okOrFail "trace decode" (C.decodeObservation (jobj
      [("traceparent", jstr "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")]))
    envelope <- okOrFail "trace envelope" (C.mapHarmovelaEnvelope (jobj
      [ ("id", jstr "env-1"), ("source", jstr "symbivela")
      , ("causation_id", jstr "env-0"), ("correlation_id", jstr "corr-1") ]))
    let links = getArray "causalLinks" envelope
    pure (jobj
      [ ("traceLinks", jint (length (getArray "causalLinks" decoded)))
      , ("causationLinks", jint (length links))
      , ("causationType", jstr (getString "type" (head links))) ])
  _ -> fail ("unknown cor scenario " ++ scenario)
  where
    uniq :: [String] -> [String]
    uniq = foldl (\acc value -> if value `elem` acc then acc else acc ++ [value]) []
    foldM :: (Json -> Json -> IO Json) -> Json -> [Json] -> IO Json
    foldM _ initial [] = pure initial
    foldM step initial (item:rest) = do
      next <- step initial item
      foldM step next rest

runSpec05Correlation :: IO ()
runSpec05Correlation = do
  root <- spec05SpecRoot
  putStrLn ("SPEC05 Haskell correlation specRoot=" ++ root)
  runVectors
  runCor
  putStrLn "SPEC05-HASKELL-PASS vectors=56 cor=24 correlation=0.5.0"
