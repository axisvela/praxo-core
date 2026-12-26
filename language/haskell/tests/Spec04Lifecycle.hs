module Spec04Lifecycle (runSpec04Lifecycle) where

import Control.Concurrent (threadDelay)
import Control.Exception (throwIO)
import Control.Monad (forM_, unless)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE

import qualified Praxo.Agent as A
import qualified Praxo.Contract04.Config as C
import Praxo.Contract04.Lifecycle
import Praxo.Contract04.Schema (ConfigDiagnostic(..))
import Praxo.Contract04.Types
import Praxo.Json (Json(..), asArray, asString, encodeJson, field, parseJson)

import Spec04Support

runSpec04Lifecycle :: IO ()
runSpec04Lifecycle = do
    partialOpenRollback
    extensionActivationFailure
    unsupportedExtensionPreflight
    borrowedResourcesAndRevision
    boundedOpenTimeout
    boundedTeardown
    toolIdentitySnapshot
    strictNumericValidation
    putStrLn "SPEC04 config lifecycle/strictness tests=8 passed"

minimalDocument04 :: Json
minimalDocument04 = case parseJson minimalText04 of
    Right value -> value
    Left problem -> error ("minimal config fixture invalid: " ++ problem)

minimalText04 :: String
minimalText04 = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\",\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.read.v1\"},\"toolScope\":{\"mode\":\"all-registered\"}}}}"

putField04 :: String -> Json -> Json -> Json
putField04 key value (JObject fields) =
    if any ((== key) . fst) fields
        then JObject [ if existing == key then (key, value) else (existing, item) | (existing, item) <- fields ]
        else JObject (fields ++ [(key, value)])
putField04 _ _ other = other

withServers04 :: [String] -> Json
withServers04 identifiers =
    putField04 "mcpServers" (JArray (map server identifiers)) minimalDocument04
  where
    server identifier = JObject
        [ ("id", JString (identifier ++ ".v1"))
        , ("binding", JString ("mcp." ++ identifier ++ ".v1"))
        , ("transport", JString "host-bound")
        , ("capabilities", JArray [JString "tools.list", JString "tools.call"])
        ]

withExtension04 :: String -> Json -> Json
withExtension04 identifier document =
    putField04 "extensions" (JArray [JObject [("id", JString identifier)]]) document

withTools04 :: [String] -> Json
withTools04 names =
    let agent = field "agent" minimalDocument04
        tools = JArray [ JObject [("name", JString name), ("binding", JString ("tool." ++ name ++ ".v1"))] | name <- names ]
        updatedAgent = putField04 "tools" tools agent
    in putField04 "agent" updatedAgent minimalDocument04

documentBytes04 :: Json -> BS.ByteString
documentBytes04 document = case encodeJson document of
    Left detail -> error ("encode document failed: " ++ detail)
    Right text -> TE.encodeUtf8 (T.pack text)

mcpPlan04 :: EventLog04 -> String -> Bool -> Bool -> McpPlan04
mcpPlan04 log identifier failOpen closeFail = McpPlan04
    { mcp04PlanBinding = McpServerBinding04 (identifier ++ ".v1") ("mcp." ++ identifier ++ ".v1")
        ["tools.list", "tools.call"]
    , mcp04PlanOpen = Just $ do
        events <- emitEventLog04 log ("open:" ++ identifier)
        _ <- pure events
        if failOpen
            then pure (Left (McpOpenFailure04
                (Just (resource identifier closeFail)) "open failed"))
            else pure (Right (resource identifier closeFail))
    }
  where
    resource label shouldFail = McpResource04 label $ do
        _ <- emitEventLog04 log ("close:" ++ label)
        if shouldFail then throwIO (userError "close failed") else pure ()

latePlan04 :: EventLog04 -> McpPlan04
latePlan04 log = McpPlan04
    { mcp04PlanBinding = McpServerBinding04 "a.v1" "mcp.a.v1" ["tools.list", "tools.call"]
    , mcp04PlanOpen = Just $ do
        threadDelay 40000
        pure (Right (McpResource04 "late" (emitEventLog04 log "late-close:late" >> pure ())))
    }

slowClosePlan04 :: EventLog04 -> McpPlan04
slowClosePlan04 log = McpPlan04
    { mcp04PlanBinding = McpServerBinding04 "a.v1" "mcp.a.v1" ["tools.list", "tools.call"]
    , mcp04PlanOpen = Just (pure (Right (McpResource04 "a" slowClose)))
    }
  where
    slowClose = do
        _ <- emitEventLog04 log "close"
        threadDelay 40000

borrowedPlan04 :: McpPlan04
borrowedPlan04 = McpPlan04
    { mcp04PlanBinding = McpServerBinding04 "b.v1" "mcp.b.v1" ["tools.list", "tools.call"]
    , mcp04PlanOpen = Nothing
    }

installer04 :: EventLog04 -> Bool -> Bool -> ExtensionInstaller04
installer04 log failActivate failCleanup = ExtensionInstaller04
    { extension04Plan = \identifier config -> do
        _ <- emitEventLog04 log ("plan:" ++ identifier)
        pure (ExtensionPlan04 identifier config)
    , extension04Verify = \_ -> do
        _ <- emitEventLog04 log "verify:middleware.test.v1"
        pure True
    , extension04Install = \plan -> do
        _ <- emitEventLog04 log ("install:" ++ extension04PlanId plan)
        pure (InstalledExtension04 (extension04PlanId plan))
    , extension04Activate = \installed -> do
        _ <- emitEventLog04 log ("activate:" ++ extension04InstalledId installed)
        if failActivate then throwIO (userError "activation failed") else pure ()
    , extension04Cleanup = \installed -> do
        _ <- emitEventLog04 log ("cleanup:" ++ extension04InstalledId installed)
        if failCleanup then throwIO (userError "cleanup failed") else pure ()
    }

staticModelBinding04 :: ModelBinding04
staticModelBinding04 = ModelBinding04
    { model04Generate = \_ -> pure (Right (A.Response "done" [] 0 0))
    , model04GenerateStream = Nothing
    }

scriptModelBinding04 :: ScriptModel04 -> ModelBinding04
scriptModelBinding04 model = ModelBinding04
    { model04Generate = runScriptModel04 model
    , model04GenerateStream = Nothing
    }

noopToolBinding04 :: ToolBinding04
noopToolBinding04 = ToolBinding04 { tool04Invoke = \_ -> pure (Right (JString "ok")) }

lifecycleBindings04
    :: ModelBinding04
    -> [McpPlan04]
    -> Maybe ExtensionInstaller04
    -> Maybe (String -> Bool)
    -> ConfigBindings04
lifecycleBindings04 model plans installer supportedExtensions = ConfigBindings04
    { binding04Model = \_ _ _ -> pure (Right model)
    , binding04Tool = \_ _ -> pure (Right noopToolBinding04)
    , binding04Policy = Just (\_ -> pure (Right allowPolicy04))
    , binding04Capabilities = ["final-tool-reauthorization"]
    , binding04McpPlanner = Just (\identifier bindingName -> pure $
        case [ plan | plan <- plans, mcp04Binding (mcp04PlanBinding plan) == bindingName
                                           || mcp04Id (mcp04PlanBinding plan) == identifier ] of
            [] -> McpLookupAbsent
            plan:_ -> McpLookupPresent plan)
    , binding04McpServers = []
    , binding04SupportsExtension = supportedExtensions
    , binding04ExtensionInstaller = installer
    }

assembleJson04 :: ConfigBindings04 -> ConfigAssemblyOptions04 -> Json -> IO (Either AssemblyError04 AssemblyHandle04)
assembleJson04 bindings options document =
    assembleConfig04Bytes bindings options (documentBytes04 document)

partialOpenRollback :: IO ()
partialOpenRollback = do
    log <- newEventLog04
    let plans =
            [ mcpPlan04 log "a" False False
            , mcpPlan04 log "b" True True
            ]
        bindings = lifecycleBindings04 staticModelBinding04 plans Nothing Nothing
    outcome <- assembleJson04 bindings defaultConfigAssemblyOptions04 (withServers04 ["a", "b"])
    case outcome of
        Right _ -> fail "partial assembly unexpectedly succeeded"
        Left errorValue -> do
            let primary = assembly04PrimaryDiagnostics errorValue
                cleanup = assembly04CleanupDiagnostics errorValue
            assert04 "partial rollback primary code" (any ((== "CONFIG_BINDING_UNRESOLVED") . configDiagnosticCodeOf) primary)
            assert04 "partial rollback cleanup failed" (any ((== "CONFIG_CLEANUP_FAILED") . configDiagnosticCodeOf) cleanup)
    events <- eventLogItems04 log
    assert04 "partial rollback event order" (events == ["open:a", "open:b", "close:b", "close:a"])
  where
    configDiagnosticCodeOf = configDiagnosticCode

extensionActivationFailure :: IO ()
extensionActivationFailure = do
    log <- newEventLog04
    let plans = [mcpPlan04 log "a" False False, mcpPlan04 log "b" False False]
        installer = installer04 log True False
        document = withExtension04 "middleware.test.v1" (withServers04 ["a", "b"])
        bindings = lifecycleBindings04 staticModelBinding04 plans (Just installer) (Just (const True))
    outcome <- assembleJson04 bindings defaultConfigAssemblyOptions04 document
    case outcome of
        Right _ -> fail "extension activation failure unexpectedly succeeded"
        Left errorValue ->
            assert04 "extension activation primary code"
                (any ((== "CONFIG_EXTENSION_UNRESOLVED") . configDiagnosticCode) (assembly04PrimaryDiagnostics errorValue))
    events <- eventLogItems04 log
    let expected = [ "plan:middleware.test.v1", "verify:middleware.test.v1"
                   , "open:a", "open:b", "install:middleware.test.v1"
                   , "activate:middleware.test.v1", "cleanup:middleware.test.v1"
                   , "close:b", "close:a" ]
    assert04 ("extension activation event order " ++ show events) (events == expected)

unsupportedExtensionPreflight :: IO ()
unsupportedExtensionPreflight = do
    log <- newEventLog04
    let plans = [mcpPlan04 log "a" False False, mcpPlan04 log "b" False False]
        installer = installer04 log False False
        document = withExtension04 "middleware.test.v1" (withServers04 ["a", "b"])
        bindings = lifecycleBindings04 staticModelBinding04 plans (Just installer) (Just (const False))
    outcome <- assembleJson04 bindings defaultConfigAssemblyOptions04 document
    case outcome of
        Right _ -> fail "unsupported extension not rejected"
        Left errorValue ->
            assert04 "unsupported extension primary code"
                (any ((== "CONFIG_EXTENSION_UNSUPPORTED") . configDiagnosticCode) (assembly04PrimaryDiagnostics errorValue))
    events <- eventLogItems04 log
    assert04 "unsupported extension opens no transports" (null events)

borrowedResourcesAndRevision :: IO ()
borrowedResourcesAndRevision = do
    log <- newEventLog04
    let plans = [mcpPlan04 log "a" False False, borrowedPlan04]
        document = withServers04 ["a", "b"]
        bindings = lifecycleBindings04 staticModelBinding04 plans Nothing Nothing
    outcome <- assembleJson04 bindings defaultConfigAssemblyOptions04 document
    case outcome of
        Left errorValue -> fail ("successful assembly failed: " ++ show (map configDiagnosticCode (assembly04PrimaryDiagnostics errorValue)))
        Right handle -> do
            assert04 "revision pinned" (length (assembly04Revision handle) == 64)
            assert04 "definition digest pinned" (length (assembly04DefinitionDigest handle) == 64)
            runOutcome <- runAssembly04 handle [] "go"
            assert04 "assembly runs" (case runOutcome of Right value -> A.runOutput value == "done"; Left _ -> False)
            _ <- closeAssembly04 handle
            _ <- closeAssembly04 handle
            _ <- closeAssembly04 handle
            closedRun <- runAssembly04 handle [] "go"
            assert04 "released handle cannot run" (case closedRun of
                Left err -> A.errorCode err == "AGENT_INVALID_OPTIONS"
                Right _ -> False)
    events <- eventLogItems04 log
    assert04 "borrowed untouched and repeated release once" (events == ["open:a", "close:a"])
    mcpLog <- newEventLog04
    discoveredModel <- oneToolModel04 "mcp.discovered" (JObject [])
    let discoveredPlans = [mcpPlan04 mcpLog "a" False False]
        discoveredBindings = lifecycleBindings04 (scriptModelBinding04 discoveredModel) discoveredPlans Nothing Nothing
    discoveredOutcome <- assembleJson04 discoveredBindings defaultConfigAssemblyOptions04 (withServers04 ["a"])
    case discoveredOutcome of
        Left errorValue -> fail ("MCP discovered authority assembly failed: " ++ show (assembly04PrimaryDiagnostics errorValue))
        Right discoveredHandle -> do
            denied <- runAssembly04 discoveredHandle [] "go"
            assert04 "MCP declaration grants no tool authority" (case denied of
                Left err -> A.errorCode err == "AGENT_TOOL_NOT_ALLOWED"
                Right _ -> False)
            _ <- closeAssembly04 discoveredHandle
            pure ()

boundedOpenTimeout :: IO ()
boundedOpenTimeout = do
    log <- newEventLog04
    let plans = [latePlan04 log]
        document = withServers04 ["a"]
        bindings = lifecycleBindings04 staticModelBinding04 plans Nothing Nothing
        options = defaultConfigAssemblyOptions04
            { assembly04OpenTimeoutMicros = 5000
            , assembly04CleanupTimeoutMicros = 5000
            }
    outcome <- assembleJson04 bindings options document
    case outcome of
        Right _ -> fail "timed out open unexpectedly succeeded"
        Left errorValue -> do
            assert04 "open timeout primary"
                (any ((== "CONFIG_BINDING_UNRESOLVED") . configDiagnosticCode) (assembly04PrimaryDiagnostics errorValue))
            assert04 "open timeout incomplete cleanup"
                (any ((== "CONFIG_CLEANUP_INCOMPLETE") . configDiagnosticCode) (assembly04CleanupDiagnostics errorValue))
    threadDelay 90000
    events <- eventLogItems04 log
    assert04 ("late owned resource reaped once " ++ show events) (events == ["late-close:late"])

boundedTeardown :: IO ()
boundedTeardown = do
    log <- newEventLog04
    let plans = [slowClosePlan04 log]
        document = withServers04 ["a"]
        bindings = lifecycleBindings04 staticModelBinding04 plans Nothing Nothing
        options = defaultConfigAssemblyOptions04
            { assembly04OpenTimeoutMicros = 1000000
            , assembly04CleanupTimeoutMicros = 5000
            }
    outcome <- assembleJson04 bindings options document
    case outcome of
        Left errorValue -> fail ("bounded teardown assembly failed: " ++ show (map configDiagnosticCode (assembly04PrimaryDiagnostics errorValue)))
        Right handle -> do
            diagnostics1 <- closeAssembly04 handle
            assert04 "bounded teardown diagnostics"
                (any ((== "CONFIG_CLEANUP_INCOMPLETE") . configDiagnosticCode) diagnostics1)
            _ <- closeAssembly04 handle
            threadDelay 90000
            events <- eventLogItems04 log
            assert04 ("timed out close never duplicated " ++ show events) (events == ["close"])

toolIdentitySnapshot :: IO ()
toolIdentitySnapshot = do
    original <- newIORef (0 :: Int)
    replaced <- newIORef (0 :: Int)
    selected <- newIORef (ToolBinding04 { tool04Invoke = \_ -> modifyIORef' original (+ 1) >> pure (Right (JString "old")) })
    let bindings = (lifecycleBindings04 staticModelBinding04 [] Nothing Nothing)
            { binding04Tool = \_ _ -> do
                tool <- readIORef selected
                pure (Right tool)
            }
        document = withTools04 ["read"]
    model <- oneToolModel04 "read" (JObject [])
    let runBindings = (lifecycleBindings04 (scriptModelBinding04 model) [] Nothing Nothing)
            { binding04Tool = \_ _ -> readIORef selected >>= \tool -> pure (Right tool)
            }
    outcome <- assembleJson04 runBindings defaultConfigAssemblyOptions04 document
    case outcome of
        Left errorValue -> fail ("tool identity assembly failed: " ++ show (map configDiagnosticCode (assembly04PrimaryDiagnostics errorValue)))
        Right handle -> do
            writeIORef selected (ToolBinding04 { tool04Invoke = \_ -> modifyIORef' replaced (+ 1) >> pure (Right (JString "new")) })
            runOutcome <- runAssembly04 handle [] "go"
            assert04 "tool identity run" (case runOutcome of Right value -> A.runOutput value == "done"; Left _ -> False)
            _ <- closeAssembly04 handle
            pure ()
    originalCount <- readIORef original
    replacedCount <- readIORef replaced
    assert04 "assembly-time tool identity snapshot" (originalCount == 1 && replacedCount == 0)
    _ <- pure bindings
    pure ()

strictNumericValidation :: IO ()
strictNumericValidation = do
    forM_ ["maxSteps", "timeoutMs"] $ \fieldName ->
        forM_ ["true", "0", "-1", "1.5", "2147483648"] $ \token -> do
            let raw = if fieldName == "maxSteps"
                    then replaceFirst04 "\"governance\":" ("\"limits\":{\"maxSteps\":" ++ token ++ "},\"governance\":") minimalText04
                    else replaceFirst04 "\"adapter\":" ("\"timeoutMs\":" ++ token ++ ",\"adapter\":") minimalText04
                diagnostics = C.validateConfig04Text False raw
            assert04 ("strict numeric " ++ fieldName ++ "/" ++ token)
                (any ((== "CONFIG_SCHEMA_INVALID") . configDiagnosticCode) diagnostics)
    forM_ ["NaN", "Infinity", "-Infinity", "1e999", "999999999999999999999999"] $ \token -> do
        let injected = "\"extensions\":[{\"id\":\"middleware.test.v1\",\"config\":{\"nested\":[" ++ token ++ "]}}],\"agent\":"
            raw = replaceFirst04 "\"agent\":" injected minimalText04
            diagnostics = C.validateConfig04Text False raw
        assert04 ("nested invalid numeric token " ++ token)
            (any ((== "CONFIG_JSON_INVALID") . configDiagnosticCode) diagnostics)
    let oversized = replicate (1048576) ' ' ++ " "
        oversizedDiagnostics = C.validateConfig04Text False oversized
    assert04 "bounded UTF-8 input"
        (any ((== "CONFIG_JSON_TOO_LARGE") . configDiagnosticCode) oversizedDiagnostics)

replaceFirst04 :: String -> String -> String -> String
replaceFirst04 needle replacement input = go input
  where
    go remaining =
        let (prefix, suffix) = breakOn needle remaining
        in if null suffix then prefix else prefix ++ replacement ++ drop (length needle) suffix
    breakOn patternText haystack
        | null patternText = (haystack, "")
        | patternText `isPrefixOf04` haystack = ("", haystack)
        | otherwise = case haystack of
            [] -> ([], [])
            first:rest -> let (before, after) = breakOn patternText rest
                          in (first:before, after)
    isPrefixOf04 [] _ = True
    isPrefixOf04 _ [] = False
    isPrefixOf04 (a:as) (b:bs) = a == b && isPrefixOf04 as bs

_unusedLifecycleImports :: (String -> Bool, Bool)
_unusedLifecycleImports = (isInfixOf "", True)
