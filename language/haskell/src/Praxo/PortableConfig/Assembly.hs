{-# LANGUAGE ScopedTypeVariables #-}
module Praxo.PortableConfig.Assembly
  ( ModelHints(..)
  , ModelBinding(..)
  , ToolBinding(..)
  , ExtensionPlan(..)
  , InstalledExtension(..)
  , ExtensionInstaller(..)
  , Bindings(..)
  , AssemblyReport(..)
  , assemble
  ) where

import Control.Exception (SomeException, try)
import Data.List (nub, sort)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)

import qualified Praxo.Agent as A
import Praxo.Json (Json(..))
import Praxo.PortableConfig

supportedContract :: String
supportedContract = "0.3.0"

maxPortableInt :: Int
maxPortableInt = 2147483647

emptyScopeSentinel :: String
emptyScopeSentinel = "\x01praxo.portable.empty-scope"

data ModelHints = ModelHints
  { hintBaseUrl :: Maybe String
  , hintCredentialEnv :: Maybe String
  , hintTimeoutMs :: Maybe Int
  } deriving (Eq, Show)

data ModelBinding = ModelBinding
  { bindingGenerate :: [A.Message] -> IO (Either A.AgentError A.Response)
  , bindingGenerateStream :: Maybe ([A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response))
  }

data ToolBinding = ToolBinding
  { bindingToolInvoke :: A.ToolCall -> IO (Either A.AgentError Json)
  }

data ExtensionPlan = ExtensionPlan
  { planExtensionId :: String
  , planExtensionConfig :: Json
  } deriving (Eq, Show)

data InstalledExtension = InstalledExtension
  { installedExtensionId :: String
  , installedExtensionPayload :: Json
  } deriving (Eq, Show)

data ExtensionInstaller = ExtensionInstaller
  { extensionPlan :: String -> Json -> IO (Either Diagnostic ExtensionPlan)
  , extensionInstall :: ExtensionPlan -> IO (Either Diagnostic InstalledExtension)
  , extensionActivate :: InstalledExtension -> IO (Either Diagnostic ())
  , extensionCleanup :: InstalledExtension -> IO ()
  }

data Bindings = Bindings
  { bindingModel :: String -> String -> ModelHints -> IO (Either Diagnostic ModelBinding)
  , bindingTool :: String -> String -> IO (Either Diagnostic ToolBinding)
  , bindingPolicy :: Maybe (String -> IO (Either Diagnostic (A.Action -> Bool)))
  , bindingCapabilities :: [String]
  , bindingExtensions :: [(String, Json -> IO (Either Diagnostic ()))]
  , bindingExtensionInstaller :: Maybe ExtensionInstaller
  , bindingMcpServer :: Maybe (String -> String -> IO (Either Diagnostic (String, String, [String])))
  }

data AssemblyReport = AssemblyReport
  { reportExtensions :: [String]
  , reportSkippedExtensions :: [String]
  , reportMcpServers :: [String]
  , reportSkippedMcpServers :: [String]
  } deriving (Eq, Show)

tryAny :: forall a. IO a -> IO (Either String a)
tryAny action = do
  result <- try action :: IO (Either SomeException a)
  pure (either (Left . show) Right result)

diagnostic :: String -> String -> [String] -> String -> Diagnostic
diagnostic = Diagnostic

assemble :: Maybe Int -> Bindings -> PortableConfig -> IO (Either [Diagnostic] (A.AgentOptions, AssemblyReport))
assemble ceiling bindings config
  | portableContractVersion config /= supportedContract =
      pure (Left [diagnostic "semantics" "CONFIG_CONTRACT_UNSUPPORTED" ["contractVersion"] "execution contract is not supported by this implementation"])
  | not (null ceilingErrors) = pure (Left ceilingErrors)
  | not (null capabilityErrors) = pure (Left capabilityErrors)
  | otherwise = do
      mcpResolved <- resolveMcpServers bindings (portableMcpServers config)
      case mcpResolved of
        Left diagnostics -> pure (Left diagnostics)
        Right (mcpServers, skippedMcpServers) -> do
          resolved <- resolveExtensions bindings (portableExtensions config)
          case resolved of
            Left diagnostics -> pure (Left diagnostics)
            Right (plans, resolvers, skipped) -> do
              modelResult <- resolveModel bindings (agentModel (portableAgent config))
              case modelResult of
                Left diagnostics -> pure (Left diagnostics)
                Right model -> do
                  toolsResult <- resolveTools bindings (agentTools (portableAgent config))
                  case toolsResult of
                    Left diagnostics -> pure (Left diagnostics)
                    Right toolMap -> do
                      policyResult <- resolvePolicy bindings (agentGovernance (portableAgent config))
                      case policyResult of
                        Left diagnostics -> pure (Left diagnostics)
                        Right policyHook -> do
                          let installer = bindingExtensionInstaller bindings
                          installedResult <- installPlans installer plans
                          case installedResult of
                            Left diagnostics -> pure (Left diagnostics)
                            Right (installed, plannedIds) -> do
                              resolverResult <- runResolvers bindings installer installed resolvers
                              case resolverResult of
                                Left diagnostics -> pure (Left diagnostics)
                                Right resolverIds ->
                                  let options = buildOptions config model toolMap policyHook
                                      ids = plannedIds ++ resolverIds
                                      report = AssemblyReport ids skipped mcpServers skippedMcpServers
                                  in pure (Right (options, report))
  where
    limit = fromMaybe 8 (agentMaxSteps (portableAgent config))
    ceilingErrors =
      case ceiling of
        Nothing -> []
        Just value
          | value < 1 || value > maxPortableInt ->
              [diagnostic "semantics" "CONFIG_HOST_LIMIT_INVALID" ["agent", "limits", "maxSteps"] "host ceiling is outside the supported range"]
          | limit > value ->
              [diagnostic "semantics" "CONFIG_LIMIT_EXCEEDS_CEILING" ["agent", "limits", "maxSteps"] "maxSteps exceeds the host ceiling"]
          | otherwise -> []
    capabilityErrors =
      [ diagnostic "semantics" "CONFIG_CAPABILITY_UNSUPPORTED" ["agent", "requirements"] "mandatory capability is not supported by the selected implementation"
      | requirement <- agentRequirements (portableAgent config)
      , requirement `notElem` bindingCapabilities bindings
      ]

resolveModel :: Bindings -> ModelSpec -> IO (Either [Diagnostic] ModelBinding)
resolveModel bindings spec = do
  let credentials = modelCredentials spec
      hints = ModelHints
        { hintBaseUrl = modelBaseUrl spec
        , hintCredentialEnv = fmap credentialApiKeyEnv credentials
        , hintTimeoutMs = modelTimeoutMs spec
        }
  result <- tryAny (bindingModel bindings (modelAdapter spec) (modelName spec) hints)
  case result of
    Right (Right model) -> pure (Right model)
    _ -> pure (Left [diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["agent", "model"] "model binding is not supplied by the host"])

resolveTools :: Bindings -> [ToolSpec] -> IO (Either [Diagnostic] (Map.Map String ToolBinding))
resolveTools bindings specs = go Map.empty specs
  where
    go toolMap [] = pure (Right toolMap)
    go toolMap (spec:rest) = do
      result <- tryAny (bindingTool bindings (toolSpecName spec) (toolSpecBinding spec))
      case result of
        Right (Right toolBinding) -> go (Map.insert (toolSpecName spec) toolBinding toolMap) rest
        _ -> pure (Left [diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["agent", "tools"] "declared tool binding is not supplied by the host"])

resolvePolicy :: Bindings -> Governance -> IO (Either [Diagnostic] (Maybe (A.Action -> Bool)))
resolvePolicy bindings governance =
  case governancePolicy governance of
    Nothing -> pure (Right Nothing)
    Just policy | policyMode policy == "none" -> pure (Right Nothing)
    Just policy -> case bindingPolicy bindings of
      Nothing -> pure (Left unresolved)
      Just resolver -> case policyBinding policy of
        Nothing -> pure (Left unresolved)
        Just bindingName -> do
          result <- tryAny (resolver bindingName)
          case result of
            Right (Right hook) -> pure (Right (Just hook))
            _ -> pure (Left unresolved)
  where
    unresolved = [diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["agent", "governance", "policy"] "policy binding is not supplied by the host"]

resolveMcpServers
  :: Bindings
  -> [(String, Bool, [String], String)]
  -> IO (Either [Diagnostic] ([String], [String]))
resolveMcpServers bindings servers = go [] [] servers
  where
    go active skipped [] = pure (Right (reverse active, reverse skipped))
    go active skipped ((identifier, required, capabilities, bindingName):rest) =
      case bindingMcpServer bindings of
        Nothing ->
          if required
            then pure (Left unresolved)
            else go active (identifier : skipped) rest
        Just factory -> do
          result <- tryAny (factory identifier bindingName)
          case result of
            Right (Right (returnedId, returnedBinding, availableCapabilities))
              | returnedId == identifier && returnedBinding == bindingName ->
                  if all (`elem` availableCapabilities) capabilities
                    then go (identifier : active) skipped rest
                    else if required
                      then pure (Left capabilityUnresolved)
                      else go active (identifier : skipped) rest
            _ ->
              if required
                then pure (Left unresolved)
                else go active (identifier : skipped) rest
    unresolved = [diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["mcpServers"] "MCP server binding is not supplied by the host"]
    capabilityUnresolved = [diagnostic "binding" "CONFIG_BINDING_UNRESOLVED" ["mcpServers", "capabilities"] "MCP server capability is not supplied by the host"]

resolveExtensions
  :: Bindings
  -> [ExtensionSpec]
  -> IO (Either [Diagnostic] ([ExtensionPlan], [(ExtensionSpec, Json -> IO (Either Diagnostic ()))], [String]))
resolveExtensions bindings extensions =
  case bindingExtensionInstaller bindings of
    Just installer -> withInstaller installer extensions
    Nothing -> withoutInstaller extensions
  where
    withInstaller _ [] = pure (Right ([], [], []))
    withInstaller installer (spec:rest) = do
      planned <- tryAny (extensionPlan installer (extensionId spec) (extensionConfig spec))
      case planned of
        Right (Right plan)
          | planExtensionId plan == extensionId spec -> do
              next <- withInstaller installer rest
              pure (fmap (\(plans, resolvers, skipped) -> (plan : plans, resolvers, skipped)) next)
          | otherwise -> unresolved
        _ ->
          if extensionRequired spec
            then unsupported
            else do
              next <- withInstaller installer rest
              pure (fmap (\(plans, resolvers, skipped) -> (plans, resolvers, skipped ++ [extensionId spec])) next)
    withoutInstaller [] = pure (Right ([], [], []))
    withoutInstaller (spec:rest) =
      case lookup (extensionId spec) (bindingExtensions bindings) of
        Nothing ->
          if extensionRequired spec
            then unsupported
            else do
              next <- withoutInstaller rest
              pure (fmap (\(plans, resolvers, skipped) -> (plans, resolvers, skipped ++ [extensionId spec])) next)
        Just resolver -> do
          next <- withoutInstaller rest
          pure (fmap (\(plans, resolvers, skipped) -> (plans, (spec, resolver) : resolvers, skipped)) next)
    unsupported = pure (Left [diagnostic "semantics" "CONFIG_EXTENSION_UNSUPPORTED" ["extensions"] "required extension is not supported by the selected implementation"])
    unresolved = pure (Left [diagnostic "binding" "CONFIG_EXTENSION_UNRESOLVED" ["extensions"] "extension plan does not match the declared identifier"])

installPlans
  :: Maybe ExtensionInstaller
  -> [ExtensionPlan]
  -> IO (Either [Diagnostic] ([InstalledExtension], [String]))
installPlans Nothing _ = pure (Right ([], []))
installPlans (Just installer) plans = go [] [] plans
  where
    go installed report [] = pure (Right (installed, reverse report))
    go installed report (plan:rest) = do
      installedResult <- tryAny (extensionInstall installer plan)
      case installedResult of
        Right (Right value) -> do
          activated <- tryAny (extensionActivate installer value)
          case activated of
            Right (Right ()) -> go (value : installed) (planExtensionId plan : report) rest
            _ -> do
              cleanupAll installer (value : installed)
              pure (Left [diagnostic "binding" "CONFIG_EXTENSION_UNRESOLVED" ["extensions"] "extension installation or activation failed"])
        _ -> do
          cleanupAll installer installed
          pure (Left [diagnostic "binding" "CONFIG_EXTENSION_UNRESOLVED" ["extensions"] "extension installation or activation failed"])

runResolvers
  :: Bindings
  -> Maybe ExtensionInstaller
  -> [InstalledExtension]
  -> [(ExtensionSpec, Json -> IO (Either Diagnostic ()))]
  -> IO (Either [Diagnostic] [String])
runResolvers _ _ _ [] = pure (Right [])
runResolvers bindings installer installed ((spec, resolver):rest) = do
  result <- tryAny (resolver (extensionConfig spec))
  case result of
    Right (Right ()) -> do
      remaining <- runResolvers bindings installer installed rest
      pure (fmap (\ids -> extensionId spec : ids) remaining)
    _ -> do
      case installer of
        Just value -> cleanupAll value installed
        Nothing -> pure ()
      pure (Left [diagnostic "binding" "CONFIG_EXTENSION_UNRESOLVED" ["extensions"] "extension binding is not supplied by the host"])

cleanupAll :: ExtensionInstaller -> [InstalledExtension] -> IO ()
cleanupAll installer installed =
  mapM_ (\value -> extensionCleanup installer value) installed

buildOptions
  :: PortableConfig
  -> ModelBinding
  -> Map.Map String ToolBinding
  -> Maybe (A.Action -> Bool)
  -> A.AgentOptions
buildOptions config model toolMap policyHook =
  A.AgentOptions
    { A.generate = bindingGenerate model
    , A.invoke = invokeTool toolMap
    , A.emit = \_ -> pure (Right ())
    , A.maxSteps = fromMaybe 8 (agentMaxSteps (portableAgent config))
    , A.maxTokens = 0
    , A.policy = policyHook
    , A.allowedTools = scopedTools
    , A.requirePolicy = policyModeIsRequired
    , A.requireToolScope = True
    , A.runId = ""
    , A.sessionId = ""
    , A.interruptOn = []
    , A.onInterruptDecision = Nothing
    , A.onInterrupt = Nothing
    , A.beforeTool = Nothing
    , A.onDelta = Nothing
    , A.generateStream = bindingGenerateStream model
    , A.onStream = Nothing
    , A.deadline = Nothing
    , A.outcomeLedger = Nothing
    }
  where
    invokeTool tools call =
      case Map.lookup (A.toolCallName call) tools of
        Just toolBinding -> bindingToolInvoke toolBinding call
        Nothing -> pure (Left (A.AgentError "AGENT_TOOL_NOT_ALLOWED" ("agent: tool " ++ A.toolCallName call ++ " is not allowed")))
    governance = agentGovernance (portableAgent config)
    scope = governanceToolScope governance
    policyModeIsRequired = case governancePolicy governance of
      Just policy -> policyMode policy == "required"
      Nothing -> False
    declaredNames = map toolSpecName (agentTools (portableAgent config))
    scopedTools = sort (nub (case toolScopeMode scope of
      "named" -> toolScopeNames scope
      "all-registered" -> declaredNames
      "none" -> [emptyScopeSentinel]
      _ -> [emptyScopeSentinel]))
