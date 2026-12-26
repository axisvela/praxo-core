{-# LANGUAGE ScopedTypeVariables #-}
module Praxo.Contract04.Lifecycle
  ( assembleConfig04Bytes
  , assembleConfig04Text
  , runAssembly04
  , closeAssembly04
  ) where

import Control.Concurrent (MVar, forkIO, newEmptyMVar, putMVar, readMVar, takeMVar)
import Control.Exception (Exception, SomeException, fromException, throwIO, try)
import Control.Monad (forM, forM_, unless, when)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (nub, sort)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import Data.Ratio (denominator, numerator)
import qualified Data.ByteString as BS
import System.Timeout (timeout)

import qualified Praxo.Agent as A
import Praxo.Contract04.Config
import Praxo.Contract04.Hash
import Praxo.Contract04.Json
import Praxo.Contract04.Schema
import Praxo.Contract04.Types
import Praxo.Json (Json(..), encodeJson)

data CleanupTimeoutException = CleanupTimeoutException deriving (Eq, Show)
instance Exception CleanupTimeoutException

data LifetimeEntry = LifetimeEntry
  { lifetimeEntryPath :: [String]
  , lifetimeEntryClose :: IO ()
  }

data Lifetime = Lifetime (IORef [LifetimeEntry]) (IORef (Maybe [ConfigDiagnostic]))

data LeaseState = LeaseState
  { leaseOpenFinished :: Bool
  , leaseOpenFailed :: Bool
  , leaseReleaseRequested :: Bool
  , leaseCloseStarted :: Bool
  , leaseCloseAction :: Maybe (IO ())
  , leaseCloseError :: Maybe SomeException
  }

data Lease = Lease (IORef LeaseState, MVar (), Int)

newtype Build a = Build { unBuild :: IO (Either [ConfigDiagnostic] a) }

instance Functor Build where
  fmap f (Build action) = Build (fmap (fmap f) action)

instance Applicative Build where
  pure = Build . pure . Right
  Build left <*> Build right = Build $ do
    leftOutcome <- left
    case leftOutcome of
      Left diagnostics -> pure (Left diagnostics)
      Right function -> fmap (fmap function) right

instance Monad Build where
  Build action >>= next = Build $ do
    outcome <- action
    case outcome of
      Left diagnostics -> pure (Left diagnostics)
      Right value -> unBuild (next value)

liftIO04 :: IO a -> Build a
liftIO04 action = Build (fmap Right action)

throwBuild04 :: ConfigDiagnostic -> Build a
throwBuild04 item = Build (pure (Left [item]))

newLifetime :: IO Lifetime
newLifetime = Lifetime <$> newIORef [] <*> newIORef Nothing

addLifetimeEntry :: Lifetime -> [String] -> IO () -> IO ()
addLifetimeEntry (Lifetime entriesRef _) path closer =
    modifyIORef' entriesRef (\entries -> entries ++ [LifetimeEntry path closer])

releaseLifetime :: ConfigAssemblyOptions04 -> Lifetime -> IO [ConfigDiagnostic]
releaseLifetime options (Lifetime entriesRef cacheRef) = do
    cached <- readIORef cacheRef
    case cached of
        Just diagnostics -> pure diagnostics
        Nothing -> do
            entries <- readIORef entriesRef
            diagnostics <- concat <$> mapM cleanupEntry (reverse entries)
            writeIORef cacheRef (Just diagnostics)
            pure diagnostics
  where
    cleanupMicros = assembly04CleanupTimeoutMicros options
    cleanupEntry entry = do
        done <- newEmptyMVar
        _ <- forkIO $ do
            outcome <- try (lifetimeEntryClose entry) :: IO (Either SomeException ())
            putMVar done outcome
        waited <- timeout cleanupMicros (takeMVar done)
        pure $ case waited of
            Nothing -> [cleanupDiagnostic "CONFIG_CLEANUP_INCOMPLETE" (lifetimeEntryPath entry)]
            Just (Left exception) -> case fromException exception :: Maybe CleanupTimeoutException of
                Just _ -> [cleanupDiagnostic "CONFIG_CLEANUP_INCOMPLETE" (lifetimeEntryPath entry)]
                Nothing -> [cleanupDiagnostic "CONFIG_CLEANUP_FAILED" (lifetimeEntryPath entry)]
            Just (Right ()) -> []
    cleanupDiagnostic code path =
        ConfigDiagnostic "binding" code path "candidate resource cleanup did not complete successfully"

data PreflightPlan = PreflightPlan
  { planMcpEntries :: [([String], McpPlan04)]
  , planExtensions :: [ExtensionPlan04]
  , planInstaller :: Maybe ExtensionInstaller04
  , planTools :: Map.Map String ToolBinding04
  , planPolicy :: Maybe Policy04
  , planModel :: ModelBinding04
  , planMaxSteps :: Int
  , planScopeNames :: [String]
  }

emptyScopeSentinel04 :: String
emptyScopeSentinel04 = "\x01praxo.contract04.empty-scope"

bindingDiagnostic :: String -> [String] -> ConfigDiagnostic
bindingDiagnostic code path =
    bindingDiagnosticDetail code path "candidate preparation rejected the definition or host binding"

bindingDiagnosticDetail :: String -> [String] -> String -> ConfigDiagnostic
bindingDiagnosticDetail code path message =
    ConfigDiagnostic "binding" code path message

semanticDiagnostic04 :: String -> [String] -> String -> ConfigDiagnostic
semanticDiagnostic04 code path message = ConfigDiagnostic "semantics" code path message

checkCancelled04 :: ConfigAssemblyOptions04 -> IO Bool
checkCancelled04 options = case assembly04Cancelled options of
    Nothing -> pure False
    Just predicate -> do
        outcome <- try predicate :: IO (Either SomeException Bool)
        pure (either (const True) id outcome)

tryValue04 :: forall a. IO a -> IO (Either String a)
tryValue04 action = do
    outcome <- try action :: IO (Either SomeException a)
    pure (either (const (Left "exception")) Right outcome)

assembleConfig04Text :: ConfigBindings04 -> ConfigAssemblyOptions04 -> String -> IO (Either AssemblyError04 AssemblyHandle04)
assembleConfig04Text bindings options text =
    assembleConfig04Bytes bindings options (BS.pack (map (fromIntegral . fromEnum) text))

assembleConfig04Bytes :: ConfigBindings04 -> ConfigAssemblyOptions04 -> BS.ByteString -> IO (Either AssemblyError04 AssemblyHandle04)
assembleConfig04Bytes bindings options bytes
    | assembly04OpenTimeoutMicros options <= 0 || assembly04CleanupTimeoutMicros options <= 0 =
        pure (Left (AssemblyError04 [bindingDiagnosticDetail "CONFIG_BINDING_UNRESOLVED" [] "candidate preparation bounds are unavailable"] [] Nothing))
    | BS.length bytes > maxContract04InputBytes =
        pure (Left (AssemblyError04 [ConfigDiagnostic "parse" "CONFIG_JSON_TOO_LARGE" [] "configuration exceeds the input limit"] [] Nothing))
    | otherwise = do
        let revision = sha256HexBytes bytes
        lifetime <- newLifetime
        reportRef <- newIORef (AssemblyReport04 [] [] [] [] revision "")
        outcome <- try (unBuild (build bindings options bytes revision lifetime reportRef))
            :: IO (Either SomeException (Either [ConfigDiagnostic] AssemblyHandle04))
        case outcome of
            Right (Right handle) -> pure (Right handle)
            Right (Left diagnostics) -> do
                cleanup <- releaseLifetime options lifetime
                report <- readIORef reportRef
                pure (Left (AssemblyError04 diagnostics cleanup (Just report)))
            Left _ -> do
                cleanup <- releaseLifetime options lifetime
                report <- readIORef reportRef
                pure (Left (AssemblyError04
                    [bindingDiagnostic "CONFIG_ASSEMBLY_FAILED" ["agent"]]
                    cleanup (Just report)))

build
    :: ConfigBindings04
    -> ConfigAssemblyOptions04
    -> BS.ByteString
    -> String
    -> Lifetime
    -> IORef AssemblyReport04
    -> Build AssemblyHandle04
build bindings options bytes revision lifetime reportRef = do
    document <- case parseConfig04Bytes bytes of
        Left diagnostics -> case diagnostics of
            first: _ -> throwBuild04 first
            [] -> throwBuild04 (ConfigDiagnostic "parse" "CONFIG_JSON_INVALID" [] "configuration is not valid JSON")
        Right value -> pure value
    let allowNoPolicy = assembly04HostAllowNoPolicy options
        diagnostics = validateDocument04 allowNoPolicy document
    unless (null diagnostics) (Build (pure (Left diagnostics)))
    let expectedContract = fromMaybe config04SpecVersion (assembly04InstalledContract options)
    if expectedContract /= config04SpecVersion || configContractVersion document /= expectedContract
        then throwBuild04 (semanticDiagnostic04 "CONFIG_CONTRACT_UNSUPPORTED" ["contractVersion"]
            "execution contract is not supported by this implementation")
        else pure ()
    cancelled <- liftIO04 (checkCancelled04 options)
    when cancelled (throwBuild04 (bindingDiagnosticDetail "CONFIG_BINDING_UNRESOLVED" [] "candidate preparation cancelled"))
    plan <- liftIO04 (preflight bindings options document reportRef)
    case plan of
        Left diagnostics -> Build (pure (Left diagnostics))
        Right preflightPlan -> do
            forM_ (planMcpEntries preflightPlan) $ \(path, mcpPlan) ->
                case mcp04PlanOpen mcpPlan of
                    Nothing -> pure ()
                    Just openAction -> do
                        cancelledNow <- liftIO04 (checkCancelled04 options)
                        when cancelledNow (throwBuild04 (bindingDiagnosticDetail "CONFIG_BINDING_UNRESOLVED" path "candidate preparation cancelled"))
                        let mappedOpen = do
                                outcome <- openAction
                                pure $ case outcome of
                                    Right resource -> Right (mcp04ResourceClose resource)
                                    Left failure -> Left
                                        ( fmap mcp04ResourceClose (mcp04FailurePartial failure)
                                        , mcp04FailureMessage failure )
                        result <- liftIO04 (openOwned lifetime options path "binding" "CONFIG_BINDING_UNRESOLVED" mappedOpen)
                        case result of
                            Left diagnostic -> throwBuild04 diagnostic
                            Right () -> pure ()
            forM_ (planExtensions preflightPlan) $ \extensionPlan -> do
                cancelledNow <- liftIO04 (checkCancelled04 options)
                when cancelledNow (throwBuild04 (bindingDiagnosticDetail "CONFIG_BINDING_UNRESOLVED" ["extensions"] "candidate preparation cancelled"))
                let installer = planInstaller preflightPlan
                    openAction = case installer of
                        Nothing -> pure (Left (Nothing, "extension lifecycle unsupported"))
                        Just value -> do
                            installedOutcome <- try (extension04Install value extensionPlan) :: IO (Either SomeException InstalledExtension04)
                            case installedOutcome of
                                Left _ -> pure (Left (Nothing, "extension installation failed"))
                                Right installed -> do
                                    activated <- try (extension04Activate value installed) :: IO (Either SomeException ())
                                    case activated of
                                        Left _ -> pure (Left (Just (extension04Cleanup value installed), "extension activation failed"))
                                        Right () -> pure (Right (extension04Cleanup value installed))
                opened <- liftIO04 (openOwned lifetime options ["extensions"] "binding" "CONFIG_EXTENSION_UNRESOLVED" openAction)
                case opened of
                    Left diagnostic -> throwBuild04 diagnostic
                    Right () -> liftIO04 (appendExtensionReport reportRef (extension04PlanId extensionPlan))
            cancelledEnd <- liftIO04 (checkCancelled04 options)
            when cancelledEnd (throwBuild04 (bindingDiagnosticDetail "CONFIG_BINDING_UNRESOLVED" [] "candidate preparation cancelled"))
            let optionsValue = buildAgentOptions preflightPlan
                digest = sha256HexText (either (const "") id (encodeJson document))
            reportNow <- liftIO04 (readIORef reportRef)
            let report = reportNow { report04Revision = revision, report04DefinitionDigest = digest }
            closedRef <- liftIO04 (newIORef False)
            pure (AssemblyHandle04 optionsValue report revision digest closedRef (releaseLifetime options lifetime))

buildAgentOptions :: PreflightPlan -> A.AgentOptions
buildAgentOptions plan = A.AgentOptions
    { A.generate = model04Generate (planModel plan)
    , A.invoke = invokeTool
    , A.emit = \_ -> pure (Right ())
    , A.maxSteps = planMaxSteps plan
    , A.maxTokens = 0
    , A.policy = planPolicy plan
    , A.allowedTools = if null scopedNames then [emptyScopeSentinel04] else scopedNames
    , A.requirePolicy = case planPolicy plan of Just _ -> True; Nothing -> False
    , A.requireToolScope = True
    , A.runId = ""
    , A.sessionId = ""
    , A.interruptOn = []
    , A.onInterruptDecision = Nothing
    , A.onInterrupt = Nothing
    , A.beforeTool = Nothing
    , A.onDelta = Nothing
    , A.generateStream = model04GenerateStream (planModel plan)
    , A.onStream = Nothing
    , A.deadline = Nothing
    , A.outcomeLedger = Nothing
    }
  where
    scopedNames = sort (nub (planScopeNames plan))
    invokeTool call = case Map.lookup (A.toolCallName call) (planTools plan) of
        Just binding -> tool04Invoke binding call
        Nothing -> pure (Left (A.AgentError "AGENT_TOOL_NOT_ALLOWED"
            ("agent: tool " ++ A.toolCallName call ++ " is not allowed")))

runAssembly04 :: AssemblyHandle04 -> [A.Message] -> String -> IO (Either A.AgentError A.RunResult)
runAssembly04 handle history prompt = do
    closed <- readIORef (assembly04ClosedRef handle)
    if closed
        then pure (Left (A.AgentError "AGENT_INVALID_OPTIONS" "contract04 assembly handle is closed"))
        else A.runAgent (assembly04Options handle) history prompt

closeAssembly04 :: AssemblyHandle04 -> IO [ConfigDiagnostic]
closeAssembly04 handle = do
    writeIORef (assembly04ClosedRef handle) True
    assembly04CloseAction handle

preflight
    :: ConfigBindings04
    -> ConfigAssemblyOptions04
    -> Json
    -> IORef AssemblyReport04
    -> IO (Either [ConfigDiagnostic] PreflightPlan)
preflight bindings options document reportRef = do
    let agent = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "agent" document))
        limits = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "limits" agent))
        maxSteps = case lookupField04 "maxSteps" limits of
            Just value | isPortableInt04 value 1 -> fromInteger (integerValue04 value)
            _ -> 8
    ceilingErrors <- case assembly04MaxStepsCeiling options of
        Nothing -> pure []
        Just ceiling
            | ceiling < 1 || ceiling > 2147483647 ->
                pure [semanticDiagnostic04 "CONFIG_HOST_LIMIT_INVALID" ["agent", "limits", "maxSteps"] "host ceiling is outside the supported range"]
            | maxSteps > ceiling ->
                pure [semanticDiagnostic04 "CONFIG_LIMIT_EXCEEDS_CEILING" ["agent", "limits", "maxSteps"] "maxSteps exceeds the host ceiling"]
            | otherwise -> pure []
    if not (null ceilingErrors)
        then pure (Left ceilingErrors)
        else do
            mcpResult <- preflightMcp bindings document reportRef
            case mcpResult of
                Left diagnostics -> pure (Left diagnostics)
                Right mcpEntries -> do
                    let requirements = asArray04 (fromMaybe (JArray []) (lookupField04 "requirements" agent))
                        unsupported = [ requirement | JString requirement <- requirements
                                       , requirement `notElem` binding04Capabilities bindings ]
                    if not (null unsupported)
                        then pure (Left [semanticDiagnostic04 "CONFIG_CAPABILITY_UNSUPPORTED" ["agent", "requirements"]
                            "mandatory capability is not supported by the selected implementation"])
                        else do
                            extResult <- preflightExtensions bindings document reportRef
                            case extResult of
                                Left diagnostics -> pure (Left diagnostics)
                                Right (installer, extensionPlans) -> do
                                    toolsResult <- preflightTools bindings agent
                                    case toolsResult of
                                        Left diagnostics -> pure (Left diagnostics)
                                        Right (toolMap, declaredNames) -> do
                                            policyResult <- preflightPolicy bindings options agent
                                            case policyResult of
                                                Left diagnostics -> pure (Left diagnostics)
                                                Right policyHook -> do
                                                    modelResult <- preflightModel bindings agent
                                                    case modelResult of
                                                        Left diagnostics -> pure (Left diagnostics)
                                                        Right model -> do
                                                            let governance = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "governance" agent))
                                                                scopeNode = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "toolScope" governance))
                                                                scopeMode = asString04 (fromMaybe JNull (lookupField04 "mode" scopeNode))
                                                                scopeNames = case scopeMode of
                                                                    "named" -> [ name | JString name <- asArray04 (fromMaybe (JArray []) (lookupField04 "names" scopeNode)) ]
                                                                    "all-registered" -> declaredNames
                                                                    _ -> []
                                                            pure (Right PreflightPlan
                                                                { planMcpEntries = mcpEntries
                                                                , planExtensions = extensionPlans
                                                                , planInstaller = installer
                                                                , planTools = toolMap
                                                                , planPolicy = policyHook
                                                                , planModel = model
                                                                , planMaxSteps = maxSteps
                                                                , planScopeNames = scopeNames
                                                                })

preflightMcp
    :: ConfigBindings04
    -> Json
    -> IORef AssemblyReport04
    -> IO (Either [ConfigDiagnostic] [([String], McpPlan04)])
preflightMcp bindings document reportRef = go 0 [] servers
  where
    servers = asArray04 (fromMaybe (JArray []) (lookupField04 "mcpServers" document))
    go _ accumulated [] = pure (Right (reverse accumulated))
    go index accumulated (server:rest) = do
        let path = ["mcpServers", show index]
            identifier = asString04 (fromMaybe JNull (lookupField04 "id" server))
            bindingName = asString04 (fromMaybe JNull (lookupField04 "binding" server))
            required = case lookupField04 "required" server of
                Just (JBool value) -> value
                _ -> True
            capabilities = [ cap | JString cap <- asArray04 (fromMaybe (JArray []) (lookupField04 "capabilities" server)) ]
        lookupOutcome <- case binding04McpPlanner bindings of
            Just planner -> do
                result <- tryValue04 (planner identifier bindingName)
                pure $ case result of
                    Left _ -> Left path
                    Right McpLookupAbsent -> Right Nothing
                    Right (McpLookupPresent mcpPlan) -> Right (Just mcpPlan)
            Nothing -> pure $ case lookupByKey identifier bindingName (binding04McpServers bindings) of
                Nothing -> Right Nothing
                Just mcpPlan -> Right (Just mcpPlan)
        case lookupOutcome of
            Left failurePath -> pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" failurePath])
            Right Nothing ->
                if required
                    then pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" path])
                    else do
                        modifyIORef' reportRef (\report -> report { report04SkippedMcpServers = report04SkippedMcpServers report ++ [identifier] })
                        go (index + 1) accumulated rest
            Right (Just mcpPlan) ->
                let bindingInfo = mcp04PlanBinding mcpPlan
                in if mcp04Id bindingInfo /= identifier || mcp04Binding bindingInfo /= bindingName
                    then pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" path])
                    else if not (all (`elem` mcp04Capabilities bindingInfo) capabilities)
                        then pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" (path ++ ["capabilities"])])
                        else do
                            modifyIORef' reportRef (\report -> report { report04McpServers = report04McpServers report ++ [identifier] })
                            go (index + 1) ((path, mcpPlan) : accumulated) rest
    lookupByKey identifier bindingName entries =
        case lookup bindingName entries of
            Just value -> Just value
            Nothing -> lookup identifier entries

preflightExtensions
    :: ConfigBindings04
    -> Json
    -> IORef AssemblyReport04
    -> IO (Either [ConfigDiagnostic] (Maybe ExtensionInstaller04, [ExtensionPlan04]))
preflightExtensions bindings document reportRef = go [] (asArray04 (fromMaybe (JArray []) (lookupField04 "extensions" document)))
  where
    installer = binding04ExtensionInstaller bindings
    go accumulated [] = pure (Right (installer, accumulated))
    go accumulated (entry:rest) = do
        let identifier = asString04 (fromMaybe JNull (lookupField04 "id" entry))
            required = case lookupField04 "required" entry of
                Just (JBool value) -> value
                _ -> True
            configValue = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "config" entry))
            declaredSupported = case installer of Just _ -> True; Nothing -> False
        supported <- case binding04SupportsExtension bindings of
            Nothing -> pure declaredSupported
            Just predicate -> do
                outcome <- tryValue04 (pure (predicate identifier))
                pure (either (const False) id outcome)
        if not supported
            then if required
                then pure (Left [semanticDiagnostic04 "CONFIG_EXTENSION_UNSUPPORTED" ["extensions"]
                    "required extension is not supported by the selected implementation"])
                else do
                    skipExtension reportRef identifier
                    go accumulated rest
            else case installer of
                Nothing -> pure (Left [bindingDiagnostic "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED" ["extensions"]])
                Just installerValue -> do
                    planOutcome <- tryValue04 (extension04Plan installerValue identifier configValue)
                    case planOutcome of
                        Left _ ->
                            if required
                                then pure (Left [semanticDiagnostic04 "CONFIG_EXTENSION_UNSUPPORTED" ["extensions"]
                                    "required extension is not supported by the selected implementation"])
                                else do
                                    skipExtension reportRef identifier
                                    go accumulated rest
                        Right extensionPlan
                            | extension04PlanId extensionPlan /= identifier ->
                                pure (Left [bindingDiagnostic "CONFIG_EXTENSION_UNRESOLVED" ["extensions"]])
                            | otherwise -> do
                                verified <- tryValue04 (extension04Verify installerValue extensionPlan)
                                case verified of
                                    Right True -> go (accumulated ++ [extensionPlan]) rest
                                    _ -> pure (Left [bindingDiagnostic "CONFIG_EXTENSION_UNRESOLVED" ["extensions"]])
    skipExtension ref identifier =
        modifyIORef' ref (\report -> report { report04SkippedExtensions = report04SkippedExtensions report ++ [identifier] })

preflightTools
    :: ConfigBindings04
    -> Json
    -> IO (Either [ConfigDiagnostic] (Map.Map String ToolBinding04, [String]))
preflightTools bindings agent = go Map.empty [] (asArray04 (fromMaybe (JArray []) (lookupField04 "tools" agent)))
  where
    go toolMap declared [] = pure (Right (toolMap, reverse declared))
    go toolMap declared (entry:rest) = do
        let name = asString04 (fromMaybe JNull (lookupField04 "name" entry))
            bindingName = asString04 (fromMaybe JNull (lookupField04 "binding" entry))
        result <- tryValue04 (binding04Tool bindings name bindingName)
        case result of
            Right (Right toolBinding) -> go (Map.insert name toolBinding toolMap) (name : declared) rest
            _ -> pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" ["agent", "tools"]])

preflightPolicy
    :: ConfigBindings04
    -> ConfigAssemblyOptions04
    -> Json
    -> IO (Either [ConfigDiagnostic] (Maybe Policy04))
preflightPolicy bindings options agent = do
    let governance = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "governance" agent))
        policySpec = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "policy" governance))
        mode = asString04 (fromMaybe JNull (lookupField04 "mode" policySpec))
        bindingName = asString04 (fromMaybe JNull (lookupField04 "binding" policySpec))
    if mode == "required"
        then case binding04Policy bindings of
            Nothing -> pure (Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" ["agent", "governance", "policy"]])
            Just resolver -> do
                result <- tryValue04 (resolver bindingName)
                pure $ case result of
                    Right (Right hook) -> Right (Just hook)
                    _ -> Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" ["agent", "governance", "policy"]]
        else if not (assembly04HostAllowNoPolicy options)
            then pure (Left [semanticDiagnostic04 "CONFIG_POLICY_NOT_PERMITTED" ["agent", "governance", "policy", "mode"]
                "no-policy mode requires a trusted host opt-in"])
            else pure (Right Nothing)

preflightModel :: ConfigBindings04 -> Json -> IO (Either [ConfigDiagnostic] ModelBinding04)
preflightModel bindings agent = do
    let modelSpec = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "model" agent))
        credentials = mappingOrEmpty04 (fromMaybe (JObject []) (lookupField04 "credentials" modelSpec))
        hints = ModelHints04
            { modelHint04BaseUrl = optionalString04 "baseUrl" modelSpec
            , modelHint04CredentialEnv = optionalString04 "apiKeyEnv" credentials
            , modelHint04TimeoutMs = case lookupField04 "timeoutMs" modelSpec of
                Just value | isPortableInt04 value 1 -> Just (fromInteger (integerValue04 value))
                _ -> Nothing
            }
        adapter = asString04 (fromMaybe JNull (lookupField04 "adapter" modelSpec))
        modelName = asString04 (fromMaybe JNull (lookupField04 "model" modelSpec))
    result <- tryValue04 (binding04Model bindings adapter modelName hints)
    pure $ case result of
        Right (Right model) -> Right model
        _ -> Left [bindingDiagnostic "CONFIG_BINDING_UNRESOLVED" ["agent", "model"]]

openOwned
    :: Lifetime
    -> ConfigAssemblyOptions04
    -> [String]
    -> String
    -> String
    -> IO (Either (Maybe (IO ()), String) (IO ()))
    -> IO (Either ConfigDiagnostic ())
openOwned lifetime options path failureStage failureCode openAction = do
    stateRef <- newIORef (LeaseState False False False False Nothing Nothing)
    openDone <- newEmptyMVar
    closeDone <- newEmptyMVar
    let lease = Lease (stateRef, closeDone, assembly04CleanupTimeoutMicros options)
        finishOpen closer failed = do
            modifyIORef' stateRef $ \state -> state
                { leaseOpenFinished = True
                , leaseOpenFailed = failed
                , leaseCloseAction = closer
                , leaseReleaseRequested = leaseReleaseRequested state || failed
                }
            startLeaseClose lease
    addLifetimeEntry lifetime path (leaseCloseBounded lease)
    _ <- forkIO $ do
        outcome <- try openAction :: IO (Either SomeException (Either (Maybe (IO ()), String) (IO ())))
        case outcome of
            Left _ -> finishOpen Nothing True
            Right (Right closer) -> finishOpen (Just closer) False
            Right (Left (partial, _)) -> finishOpen partial True
        putMVar openDone ()
    waited <- timeout (assembly04OpenTimeoutMicros options) (readMVar openDone)
    case waited of
        Nothing -> do
            modifyIORef' stateRef (\state -> state { leaseReleaseRequested = True })
            _ <- forkIO $ do
                readMVar openDone
                startLeaseClose lease
            pure (Left (ConfigDiagnostic failureStage failureCode path "candidate resource preparation timed out"))
        Just () -> do
            state <- readIORef stateRef
            if leaseOpenFailed state
                then pure (Left (ConfigDiagnostic failureStage failureCode path "candidate resource preparation failed"))
                else pure (Right ())

startLeaseClose :: Lease -> IO ()
startLeaseClose (Lease (stateRef, closeDone, _)) = do
    closer <- modifyAndGet stateRef
    case closer of
        Nothing -> pure ()
        Just action -> do
            _ <- forkIO $ do
                outcome <- try action :: IO (Either SomeException ())
                modifyIORef' stateRef (\state -> state
                    { leaseCloseError = either Just (const Nothing) outcome })
                putMVar closeDone ()
            pure ()
  where
    modifyAndGet ref = do
        state <- readIORef ref
        if leaseReleaseRequested state && leaseOpenFinished state && not (leaseCloseStarted state)
            then do
                writeIORef ref state { leaseCloseStarted = True }
                pure (Just (fromMaybe (pure ()) (leaseCloseAction state)))
            else pure Nothing

leaseCloseBounded :: Lease -> IO ()
leaseCloseBounded lease@(Lease (stateRef, closeDone, cleanupMicros)) = do
    state <- readIORef stateRef
    writeIORef stateRef state { leaseReleaseRequested = True }
    startLeaseClose lease
    waited <- timeout cleanupMicros (readMVar closeDone)
    case waited of
        Nothing -> throwIO CleanupTimeoutException
        Just () -> do
            finalState <- readIORef stateRef
            case leaseCloseError finalState of
                Just exception -> throwIO exception
                Nothing -> pure ()

appendExtensionReport :: IORef AssemblyReport04 -> String -> IO ()
appendExtensionReport reportRef identifier =
    modifyIORef' reportRef (\report -> report { report04Extensions = report04Extensions report ++ [identifier] })

mappingOrEmpty04 :: Json -> Json
mappingOrEmpty04 value@(JObject _) = value
mappingOrEmpty04 _ = JObject []

lookupField04 :: String -> Json -> Maybe Json
lookupField04 key (JObject fields) = lookup key fields
lookupField04 _ _ = Nothing

asString04 :: Json -> String
asString04 (JString value) = value
asString04 _ = ""

asArray04 :: Json -> [Json]
asArray04 (JArray items) = items
asArray04 _ = []

optionalString04 :: String -> Json -> Maybe String
optionalString04 key value = case lookupField04 key value of
    Just (JString text) -> Just text
    _ -> Nothing

integerValue04 :: Json -> Integer
integerValue04 (JNumber value)
    | denominator value == 1 = toInteger (numerator value)
integerValue04 _ = 0
