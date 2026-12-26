module Spec04Configuration (runSpec04Configuration) where

import Control.Monad (forM_, unless)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isPrefixOf)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.FilePath ((</>))

import qualified Praxo.Agent as A
import qualified Praxo.Contract04.Config as C
import Praxo.Contract04.Lifecycle
import Praxo.Contract04.Schema (ConfigDiagnostic(..), configDiagnosticPair)
import Praxo.Contract04.Types
import qualified Praxo.PortableConfig as PC
import Praxo.Json (Json(..), asArray, asString, encodeJson, field, parseJson)

import Spec04Support

runSpec04Configuration :: IO ()
runSpec04Configuration = do
    manifestResults <- manifestSuite
    scenarioCount <- scenarioSuite
    legacyIsolation
    putStrLn ("SPEC04 config manifest=40 scenarios=" ++ show scenarioCount
        ++ " manifest allow/deny runs=" ++ show (snd manifestResults)
        ++ " legacy-isolation=1 passed")

noEffectTool04 :: IORef Int -> ToolBinding04
noEffectTool04 effectsRef = ToolBinding04
    { tool04Invoke = \_ -> do
        modifyIORef' effectsRef (+ 1)
        pure (Right (JString "ok"))
    }

genericInstaller04 :: ExtensionInstaller04
genericInstaller04 = ExtensionInstaller04
    { extension04Plan = \identifier config -> pure (ExtensionPlan04 identifier config)
    , extension04Verify = \_ -> pure True
    , extension04Install = \plan -> pure (InstalledExtension04 (extension04PlanId plan))
    , extension04Activate = \_ -> pure ()
    , extension04Cleanup = \_ -> pure ()
    }

defaultBindings04 :: ModelBinding04 -> Policy04 -> ToolBinding04 -> ConfigBindings04
defaultBindings04 model policy tool = ConfigBindings04
    { binding04Model = \_ _ _ -> pure (Right model)
    , binding04Tool = \_ _ -> pure (Right tool)
    , binding04Policy = Just (\_ -> pure (Right policy))
    , binding04Capabilities = ["final-tool-reauthorization"]
    , binding04McpPlanner = Just (\identifier bindingName -> pure
        (McpLookupPresent (McpPlan04 (McpServerBinding04 identifier bindingName
            ["tools.list", "tools.call", "tools.read"]) Nothing)))
    , binding04McpServers = []
    , binding04SupportsExtension = Just (const True)
    , binding04ExtensionInstaller = Just genericInstaller04
    }

staticModel04 :: String -> ModelBinding04
staticModel04 content = ModelBinding04
    { model04Generate = \_ -> pure (Right (A.Response content [] 0 0))
    , model04GenerateStream = Nothing
    }

parseJsonText04 :: String -> Either String Json
parseJsonText04 = parseJson

textToBytes04 :: String -> BS.ByteString
textToBytes04 = TE.encodeUtf8 . T.pack

manifestSuite :: IO (Int, Int)
manifestSuite = do
    manifest <- configManifestFixture
    countRef <- newIORef (0 :: Int)
    behavioralRef <- newIORef (0 :: Int)
    requiredPairsRef <- newIORef ([] :: [String])
    observedPairsRef <- newIORef ([] :: [String])
    forM_ (asArray (field "cases" manifest)) $ \item -> do
        let file = asString (field "file" item)
            allowNoPolicy = case field "hostAllowNoPolicy" item of
                JBool value -> value
                _ -> False
            valid = case field "valid" item of
                JBool value -> value
                _ -> False
            options = defaultConfigAssemblyOptions04
                { assembly04HostAllowNoPolicy = allowNoPolicy }
        raw <- readSpec04Bytes ("portable-config" </> file)
        let promoted = promote04 raw
        effects <- newIORef (0 :: Int)
        let bindings = defaultBindings04 (staticModel04 "done") allowPolicy04 (noEffectTool04 effects)
        outcome <- assembleConfig04Bytes bindings options promoted
        case outcome of
            Right handle -> do
                assert04 ("manifest valid " ++ file) valid
                runOutcome <- runAssembly04 handle [] "go"
                assert04 ("manifest valid run " ++ file) (case runOutcome of
                    Right value -> A.runOutput value == "done"
                    Left _ -> False)
                _ <- closeAssembly04 handle
                behavioral <- manifestBehavioral promoted file
                modifyIORef' behavioralRef (+ behavioral)
            Left errorValue -> do
                assert04 ("manifest invalid " ++ file) (not valid)
                let diagnostics = assembly04PrimaryDiagnostics errorValue
                    pairs = map configDiagnosticPair diagnostics
                modifyIORef' observedPairsRef (++ pairs)
                forM_ (asArray (field "expect" item)) $ \expected -> do
                    let key = asString (field "stage" expected) ++ "/" ++ asString (field "code" expected)
                    modifyIORef' requiredPairsRef (++ [key])
                    assert04 ("manifest diagnostic " ++ file ++ " " ++ key) (key `elem` pairs)
        modifyIORef' countRef (+ 1)
    count <- readIORef countRef
    behavioral <- readIORef behavioralRef
    requiredPairs <- readIORef requiredPairsRef
    observedPairs <- readIORef observedPairsRef
    assert04 "manifest case count 40" (count == 40)
    forM_ requiredPairs $ \pair ->
        assert04 ("manifest observed pair " ++ pair) (pair `elem` observedPairs)
    pure (count, behavioral)

manifestBehavioral :: BS.ByteString -> String -> IO Int
manifestBehavioral promoted file =
    case TE.decodeUtf8' promoted of
        Left _ -> pure 0
        Right decoded -> case parseJsonText04 (T.unpack decoded) of
            Left _ -> pure 0
            Right document -> case allowedToolsForDocument04 document of
                [] -> pure 0
                allowedNames -> do
                    allowEffects <- newIORef (0 :: Int)
                    denyEffects <- newIORef (0 :: Int)
                    allowModel <- oneToolModel04 (head allowedNames) (JObject [("text", JString "hello")])
                    denyModel <- oneToolModel04 (head allowedNames) (JObject [("text", JString "hello")])
                    let allowBindings = defaultBindings04 (scriptModelBinding04 allowModel) allowPolicy04 (noEffectTool04 allowEffects)
                        denyBindings = defaultBindings04 (scriptModelBinding04 denyModel) denyToolsPolicy04 (noEffectTool04 denyEffects)
                    allowOutcome <- assembleConfig04Bytes allowBindings defaultConfigAssemblyOptions04 promoted
                    denyOutcome <- assembleConfig04Bytes denyBindings defaultConfigAssemblyOptions04 promoted
                    let runOne result effectsRef = case result of
                            Left _ -> fail ("manifest behavioral assembly failed " ++ file)
                            Right handle -> do
                                outcome <- runAssembly04 handle [] "go"
                                _ <- closeAssembly04 handle
                                count <- readIORef effectsRef
                                pure (outcome, count)
                    (allowRun, allowCount) <- runOne allowOutcome allowEffects
                    (denyRun, denyCount) <- runOne denyOutcome denyEffects
                    assert04 ("manifest behavioral allow " ++ file)
                        (case allowRun of Right value -> A.runOutput value == "done" && allowCount == 1; Left _ -> False)
                    assert04 ("manifest behavioral deny " ++ file)
                        (case denyRun of
                            Left err -> A.errorCode err == "AGENT_POLICY_DENIED" && denyCount == 0
                            Right _ -> False)
                    pure 2

scriptModelBinding04 :: ScriptModel04 -> ModelBinding04
scriptModelBinding04 model = ModelBinding04
    { model04Generate = runScriptModel04 model
    , model04GenerateStream = Nothing
    }

allowedToolsForDocument04 :: Json -> [String]
allowedToolsForDocument04 document =
    let agent = field "agent" document
        declared = [ asString (field "name" item) | item <- asArray (field "tools" agent) ]
        governance = field "governance" agent
        scope = field "toolScope" governance
        mode = asString (field "mode" scope)
    in case mode of
        "named" -> jsonStringArray04 (field "names" scope)
        "all-registered" -> declared
        _ -> []

scenarioSuite :: IO Int
scenarioSuite = do
    fixture <- configurationFixture
    countRef <- newIORef (0 :: Int)
    forM_ (asArray (field "cases" fixture)) $ \item -> do
        effects <- newIORef (0 :: Int)
        let document = field "document" fixture
            server0 = head (asArray (field "mcpServers" document))
            server1 = applyScenarioPatches item server0
            document1 = setJsonField04 "mcpServers" (JArray [server1]) document
            bindingObj = field "binding" fixture
            bindingId = asString (field "id" bindingObj)
            bindingValue = asString (field "binding" bindingObj)
            bindingCaps = jsonStringArray04 (field "capabilities" bindingObj)
            mode = asString (field "bindings" item)
            planner _ _ = pure $ case mode of
                "absent" -> McpLookupAbsent
                _ -> McpLookupPresent (McpPlan04
                    (McpServerBinding04 bindingId
                        (if mode == "mismatched" then "mcp.other.v1" else bindingValue)
                        (if mode == "missing-capability" then ["tools.list"] else bindingCaps))
                    Nothing)
            capabilities = case field "hostCapabilities" item of
                JArray _ -> jsonStringArray04 (field "hostCapabilities" item)
                _ -> ["final-tool-reauthorization"]
            installedContract = case field "installedContract" item of
                JString value -> Just value
                _ -> Nothing
            baseBindings = defaultBindings04 (staticModel04 "done") allowPolicy04 (noEffectTool04 effects)
            scenarioBindings = baseBindings
                { binding04Capabilities = capabilities
                , binding04McpPlanner = Just planner
                , binding04ExtensionInstaller = Nothing
                , binding04SupportsExtension = Just (const False)
                }
            options = defaultConfigAssemblyOptions04
                { assembly04InstalledContract = installedContract }
        outcome <- case encodeJson document1 of
            Left detail -> fail ("scenario encode failed: " ++ detail)
            Right text -> assembleConfig04Text scenarioBindings options text
        (decision, skipped) <- case outcome of
            Right handle -> do
                let skippedNames = report04SkippedMcpServers (assembly04Report handle)
                _ <- closeAssembly04 handle
                pure ("accepted", skippedNames)
            Left errorValue -> do
                let code = case assembly04PrimaryDiagnostics errorValue of
                        first:_ -> configDiagnosticCode first
                        [] -> ""
                    decisionValue = case code of
                        "CONFIG_SCHEMA_INVALID" -> "schema-denied"
                        "CONFIG_CONTRACT_UNSUPPORTED" -> "contract-denied"
                        "CONFIG_CAPABILITY_UNSUPPORTED" -> "capability-denied"
                        _ -> "binding-denied"
                pure (decisionValue, [])
        let expected = field "expect" item
        assert04 (asString (field "id" item) ++ " decision")
            (decision == asString (field "decision" expected))
        assert04 (asString (field "id" item) ++ " skipped")
            (skipped == jsonStringArray04 (field "skipped" expected))
        modifyIORef' countRef (+ 1)
    count <- readIORef countRef
    assert04 "configuration scenario count 8" (count == 8)
    pure count

applyScenarioPatches :: Json -> Json -> Json
applyScenarioPatches item server =
    let withRequired = case field "required" item of
            JNull -> server
            value -> setJsonField04 "required" value server
    in case field "inlineCommand" item of
        JNull -> withRequired
        value -> setJsonField04 "command" value withRequired

setJsonField04 :: String -> Json -> Json -> Json
setJsonField04 key value (JObject fields) =
    if any ((== key) . fst) fields
        then JObject [ if existing == key then (key, value) else (existing, item) | (existing, item) <- fields ]
        else JObject (fields ++ [(key, value)])
setJsonField04 _ _ other = other

legacyIsolation :: IO ()
legacyIsolation = do
    let newText = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\",\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.read.v1\"},\"toolScope\":{\"mode\":\"all-registered\"}}}}"
        oldText = replaceText "0.4.0" "0.3.0" newText
    let oldDiagnostics = PC.validate False oldText
    assert04 "legacy loader accepts 0.3.0 diagnostics" (null oldDiagnostics)
    case PC.load False oldText of
        Left diagnostics -> fail ("legacy loader rejected 0.3.0: " ++ show (map PC.diagnosticCode diagnostics))
        Right _ -> pure ()
    case PC.load False newText of
        Left diagnostics -> assert04 "legacy loader rejects 0.4.0 code"
            (any ((== "CONFIG_CONTRACT_UNSUPPORTED") . PC.diagnosticCode) diagnostics)
        Right _ -> fail "legacy loader accepted 0.4.0"
    let newBytes = textToBytes04 newText
        oldBytes = textToBytes04 oldText
    assert04 "new loader accepts 0.4.0 diagnostics" (null (C.validateConfig04Bytes False newBytes))
    case C.loadConfig04Bytes False newBytes of
        Left diagnostics -> fail ("new loader rejected 0.4.0: " ++ show (map configDiagnosticCode diagnostics))
        Right _ -> pure ()
    case C.loadConfig04Bytes False oldBytes of
        Left diagnostics -> assert04 "new loader rejects 0.3.0"
            (any ((== "CONFIG_CONTRACT_UNSUPPORTED") . configDiagnosticCode) diagnostics)
        Right _ -> fail "new loader accepted 0.3.0"

replaceText :: String -> String -> String -> String
replaceText needle replacement input = go input
  where
    go remaining =
        let (prefix, suffix) = breakOn needle remaining
        in if null suffix then prefix else prefix ++ replacement ++ go (drop (length needle) suffix)
    breakOn patternText haystack
        | null patternText = (haystack, "")
        | patternText `isPrefixOf` haystack = ("", haystack)
        | otherwise = case haystack of
            [] -> ([], [])
            first:rest -> let (before, after) = breakOn patternText rest
                          in (first:before, after)
