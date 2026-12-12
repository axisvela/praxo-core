module Praxo.Experimental.PortableConfig
  ( PortableStatus(..)
  , PortableReport(..)
  , PortableConfig(..)
  , validate
  , load
  , allowsTool
  ) where

import Data.List (elemIndex)
import Data.Maybe (fromMaybe)
import Praxo.Json (Json(..), parseJson)

data PortableStatus
  = PortableOk
  | InvalidJson
  | InvalidSchema
  | InvalidSemantics
  deriving (Eq, Show)

data PortableReport = PortableReport
  { portableCode :: String
  , portablePath :: String
  } deriving (Eq, Show)

data PortableConfig = PortableConfig
  { portableRoot :: Json
  , localId :: String
  , appName :: String
  , appDescription :: String
  , modelId :: String
  , logLevel :: String
  , profileMode :: String
  , profileEffort :: String
  } deriving (Eq, Show)

getField :: String -> Json -> Maybe Json
getField key (JObject fields) = lookup key (reverse fields)
getField _ _ = Nothing

textAt :: String -> Json -> String
textAt key value =
  case getField key value of
    Just (JString text) -> text
    _ -> ""

isObject :: Json -> Bool
isObject (JObject _) = True
isObject _ = False

isArray :: Json -> Bool
isArray (JArray _) = True
isArray _ = False

isString :: Json -> Bool
isString (JString _) = True
isString _ = False

isBool :: Json -> Bool
isBool (JBool _) = True
isBool _ = False

onlyKeys :: Json -> [String] -> Bool
onlyKeys (JObject fields) allowed = all (\(key, _) -> key `elem` allowed) fields
onlyKeys _ _ = False

isAsciiDigit :: Char -> Bool
isAsciiDigit c = c >= '0' && c <= '9'

isAsciiAlnum :: Char -> Bool
isAsciiAlnum c =
  isAsciiDigit c || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')

isSpaceChar :: Char -> Bool
isSpaceChar c = c == ' ' || c == '\t' || c == '\n' || c == '\r'

tokenText :: String -> Bool
tokenText [] = False
tokenText (first:rest) =
  not (isSpaceChar first) &&
  case reverse rest of
    [] -> True
    (final:_) -> not (isSpaceChar final)

identSegment :: String -> Bool
identSegment segment =
  not (null segment) && all (\c -> isAsciiAlnum c || c == '_') segment

idText :: String -> Bool
idText text =
  let n = length text
  in n >= 3 &&
     (case [index | index <- [0 .. n - 3],
                    text !! index == '.',
                    text !! (index + 1) == 'v',
                    isAsciiDigit (text !! (index + 2))] of
        [] -> False
        indices ->
          let version = last indices
              dot = elemIndex '.' text
          in version > 0 &&
             maybe False (< version) dot &&
             all isAsciiDigit (drop (version + 2) text) &&
             segments text version)
  where
    segments value versionIndex =
      let check start index
            | index > versionIndex = True
            | index == versionIndex || value !! index == '.' =
                identSegment (take (index - start) (drop start value)) &&
                check (index + 1) (index + 1)
            | otherwise = check start (index + 1)
      in check 0 0

modelText :: String -> Bool
modelText text =
  case text of
    [] -> False
    (first:rest) -> isAsciiAlnum first && all allowed rest
  where
    allowed c =
      isAsciiAlnum c || c == '.' || c == '_' || c == ':' || c == '/' || c == '-'

toolText :: String -> Bool
toolText text = not (null text) && all allowed text
  where
    allowed c = isAsciiAlnum c || c == '_' || c == '.' || c == ':' || c == '-'

enumValue :: Json -> [String] -> Bool
enumValue value allowed =
  case value of
    JString text -> text `elem` allowed
    _ -> False

schemaFail :: String -> Either PortableReport a
schemaFail path = Left (PortableReport "INVALID_SCHEMA" path)

semanticsFail :: String -> Either PortableReport a
semanticsFail path = Left (PortableReport "INVALID_SEMANTICS" path)

schemaApp :: Json -> Either PortableReport ()
schemaApp root = do
  app <- maybe (schemaFail "app") Right (getField "app" root)
  if onlyKeys app ["name", "description"] then Right () else schemaFail "app"
  if tokenText (textAt "name" app) then Right () else schemaFail "app.name"
  case getField "description" app of
    Just description | not (isString description) -> schemaFail "app.description"
    _ -> Right ()

schemaModel :: Json -> Either PortableReport ()
schemaModel root = do
  model <- maybe (schemaFail "model") Right (getField "model" root)
  if onlyKeys model ["id", "params"] then Right () else schemaFail "model"
  if modelText (textAt "id" model) then Right () else schemaFail "model.id"
  case getField "params" model of
    Nothing -> Right ()
    Just params ->
      case params of
        JObject entries ->
          if all scalarParam (map snd entries)
            then Right ()
            else schemaFail "model.params"
        _ -> schemaFail "model.params"
  where
    scalarParam value =
      case value of
        JObject _ -> False
        JArray _ -> False
        JNull -> False
        _ -> True

schemaTool :: Json -> Either PortableReport ()
schemaTool tool = do
  if onlyKeys tool ["name", "description", "inputSchema", "approval"]
    then Right ()
    else schemaFail "tools"
  if toolText (textAt "name" tool) then Right () else schemaFail "tools[].name"
  case getField "description" tool of
    Just description | not (isString description) -> schemaFail "tools[].description"
    _ -> Right ()
  case getField "inputSchema" tool of
    Just schema | not (isObject schema || isArray schema || isBool schema) ->
      schemaFail "tools[].inputSchema"
    _ -> Right ()
  case getField "approval" tool of
    Just approval | not (isObject approval) -> schemaFail "tools[].approval"
    _ -> Right ()

schemaTools :: Json -> Either PortableReport ()
schemaTools root =
  case getField "tools" root of
    Nothing -> Right ()
    Just (JArray tools) -> mapM_ schemaTool tools
    Just _ -> schemaFail "tools"

schemaServer :: Json -> Either PortableReport ()
schemaServer server = do
  if onlyKeys server ["ref", "transport"] then Right () else schemaFail "mcp_servers"
  if tokenText (textAt "ref" server) then Right () else schemaFail "mcp_servers[].ref"
  case getField "transport" server of
    Just transport | not (enumValue transport ["stdio", "http", "sse"]) ->
      schemaFail "mcp_servers[].transport"
    _ -> Right ()

schemaMcp :: Json -> Either PortableReport ()
schemaMcp root =
  case getField "mcp_servers" root of
    Nothing -> Right ()
    Just (JObject servers) -> mapM_ (schemaServer . snd) servers
    Just _ -> schemaFail "mcp_servers"

schemaPolicy :: Json -> Either PortableReport ()
schemaPolicy root =
  case getField "policy" root of
    Nothing -> Right ()
    Just policy -> do
      if onlyKeys policy ["file"] then Right () else schemaFail "policy"
      case getField "file" policy of
        Just file | not (isString file) -> schemaFail "policy.file"
        _ -> Right ()

schemaObservability :: Json -> Either PortableReport ()
schemaObservability root =
  case getField "observability" root of
    Nothing -> Right ()
    Just observability -> do
      if onlyKeys observability ["log_level"]
        then Right ()
        else schemaFail "observability"
      case getField "log_level" observability of
        Just level | not (enumValue level ["debug", "info", "warn", "error"]) ->
          schemaFail "observability.log_level"
        _ -> Right ()

schemaProfile :: Json -> Either PortableReport ()
schemaProfile root =
  case getField "profile" root of
    Nothing -> Right ()
    Just profile -> do
      if onlyKeys profile ["mode", "effort"] then Right () else schemaFail "profile"
      case getField "mode" profile of
        Just mode | not (enumValue mode ["neutral", "react", "reflexion"]) ->
          schemaFail "profile.mode"
        _ -> Right ()
      case getField "effort" profile of
        Just effort | not (enumValue effort ["low", "medium", "high"]) ->
          schemaFail "profile.effort"
        _ -> Right ()

schemaExtensions :: Json -> Either PortableReport ()
schemaExtensions root =
  case getField "extensions" root of
    Nothing -> Right ()
    Just (JArray extensions) -> mapM_ schemaExtension extensions
    Just _ -> schemaFail "extensions"
  where
    schemaExtension extension = do
      if onlyKeys extension ["id", "required", "config"]
        then Right ()
        else schemaFail "extensions"
      if idText (textAt "id" extension)
        then Right ()
        else schemaFail "extensions[].id"
      case getField "required" extension of
        Just required | not (isBool required) -> schemaFail "extensions[].required"
        _ -> Right ()

schemaRoot :: Json -> Either PortableReport ()
schemaRoot root = do
  if onlyKeys root
       ["localId", "core_config_version", "app", "model", "tools", "policy",
        "mcp_servers", "observability", "extensions", "profile"]
    then Right ()
    else schemaFail "config"
  if tokenText (textAt "localId" root) then Right () else schemaFail "localId"
  if textAt "core_config_version" root == "1.0"
    then Right ()
    else schemaFail "core_config_version"
  schemaApp root
  schemaModel root
  schemaTools root
  schemaMcp root
  schemaPolicy root
  schemaObservability root
  schemaProfile root
  schemaExtensions root

hasDuplicateKeys :: Json -> Bool
hasDuplicateKeys (JObject fields) =
  duplicateOnList [] fields || any (hasDuplicateKeys . snd) fields
  where
    duplicateOnList _ [] = False
    duplicateOnList seen ((key, _):rest) =
      key `elem` seen || duplicateOnList (key:seen) rest
hasDuplicateKeys (JArray items) = any hasDuplicateKeys items
hasDuplicateKeys _ = False

semanticsTools :: Json -> Either PortableReport ()
semanticsTools root =
  case getField "tools" root of
    Just (JArray tools) -> loop [] tools
    _ -> Right ()
  where
    loop _ [] = Right ()
    loop seen (tool:rest) =
      let name = textAt "name" tool
      in if name `elem` seen
           then schemaFail "tools[].name"
           else loop (name:seen) rest

semanticsIdentity :: Json -> Either PortableReport ()
semanticsIdentity root =
  case getField "app" root of
    Just app | textAt "name" app == textAt "localId" root ->
      semanticsFail "app.name"
    _ -> Right ()

semanticsExtensions :: (String -> Bool) -> Json -> Either PortableReport ()
semanticsExtensions known root =
  case getField "extensions" root of
    Just (JArray extensions) -> loop [] extensions
    _ -> Right ()
  where
    loop _ [] = Right ()
    loop seen (extension:rest) =
      let identifier = textAt "id" extension
          required =
            case getField "required" extension of
              Just (JBool False) -> False
              _ -> True
      in if identifier `elem` seen
           then semanticsFail "extensions[].id"
           else if required && not (known identifier)
             then semanticsFail "extensions[].id"
             else loop (identifier:seen) rest

validateDocument :: (String -> Bool) -> Json -> Either PortableReport ()
validateDocument known root = do
  schemaRoot root
  semanticsTools root
  semanticsIdentity root
  semanticsExtensions known root

validate :: Maybe (String -> Bool) -> String -> (PortableStatus, PortableReport)
validate known text =
  case parseJson text of
    Left _ -> invalidJsonReport
    Right root
      | hasDuplicateKeys root -> invalidJsonReport
      | otherwise ->
          case validateDocument (fromMaybe (const False) known) root of
            Left report ->
              (if portableCode report == "INVALID_SCHEMA"
                 then InvalidSchema
                 else InvalidSemantics,
               report)
            Right () -> (PortableOk, PortableReport "" "")
  where
    invalidJsonReport = (InvalidJson, PortableReport "INVALID_JSON" "config")

emptyConfig :: PortableConfig
emptyConfig = PortableConfig JNull "" "" "" "" "" "" ""

configFrom :: Json -> PortableConfig
configFrom root =
  PortableConfig
    { portableRoot = root
    , localId = textAt "localId" root
    , appName = textAt "name" app
    , appDescription = textAt "description" app
    , modelId = textAt "id" model
    , logLevel = textAt "log_level" observability
    , profileMode = textAt "mode" profile
    , profileEffort = textAt "effort" profile
    }
  where
    app = fromMaybe JNull (getField "app" root)
    model = fromMaybe JNull (getField "model" root)
    observability = fromMaybe JNull (getField "observability" root)
    profile = fromMaybe JNull (getField "profile" root)

load
  :: Maybe (String -> Bool)
  -> String
  -> (PortableStatus, PortableConfig, PortableReport)
load known text =
  case validate known text of
    (PortableOk, report) ->
      case parseJson text of
        Left _ -> (InvalidJson, emptyConfig, report)
        Right root -> (PortableOk, configFrom root, report)
    (status, report) -> (status, emptyConfig, report)

allowsTool :: PortableConfig -> String -> Bool
allowsTool config name =
  case getField "tools" (portableRoot config) of
    Just (JArray tools) -> any (\tool -> textAt "name" tool == name) tools
    _ -> False
