module Praxo.Contract04.Types
  ( ModelHints04(..)
  , ModelBinding04(..)
  , ToolBinding04(..)
  , Policy04
  , McpServerBinding04(..)
  , McpResource04(..)
  , McpOpenFailure04(..)
  , McpPlan04(..)
  , McpLookup04(..)
  , ExtensionPlan04(..)
  , InstalledExtension04(..)
  , ExtensionInstaller04(..)
  , ConfigBindings04(..)
  , ConfigAssemblyOptions04(..)
  , defaultConfigAssemblyOptions04
  , AssemblyReport04(..)
  , AssemblyError04(..)
  , AssemblyHandle04(..)
  ) where

import Data.IORef (IORef)

import qualified Praxo.Agent as A
import Praxo.Contract04.Schema (ConfigDiagnostic)
import Praxo.Json (Json)

data ModelHints04 = ModelHints04
  { modelHint04BaseUrl :: Maybe String
  , modelHint04CredentialEnv :: Maybe String
  , modelHint04TimeoutMs :: Maybe Int
  } deriving (Eq, Show)

data ModelBinding04 = ModelBinding04
  { model04Generate :: [A.Message] -> IO (Either A.AgentError A.Response)
  , model04GenerateStream :: Maybe ([A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response))
  }

data ToolBinding04 = ToolBinding04
  { tool04Invoke :: A.ToolCall -> IO (Either A.AgentError Json)
  }

type Policy04 = A.Action -> Bool

data McpServerBinding04 = McpServerBinding04
  { mcp04Id :: String
  , mcp04Binding :: String
  , mcp04Capabilities :: [String]
  } deriving (Eq, Show)

data McpResource04 = McpResource04
  { mcp04ResourceLabel :: String
  , mcp04ResourceClose :: IO ()
  }

data McpOpenFailure04 = McpOpenFailure04
  { mcp04FailurePartial :: Maybe McpResource04
  , mcp04FailureMessage :: String
  }

data McpPlan04 = McpPlan04
  { mcp04PlanBinding :: McpServerBinding04
  , mcp04PlanOpen :: Maybe (IO (Either McpOpenFailure04 McpResource04))
  }

data McpLookup04
  = McpLookupAbsent
  | McpLookupPresent McpPlan04

data ExtensionPlan04 = ExtensionPlan04
  { extension04PlanId :: String
  , extension04PlanConfig :: Json
  } deriving (Eq, Show)

data InstalledExtension04 = InstalledExtension04
  { extension04InstalledId :: String
  } deriving (Eq, Show)

data ExtensionInstaller04 = ExtensionInstaller04
  { extension04Plan :: String -> Json -> IO ExtensionPlan04
  , extension04Verify :: ExtensionPlan04 -> IO Bool
  , extension04Install :: ExtensionPlan04 -> IO InstalledExtension04
  , extension04Activate :: InstalledExtension04 -> IO ()
  , extension04Cleanup :: InstalledExtension04 -> IO ()
  }

data ConfigBindings04 = ConfigBindings04
  { binding04Model :: String -> String -> ModelHints04 -> IO (Either ConfigDiagnostic ModelBinding04)
  , binding04Tool :: String -> String -> IO (Either ConfigDiagnostic ToolBinding04)
  , binding04Policy :: Maybe (String -> IO (Either ConfigDiagnostic Policy04))
  , binding04Capabilities :: [String]
  , binding04McpPlanner :: Maybe (String -> String -> IO McpLookup04)
  , binding04McpServers :: [(String, McpPlan04)]
  , binding04SupportsExtension :: Maybe (String -> Bool)
  , binding04ExtensionInstaller :: Maybe ExtensionInstaller04
  }

data ConfigAssemblyOptions04 = ConfigAssemblyOptions04
  { assembly04HostAllowNoPolicy :: Bool
  , assembly04InstalledContract :: Maybe String
  , assembly04MaxStepsCeiling :: Maybe Int
  , assembly04OpenTimeoutMicros :: Int
  , assembly04CleanupTimeoutMicros :: Int
  , assembly04Cancelled :: Maybe (IO Bool)
  }

defaultConfigAssemblyOptions04 :: ConfigAssemblyOptions04
defaultConfigAssemblyOptions04 = ConfigAssemblyOptions04
  { assembly04HostAllowNoPolicy = False
  , assembly04InstalledContract = Nothing
  , assembly04MaxStepsCeiling = Nothing
  , assembly04OpenTimeoutMicros = 5000000
  , assembly04CleanupTimeoutMicros = 1000000
  , assembly04Cancelled = Nothing
  }

data AssemblyReport04 = AssemblyReport04
  { report04Extensions :: [String]
  , report04SkippedExtensions :: [String]
  , report04McpServers :: [String]
  , report04SkippedMcpServers :: [String]
  , report04Revision :: String
  , report04DefinitionDigest :: String
  } deriving (Eq, Show)

data AssemblyError04 = AssemblyError04
  { assembly04PrimaryDiagnostics :: [ConfigDiagnostic]
  , assembly04CleanupDiagnostics :: [ConfigDiagnostic]
  , assemblyError04Report :: Maybe AssemblyReport04
  } deriving (Eq, Show)

data AssemblyHandle04 = AssemblyHandle04
  { assembly04Options :: A.AgentOptions
  , assembly04Report :: AssemblyReport04
  , assembly04Revision :: String
  , assembly04DefinitionDigest :: String
  , assembly04ClosedRef :: IORef Bool
  , assembly04CloseAction :: IO [ConfigDiagnostic]
  }
