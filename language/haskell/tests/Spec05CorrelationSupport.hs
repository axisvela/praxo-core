module Spec05CorrelationSupport
  ( spec05SpecRoot
  , readSpec05Json
  , executeVectorCase
  , assert05
  , boolInput
  , maybeNullInput
  , jsonOrNull
  ) where

import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Directory (doesFileExist, getCurrentDirectory)
import System.Environment (lookupEnv)
import System.FilePath ((</>), takeDirectory)

import Praxo.Json (Json(..), parseJson)
import qualified PraxoCorrelation as C
import PraxoCorrelation.Types (CorrelationError(..), lookupField, stringField)

assert05 :: String -> Bool -> IO ()
assert05 label condition =
  if condition then pure () else fail ("SPEC05 check failed: " ++ label)

isSpecRoot05 :: FilePath -> IO Bool
isSpecRoot05 path = doesFileExist (path </> "contract-0.5.0" </> "correlation.json")

spec05SpecRoot :: IO FilePath
spec05SpecRoot = do
  override <- lookupEnv "PRAXO_SPEC_ROOT"
  case override of
    Just configured -> resolve configured
    Nothing -> searchFrom =<< getCurrentDirectory
  where
    resolve configured = do
      direct <- isSpecRoot05 configured
      nested <- isSpecRoot05 (configured </> "spec")
      if direct then pure configured
        else if nested then pure (configured </> "spec")
        else fail ("configured PRAXO_SPEC_ROOT missing contract-0.5.0: " ++ configured)
    searchFrom directory = do
      nested <- isSpecRoot05 (directory </> "spec")
      direct <- isSpecRoot05 directory
      if nested then pure (directory </> "spec")
        else if direct then pure directory
        else do
          let parent = takeDirectory directory
          if parent == directory
            then fail ("active spec 0.5.0 fixtures not found from " ++ directory)
            else searchFrom parent

readSpec05Json :: String -> IO Json
readSpec05Json relative = do
  root <- spec05SpecRoot
  bytes <- BS.readFile (root </> "contract-0.5.0" </> relative)
  case TE.decodeUtf8' bytes of
    Left _ -> fail ("invalid UTF-8 fixture: " ++ relative)
    Right text -> case parseJson (T.unpack text) of
      Right value -> pure value
      Left problem -> fail ("invalid fixture JSON " ++ relative ++ ": " ++ problem)

boolInput :: Json -> String -> Bool
boolInput input key = case lookupField key input of
  Just (JBool True) -> True
  _ -> False

jsonOrNull :: Json -> String -> Json
jsonOrNull input key = maybe JNull id (lookupField key input)

maybeNullInput :: Json -> String -> Maybe Json
maybeNullInput input key = case lookupField key input of
  Nothing -> Nothing
  Just JNull -> Nothing
  Just value -> Just value

executeVectorCase :: Json -> Json
executeVectorCase item =
  let op = maybe "" id (stringField "op" item)
      input = maybe (JObject []) id (lookupField "input" item)
  in case executeOp op input of
      Left errorValue -> JObject
        [ ("ok", JBool False)
        , ("code", JString (correlationErrorCode errorValue))
        ]
      Right result -> JObject [("ok", JBool True), ("result", result)]

executeOp :: String -> Json -> Either CorrelationError Json
executeOp op input
  | op == "validate" =
      let snapshot = jsonOrNull input "snapshot"
      in if boolInput input "untrusted"
          then C.validateSnapshotUntrusted snapshot
          else C.validateSnapshot snapshot
  | op == "start_run" =
      C.startRun (maybeNullInput input "parent")
        (jsonOrNull input "run_id")
        (jsonOrNull input "session_id")
        (jsonOrNull input "host")
  | op == "start_action" =
      C.startAction (jsonOrNull input "snapshot") (jsonOrNull input "action_id")
  | op == "start_attempt" =
      C.startAttempt (jsonOrNull input "snapshot") (jsonOrNull input "attempt_id")
  | op == "authorize_retry" = C.authorizeRetry input
  | op == "resume_run" =
      C.resumeRun (jsonOrNull input "previous")
        (jsonOrNull input "new_run_id")
        (maybeNullInput input "checkpoint_ref")
        (maybe (JString "resume-of") id (lookupField "relation" input))
        (maybeNullInput input "host_scope_ref")
  | op == "add_causal_link" =
      C.addCausalLink (jsonOrNull input "snapshot") (jsonOrNull input "link")
        (boolInput input "untrusted")
  | op == "add_domain_ref" =
      C.addDomainRef (jsonOrNull input "snapshot") (jsonOrNull input "ref")
        (boolInput input "untrusted")
  | op == "resolve_context" =
      C.resolveContext (maybeNullInput input "explicit")
        (maybeNullInput input "ambient")
        (boolInput input "untrusted_explicit")
  | op == "project" =
      C.project (jsonOrNull input "snapshot")
        (boolInput input "include_scope_ref")
        (boolInput input "include_domain_refs")
  | op == "validate_traceparent" = C.validateTraceparent input
  | op == "format_traceparent" =
      C.formatTraceparent (jsonOrNull input "trace_id") (jsonOrNull input "span_id")
        (maybe (JString "01") id (lookupField "flags" input))
  | op == "validate_tracestate" = C.validateTracestate input
  | op == "encode_observation" =
      C.encodeObservation (jsonOrNull input "trace_id") (jsonOrNull input "span_id")
        (maybe (JString "01") id (lookupField "flags" input))
        (jsonOrNull input "tracestate") (jsonOrNull input "traceparent")
  | op == "decode_observation" = C.decodeObservation input
  | op == "encode_envelope" = C.encodeEnvelope (jsonOrNull input "snapshot")
  | op == "decode_envelope" = C.decodeEnvelope input
  | op == "encode_worker" = do
      encoded <- C.encodeWorker (jsonOrNull input "snapshot")
      Right (JString encoded)
  | op == "decode_worker" = C.decodeWorker (jsonOrNull input "payload")
  | op == "encode_mcp_meta" = C.encodeMcpMeta (jsonOrNull input "snapshot")
  | op == "decode_mcp_meta" = C.decodeMcpMeta input
  | op == "adopt_worker_context" =
      C.adoptWorkerContext (jsonOrNull input "payload") (jsonOrNull input "local_run_id")
        (jsonOrNull input "session_id") (jsonOrNull input "host_scope_ref")
  | op == "adopt_mcp_context" =
      C.adoptMcpContext (jsonOrNull input "meta") (jsonOrNull input "local_run_id")
        (jsonOrNull input "session_id") (jsonOrNull input "host_scope_ref")
  | op == "map_ref" =
      C.mapRef (jsonOrNull input "product") (jsonOrNull input "kind")
        (jsonOrNull input "record") (boolInput input "trusted")
  | op == "map_nomivela_evidence" =
      C.mapNomivelaEvidence (jsonOrNull input "record")
  | op == "map_eidovela_context" =
      C.mapEidovelaContext (jsonOrNull input "record") (jsonOrNull input "profile")
  | op == "map_symbivela_record" =
      C.mapSymbivelaRecord (jsonOrNull input "record")
  | op == "map_rheovela_record" =
      C.mapRheovelaRecord (jsonOrNull input "record")
  | op == "map_aegivela_record" =
      C.mapAegivelaRecord (jsonOrNull input "record")
  | op == "map_harmovela_envelope" =
      C.mapHarmovelaEnvelope (jsonOrNull input "record")
  | op == "map_ontovela_assertion" =
      C.mapOntovelaAssertion (jsonOrNull input "record")
  | op == "map_ontovela_effect" =
      C.mapOntovelaEffect (jsonOrNull input "record")
  | op == "map_kelivela_record" =
      C.mapKelivelaRecord (jsonOrNull input "record")
  | otherwise = Left (CorrelationError "AGENT_CORRELATION_INVALID" ("unknown vector op: " ++ op))
