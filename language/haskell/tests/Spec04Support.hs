{-# LANGUAGE CPP #-}
module Spec04Support
  ( spec04ModuleOrigin
  , spec04SpecRoot
  , spec04PortableRoot
  , readSpec04Bytes
  , readSpec04Text
  , readSpec04Json
  , governanceFixture
  , configurationFixture
  , configManifestFixture
  , delegationFixture
  , assert04
  , promote04
  , jsonStringArray04
  , jsonOptionalString04
  , jsonField04
  , deepPatch04
  , ScriptModel04(..)
  , newScriptModel04
  , runScriptModel04
  , scriptModelCalls04
  , oneToolModel04
  , EventLog04
  , newEventLog04
  , emitEventLog04
  , eventLogItems04
  , agentBase04
  , allowPolicy04
  , denyToolsPolicy04
  , staticResponseModel04
  ) where

import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Directory (doesFileExist, getCurrentDirectory)
import System.Environment (lookupEnv)
import System.FilePath ((</>), takeDirectory)

import qualified Praxo.Agent as A
import Praxo.Contract04.Config (promoteContractVersionBytes)
import Praxo.Contract04.Json (mergeJsonObject)
import Praxo.Json (Json(..), asArray, asString, field, parseJson)

spec04ModuleOrigin :: String
spec04ModuleOrigin = __FILE__

governanceFile :: String
governanceFile = "governance.json"

configurationFile :: String
configurationFile = "configuration.json"

configManifestFile :: String
configManifestFile = "config-manifest.json"

delegationFile :: String
delegationFile = "delegation.json"

isSpecRoot04 :: FilePath -> IO Bool
isSpecRoot04 path = doesFileExist (path </> "contract-0.4.0" </> governanceFile)

spec04SpecRoot :: IO FilePath
spec04SpecRoot = do
    override <- lookupEnv "PRAXO_SPEC_ROOT"
    case override of
        Just configured -> resolveConfigured configured
        Nothing -> searchFrom =<< getCurrentDirectory
  where
    resolveConfigured configured = do
        direct <- isSpecRoot04 configured
        nested <- isSpecRoot04 (configured </> "spec")
        if direct then pure configured
            else if nested then pure (configured </> "spec")
            else fail ("configured PRAXO_SPEC_ROOT missing contract-0.4.0: " ++ configured)
    searchFrom directory = do
        foundNested <- isSpecRoot04 (directory </> "spec")
        foundDirect <- isSpecRoot04 directory
        if foundNested then pure (directory </> "spec")
            else if foundDirect then pure directory
            else do
                let parent = takeDirectory directory
                if parent == directory
                    then fail ("active spec fixtures not found from cwd " ++ directory)
                    else searchFrom parent

spec04PortableRoot :: IO FilePath
spec04PortableRoot = (</> "portable-config") <$> spec04SpecRoot

readSpec04Bytes :: FilePath -> IO BS.ByteString
readSpec04Bytes relative = do
    root <- spec04SpecRoot
    BS.readFile (root </> relative)

readSpec04Text :: FilePath -> IO String
readSpec04Text relative = do
    root <- spec04SpecRoot
    bytes <- BS.readFile (root </> relative)
    case TE.decodeUtf8' bytes of
        Right text -> pure (T.unpack text)
        Left _ -> fail ("invalid UTF-8 fixture: " ++ relative)

readSpec04Json :: FilePath -> IO Json
readSpec04Json relative = do
    text <- readSpec04Text relative
    case parseJson text of
        Right value -> pure value
        Left problem -> fail ("invalid fixture JSON " ++ relative ++ ": " ++ problem)

governanceFixture :: IO Json
governanceFixture = readSpec04Json ("contract-0.4.0" </> governanceFile)

configurationFixture :: IO Json
configurationFixture = readSpec04Json ("contract-0.4.0" </> configurationFile)

configManifestFixture :: IO Json
configManifestFixture = readSpec04Json ("contract-0.4.0" </> configManifestFile)

delegationFixture :: IO Json
delegationFixture = readSpec04Json ("contract-0.4.0" </> delegationFile)

assert04 :: String -> Bool -> IO ()
assert04 label condition =
    if condition then pure () else fail ("SPEC04 check failed: " ++ label)

promote04 :: BS.ByteString -> BS.ByteString
promote04 = promoteContractVersionBytes

jsonStringArray04 :: Json -> [String]
jsonStringArray04 value = [ asString item | item <- asArray value, case item of JString _ -> True; _ -> False ]

jsonOptionalString04 :: String -> Json -> Maybe String
jsonOptionalString04 key value = case field key value of
    JString text -> Just text
    _ -> Nothing

jsonField04 :: String -> Json -> Json
jsonField04 = field

deepPatch04 :: Json -> Json -> Json
deepPatch04 = mergeJsonObject

data ScriptModel04 = ScriptModel04
  { scriptModelSteps :: IORef [Json]
  , scriptModelCallsRef :: IORef Int
  , scriptModelHistoryRef :: IORef [[A.Message]]
  }

newScriptModel04 :: [Json] -> IO ScriptModel04
newScriptModel04 steps = ScriptModel04
    <$> newIORef steps
    <*> newIORef 0
    <*> newIORef []

runScriptModel04 :: ScriptModel04 -> [A.Message] -> IO (Either A.AgentError A.Response)
runScriptModel04 model messages = do
    modifyIORef' (scriptModelCallsRef model) (+ 1)
    modifyIORef' (scriptModelHistoryRef model) (++ [messages])
    steps <- readIORef (scriptModelSteps model)
    case steps of
        [] -> pure (Left (A.AgentError "SCRIPT_EXHAUSTED" "script model exhausted"))
        step:rest -> do
            writeIORef (scriptModelSteps model) rest
            let calls = [ A.ToolCall (asString (field "id" item)) (asString (field "name" item)) (field "arguments" item)
                        | item <- asArray (field "toolCalls" step) ]
                content = asString (field "content" step)
            pure (Right (A.Response content calls 0 0))

scriptModelCalls04 :: ScriptModel04 -> IO Int
scriptModelCalls04 = readIORef . scriptModelCallsRef

oneToolModel04 :: String -> Json -> IO ScriptModel04
oneToolModel04 toolName arguments = do
    let call = JObject
            [ ("id", JString "c1")
            , ("name", JString toolName)
            , ("arguments", arguments)
            ]
        first = JObject [("toolCalls", JArray [call])]
        second = JObject [("content", JString "done")]
    newScriptModel04 [first, second]

staticResponseModel04 :: String -> [A.Message] -> IO (Either A.AgentError A.Response)
staticResponseModel04 content _ = pure (Right (A.Response content [] 0 0))

type EventLog04 = IORef [String]

newEventLog04 :: IO EventLog04
newEventLog04 = newIORef []

emitEventLog04 :: EventLog04 -> String -> IO (Either A.AgentError ())
emitEventLog04 ref name = do
    modifyIORef' ref (++ [name])
    pure (Right ())

eventLogItems04 :: EventLog04 -> IO [String]
eventLogItems04 = readIORef

allowPolicy04 :: A.Action -> Bool
allowPolicy04 _ = True

denyToolsPolicy04 :: A.Action -> Bool
denyToolsPolicy04 action = A.actionKind action /= "tool.invoke"

agentBase04
    :: ([A.Message] -> IO (Either A.AgentError A.Response))
    -> (A.ToolCall -> IO (Either A.AgentError Json))
    -> (String -> IO (Either A.AgentError ()))
    -> A.AgentOptions
agentBase04 model tool sink = A.AgentOptions
    { A.generate = model
    , A.invoke = tool
    , A.emit = sink
    , A.maxSteps = 4
    , A.maxTokens = 0
    , A.policy = Nothing
    , A.allowedTools = []
    , A.requirePolicy = False
    , A.requireToolScope = False
    , A.runId = "run-spec04"
    , A.sessionId = "session-spec04"
    , A.interruptOn = []
    , A.onInterruptDecision = Nothing
    , A.onInterrupt = Nothing
    , A.beforeTool = Nothing
    , A.onDelta = Nothing
    , A.generateStream = Nothing
    , A.onStream = Nothing
    , A.deadline = Nothing
    , A.outcomeLedger = Nothing
    }
