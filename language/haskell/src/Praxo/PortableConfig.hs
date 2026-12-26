module Praxo.PortableConfig
  ( Diagnostic(..)
  , PortableConfig(..)
  , AgentSpec(..)
  , ModelSpec(..)
  , Credentials(..)
  , Governance(..)
  , PolicySpec(..)
  , ToolScopeSpec(..)
  , ToolSpec(..)
  , ExtensionSpec(..)
  , validateBytes
  , validate
  , validateFile
  , loadBytes
  , load
  , loadFile
  ) where

import Control.Exception (IOException, try)
import Data.Char (isAlpha, isAlphaNum, isAsciiLower, isDigit, isSpace)
import Data.List (sortOn)
import Data.Maybe (fromMaybe)
import Data.Ratio (denominator, numerator)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.IO (IOMode(ReadMode), withBinaryFile)

import Praxo.Json

apiVersionValue :: String
apiVersionValue = "praxo.config/v1"

supportedContractVersion :: String
supportedContractVersion = "0.3.0"

maxPortableInt :: Integer
maxPortableInt = 2147483647

maxInputBytes :: Int
maxInputBytes = 1048576

data Diagnostic = Diagnostic
  { diagnosticStage :: String
  , diagnosticCode :: String
  , diagnosticPath :: [String]
  , diagnosticMessage :: String
  } deriving (Eq, Show)

data PortableConfig = PortableConfig
  { portableApiVersion :: String
  , portableContractVersion :: String
  , portableAgent :: AgentSpec
  , portableExtensions :: [ExtensionSpec]
  , portableMcpServers :: [(String, Bool, [String], String)]
  } deriving (Eq, Show)

data AgentSpec = AgentSpec
  { agentModel :: ModelSpec
  , agentGovernance :: Governance
  , agentTools :: [ToolSpec]
  , agentMaxSteps :: Maybe Int
  , agentRequirements :: [String]
  } deriving (Eq, Show)

data ModelSpec = ModelSpec
  { modelAdapter :: String
  , modelName :: String
  , modelBaseUrl :: Maybe String
  , modelCredentials :: Maybe Credentials
  , modelTimeoutMs :: Maybe Int
  } deriving (Eq, Show)

data Credentials = Credentials
  { credentialApiKeyEnv :: String
  } deriving (Eq, Show)

data Governance = Governance
  { governancePolicy :: Maybe PolicySpec
  , governanceToolScope :: ToolScopeSpec
  } deriving (Eq, Show)

data PolicySpec = PolicySpec
  { policyMode :: String
  , policyBinding :: Maybe String
  } deriving (Eq, Show)

data ToolScopeSpec = ToolScopeSpec
  { toolScopeMode :: String
  , toolScopeNames :: [String]
  } deriving (Eq, Show)

data ToolSpec = ToolSpec
  { toolSpecName :: String
  , toolSpecBinding :: String
  } deriving (Eq, Show)

data ExtensionSpec = ExtensionSpec
  { extensionId :: String
  , extensionRequired :: Bool
  , extensionConfig :: Json
  } deriving (Eq, Show)

diag :: String -> String -> [String] -> String -> Diagnostic
diag stage code path message = Diagnostic stage code path message

parseDiag :: String -> String -> Diagnostic
parseDiag code message = diag "parse" code [] message

schemaDiag :: [String] -> String -> Diagnostic
schemaDiag path message = diag "schema" "CONFIG_SCHEMA_INVALID" path message

semanticDiag :: String -> [String] -> String -> Diagnostic
semanticDiag code path message = diag "semantics" code path message

validateBytes :: Bool -> BS.ByteString -> [Diagnostic]
validateBytes allowNoPolicy bytes =
  case parseDocument bytes of
    Left item -> [item]
    Right document -> sortDiagnostics (schemaDiagnostics document ++ semanticDiagnostics allowNoPolicy document)

validate :: Bool -> String -> [Diagnostic]
validate allowNoPolicy text = validateBytes allowNoPolicy (TE.encodeUtf8 (T.pack text))

readLimited :: FilePath -> IO (Either IOException BS.ByteString)
readLimited path = try (withBinaryFile path ReadMode (\handle -> BS.hGet handle (maxInputBytes + 1))) :: IO (Either IOException BS.ByteString)

validateFile :: Bool -> FilePath -> IO [Diagnostic]
validateFile allowNoPolicy path = do
  result <- readLimited path
  case result of
    Left errorValue -> pure [parseDiag "CONFIG_JSON_INVALID" (show errorValue)]
    Right bytes -> pure (validateBytes allowNoPolicy bytes)

loadBytes :: Bool -> BS.ByteString -> Either [Diagnostic] PortableConfig
loadBytes allowNoPolicy bytes =
  case validateBytes allowNoPolicy bytes of
    [] -> case parseDocument bytes of
      Left item -> Left [item]
      Right document -> Right (configFrom document)
    diagnostics -> Left diagnostics

load :: Bool -> String -> Either [Diagnostic] PortableConfig
load allowNoPolicy text = loadBytes allowNoPolicy (TE.encodeUtf8 (T.pack text))

loadFile :: Bool -> FilePath -> IO (Either [Diagnostic] PortableConfig)
loadFile allowNoPolicy path = do
  result <- readLimited path
  case result of
    Left errorValue -> pure (Left [parseDiag "CONFIG_JSON_INVALID" (show errorValue)])
    Right bytes -> pure (loadBytes allowNoPolicy bytes)

sortDiagnostics :: [Diagnostic] -> [Diagnostic]
sortDiagnostics = sortOn (\item ->
  (stageOrder (diagnosticStage item), diagnosticPath item, diagnosticCode item))
  where
    stageOrder stage = case stage of
      "parse" -> (0 :: Int)
      "schema" -> 1
      "semantics" -> 2
      "binding" -> 3
      _ -> 4

parseDocument :: BS.ByteString -> Either Diagnostic Json
parseDocument bytes
  | BS.length bytes > maxInputBytes = Left (parseDiag "CONFIG_JSON_TOO_LARGE" "configuration exceeds the input limit")
  | otherwise = case TE.decodeUtf8' bytes of
      Left _ -> Left (parseDiag "CONFIG_JSON_INVALID_UTF8" "configuration is not valid UTF-8")
      Right decoded ->
        let text = T.unpack decoded
        in case parseJson text of
          Right value ->
            if hasDuplicateKeys value
              then Left (parseDiag "CONFIG_JSON_DUPLICATE_KEY" "duplicate JSON key")
              else case value of
                JObject _ -> Right value
                _ -> Left (parseDiag "CONFIG_JSON_NOT_OBJECT" "configuration must be a JSON object")
          Left _ ->
            if hasTrailingValue text
              then Left (parseDiag "CONFIG_JSON_TRAILING" "configuration has trailing data")
              else Left (parseDiag "CONFIG_JSON_INVALID" "configuration is not valid JSON")

hasDuplicateKeys :: Json -> Bool
hasDuplicateKeys (JObject fields) =
  duplicateKeys fields || any (hasDuplicateKeys . snd) fields
  where
    duplicateKeys [] = False
    duplicateKeys ((key, _):rest) = key `elem` map fst rest || duplicateKeys rest
hasDuplicateKeys (JArray items) = any hasDuplicateKeys items
hasDuplicateKeys _ = False

hasTrailingValue :: String -> Bool
hasTrailingValue text =
  case topLevelEnd text of
    Nothing -> False
    Just end ->
      let prefix = take end text
          suffix = drop end text
          trimmed = dropWhile isSpace suffix
      in not (null trimmed) && case parseJson prefix of
        Right _ -> True
        Left _ -> False

topLevelEnd :: String -> Maybe Int
topLevelEnd text =
  let start = length (takeWhile isSpace text)
      rest = drop start text
  in case rest of
      [] -> Nothing
      first: _ -> case first of
        '{' -> scanContainer text start
        '[' -> scanContainer text start
        '"' -> scanString text start
        _ -> scanPrimitive text start

scanContainer :: String -> Int -> Maybe Int
scanContainer text start = go start (0 :: Int) False False
  where
    go index depth quoted escaped
      | index >= length text = Nothing
      | otherwise =
          let current = text !! index
          in if quoted
               then if escaped
                      then go (index + 1) depth True False
                      else if current == '\\'
                        then go (index + 1) depth True True
                        else if current == '"'
                          then go (index + 1) depth False False
                          else go (index + 1) depth True False
               else case current of
                 '"' -> go (index + 1) depth True False
                 '{' -> go (index + 1) (depth + 1) False False
                 '[' -> go (index + 1) (depth + 1) False False
                 '}' -> if depth == 1 then Just (index + 1) else go (index + 1) (depth - 1) False False
                 ']' -> if depth == 1 then Just (index + 1) else go (index + 1) (depth - 1) False False
                 _ -> go (index + 1) depth False False

scanString :: String -> Int -> Maybe Int
scanString text start = go (start + 1) False
  where
    go index escaped
      | index >= length text = Nothing
      | escaped = go (index + 1) False
      | text !! index == '\\' = go (index + 1) True
      | text !! index == '"' = Just (index + 1)
      | otherwise = go (index + 1) False

scanPrimitive :: String -> Int -> Maybe Int
scanPrimitive text start =
  let token = takeWhile (not . isSpace) (drop start text)
  in if null token then Nothing else Just (start + length token)

lookupField :: String -> Json -> Maybe Json
lookupField key (JObject fields) = lookup key fields
lookupField _ _ = Nothing

hasField :: String -> Json -> Bool
hasField key value = case lookupField key value of
  Just _ -> True
  Nothing -> False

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

isInteger :: Json -> Maybe Integer
isInteger (JNumber value)
  | denominator value == 1 = Just (toInteger (numerator value))
isInteger _ = Nothing

hasNull :: Json -> Bool
hasNull JNull = True
hasNull (JObject fields) = any (hasNull . snd) fields
hasNull (JArray items) = any hasNull items
hasNull _ = False

unknownFields :: Json -> [String] -> [String] -> [Diagnostic]
unknownFields value allowed prefix =
  [ schemaDiag (prefix ++ [key]) "unknown field"
  | (key, _) <- asObject value
  , key `notElem` allowed
  ]

isSemver :: String -> Bool
isSemver text = case splitOn '.' text of
  [major, minor, patch] -> all nonEmptyDigits [major, minor, patch]
  _ -> False
  where
    nonEmptyDigits part = not (null part) && all isDigit part

isEnvName :: String -> Bool
isEnvName [] = False
isEnvName (first:rest) =
  (isAsciiLower first || isAlpha first || first == '_')
    && all (\c -> isAlphaNum c || c == '_') rest

isRequirement :: String -> Bool
isRequirement [] = False
isRequirement (first:rest) =
  (isAsciiLower first || isDigit first)
    && all (\c -> isAsciiLower c || isDigit c || c == '.' || c == '-') rest

isMcpServerId :: String -> Bool
isMcpServerId text = case splitOn '.' text of
  parts | length parts >= 2 ->
    let firstPart = head parts
        middleParts = init (tail parts)
        lastPart = last parts
    in validFirst firstPart
         && all validMiddle middleParts
         && validLast lastPart
  _ -> False
  where
    validFirst [] = False
    validFirst (c:rest) = isAsciiLower c && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validMiddle [] = False
    validMiddle (c:rest) = (isAsciiLower c || isDigit c) && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validLast ('v':digits) = not (null digits) && all isDigit digits
    validLast _ = False

isExtensionId :: String -> Bool
isExtensionId text = case splitOn '.' text of
  parts | length parts >= 3 ->
    let firstPart = head parts
        middleParts = init (tail parts)
        lastPart = last parts
    in validFirst firstPart
         && all validMiddle middleParts
         && validLast lastPart
  _ -> False
  where
    validFirst [] = False
    validFirst (c:rest) = isAsciiLower c && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validMiddle [] = False
    validMiddle (c:rest) = (isAsciiLower c || isDigit c) && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validLast ('v':digits) = not (null digits) && all isDigit digits
    validLast _ = False

splitOn :: Char -> String -> [String]
splitOn delimiter text =
  case break (== delimiter) text of
    (part, []) -> [part]
    (part, _:rest) -> part : splitOn delimiter rest

bindingSafe :: String -> Bool
bindingSafe value =
  not (null value)
    && not (head value == '.')
    && all (\token -> not (isInfix token value)) ["://", "/", "\\", " ", "\t", "\n"]
  where
    isInfix needle haystack = any (isPrefixOf needle) (tails haystack)
    isPrefixOf [] _ = True
    isPrefixOf _ [] = False
    isPrefixOf (a:as) (b:bs) = a == b && isPrefixOf as bs
    tails [] = [[]]
    tails value = value : tails (tail value)

schemaDiagnostics :: Json -> [Diagnostic]
schemaDiagnostics document = concat
  [ unknownFields document ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"] []
  , if hasNull document then [schemaDiag [] "null is not a supported value"] else []
  , case lookupField "apiVersion" document of
      Just (JString value) | value == apiVersionValue -> []
      _ -> [schemaDiag ["apiVersion"] "unsupported apiVersion"]
  , case lookupField "contractVersion" document of
      Just (JString value) | isSemver value -> []
      _ -> [schemaDiag ["contractVersion"] "contractVersion must be a semantic version"]
  , case lookupField "agent" document of
      Just agent@(JObject _) -> agentDiagnostics agent
      _ -> [schemaDiag ["agent"] "agent is required"]
  , extensionDiagnostics document
  , mcpServerDiagnostics document
  ]

agentDiagnostics :: Json -> [Diagnostic]
agentDiagnostics agent = concat
  [ unknownFields agent ["model", "governance", "tools", "limits", "requirements"] ["agent"]
  , modelDiagnostics agent
  , governanceDiagnostics agent
  , toolsDiagnostics agent
  , limitsDiagnostics agent
  , requirementsDiagnostics agent
  ]

modelDiagnostics :: Json -> [Diagnostic]
modelDiagnostics agent =
  case lookupField "model" agent of
    Just model@(JObject _) -> concat
      [ unknownFields model ["adapter", "model", "baseUrl", "credentials", "timeoutMs"] ["agent", "model"]
      , case lookupField "adapter" model of
          Just (JString value) | not (null value) -> []
          _ -> [schemaDiag ["agent", "model", "adapter"] "adapter is required"]
      , case lookupField "model" model of
          Just (JString value) | not (null value) -> []
          _ -> [schemaDiag ["agent", "model", "model"] "model is required"]
      , case lookupField "baseUrl" model of
          Nothing -> []
          Just (JString value) | take 7 value == "http://" || take 8 value == "https://" -> []
          _ -> [schemaDiag ["agent", "model", "baseUrl"] "baseUrl must be an HTTP(S) URL"]
      , credentialsDiagnostics model
      , case lookupField "timeoutMs" model of
          Nothing -> []
          Just value -> case isInteger value of
            Just integer | integer >= 1 && integer <= maxPortableInt -> []
            _ -> [schemaDiag ["agent", "model", "timeoutMs"] "timeoutMs is outside the portable range"]
      ]
    _ -> [schemaDiag ["agent", "model"] "model is required"]

credentialsDiagnostics :: Json -> [Diagnostic]
credentialsDiagnostics model =
  case lookupField "credentials" model of
    Nothing -> []
    Just credentials@(JObject _) -> concat
      [ unknownFields credentials ["apiKeyEnv"] ["agent", "model", "credentials"]
      , case lookupField "apiKeyEnv" credentials of
          Just (JString value) | isEnvName value -> []
          _ -> [schemaDiag ["agent", "model", "credentials", "apiKeyEnv"] "apiKeyEnv must be an environment variable name"]
      ]
    Just _ -> [schemaDiag ["agent", "model", "credentials"] "credentials must be an object"]

governanceDiagnostics :: Json -> [Diagnostic]
governanceDiagnostics agent =
  case lookupField "governance" agent of
    Just governance@(JObject _) -> concat
      [ unknownFields governance ["policy", "toolScope"] ["agent", "governance"]
      , policyDiagnostics governance
      , toolScopeDiagnostics governance
      ]
    _ -> [schemaDiag ["agent", "governance"] "governance is required"]

policyDiagnostics :: Json -> [Diagnostic]
policyDiagnostics governance =
  case lookupField "policy" governance of
    Nothing -> []
    Just policy@(JObject _) -> concat
      [ unknownFields policy ["mode", "binding"] ["agent", "governance", "policy"]
      , case lookupField "mode" policy of
          Just (JString "required") ->
            case lookupField "binding" policy of
              Just (JString value) | not (null value) -> []
              _ -> [schemaDiag ["agent", "governance", "policy", "binding"] "required policy needs a binding"]
          Just (JString "none") ->
            case lookupField "binding" policy of
              Just (JString value) | not (null value) -> [schemaDiag ["agent", "governance", "policy", "binding"] "no-policy mode must not set a binding"]
              _ -> []
          _ -> [schemaDiag ["agent", "governance", "policy", "mode"] "unsupported policy mode"]
      ]
    Just _ -> [schemaDiag ["agent", "governance", "policy"] "policy must be an object"]

toolScopeDiagnostics :: Json -> [Diagnostic]
toolScopeDiagnostics governance =
  case lookupField "toolScope" governance of
    Just scope@(JObject _) -> concat
      [ unknownFields scope ["mode", "names"] ["agent", "governance", "toolScope"]
      , case lookupField "mode" scope of
          Just (JString mode) | mode == "none" || mode == "all-registered" ->
            case lookupField "names" scope of
              Just value | not (emptyArray value) -> [schemaDiag ["agent", "governance", "toolScope", "names"] "names are not valid for this scope mode"]
              _ -> []
          Just (JString "named") ->
            case lookupField "names" scope of
              Just (JArray items) | not (null items) && all nonEmptyString items && uniqueStrings (map asString items) -> []
              _ -> [schemaDiag ["agent", "governance", "toolScope", "names"] "named scope needs non-empty names"]
          _ -> [schemaDiag ["agent", "governance", "toolScope", "mode"] "unsupported tool scope mode"]
      ]
    _ -> [schemaDiag ["agent", "governance", "toolScope"] "toolScope is required"]
  where
    nonEmptyString (JString value) = not (null value)
    nonEmptyString _ = False
    emptyArray (JArray items) = null items
    emptyArray _ = False

uniqueStrings :: [String] -> Bool
uniqueStrings [] = True
uniqueStrings (item:rest) = item `notElem` rest && uniqueStrings rest

toolsDiagnostics :: Json -> [Diagnostic]
toolsDiagnostics agent =
  case lookupField "tools" agent of
    Nothing -> []
    Just (JArray items) -> concatMap toolDiagnostics (zip [0..] items)
    Just _ -> [schemaDiag ["agent", "tools"] "tools must be an array"]
  where
    toolDiagnostics (index, item@(JObject _)) = concat
      [ unknownFields item ["name", "binding"] ["agent", "tools", show index]
      , case lookupField "name" item of
          Just (JString value) | not (null value) -> []
          _ -> [schemaDiag ["agent", "tools", show index, "name"] "tool name is required"]
      , case lookupField "binding" item of
          Just (JString value) | not (null value) -> []
          _ -> [schemaDiag ["agent", "tools", show index, "binding"] "tool binding is required"]
      ]
    toolDiagnostics (index, _) = [schemaDiag ["agent", "tools", show index] "tool entry must be an object"]

limitsDiagnostics :: Json -> [Diagnostic]
limitsDiagnostics agent =
  case lookupField "limits" agent of
    Nothing -> []
    Just limits@(JObject _) -> concat
      [ unknownFields limits ["maxSteps"] ["agent", "limits"]
      , case lookupField "maxSteps" limits of
          Nothing -> []
          Just value -> case isInteger value of
            Just integer | integer >= 1 && integer <= maxPortableInt -> []
            _ -> [schemaDiag ["agent", "limits", "maxSteps"] "maxSteps is outside the portable range"]
      ]
    Just _ -> [schemaDiag ["agent", "limits"] "limits must be an object"]

requirementsDiagnostics :: Json -> [Diagnostic]
requirementsDiagnostics agent =
  case lookupField "requirements" agent of
    Nothing -> []
    Just (JArray items) -> go 0 [] items
    Just _ -> [schemaDiag ["agent", "requirements"] "requirements must be an array"]
  where
    go _ _ [] = []
    go index seen (item:rest) = case item of
      JString value | isRequirement value ->
        if value `elem` seen
          then schemaDiag ["agent", "requirements", show index] "duplicate capability identifier" : go (index + 1) seen rest
          else go (index + 1) (value:seen) rest
      _ -> schemaDiag ["agent", "requirements", show index] "invalid capability identifier" : go (index + 1) seen rest

extensionDiagnostics :: Json -> [Diagnostic]
extensionDiagnostics document =
  case lookupField "extensions" document of
    Nothing -> []
    Just (JArray items) -> concatMap entry (zip [0..] items)
    Just _ -> [schemaDiag ["extensions"] "extensions must be an array"]
  where
    entry (index, item@(JObject _)) = concat
      [ unknownFields item ["id", "required", "config"] ["extensions", show index]
      , case lookupField "id" item of
          Just (JString value) | isExtensionId value -> []
          _ -> [schemaDiag ["extensions", show index, "id"] "extension id must be a versioned stable identifier"]
      , case lookupField "required" item of
          Nothing -> []
          Just (JBool _) -> []
          _ -> [schemaDiag ["extensions", show index, "required"] "required must be a boolean"]
      , case lookupField "config" item of
          Nothing -> []
          Just (JObject _) -> []
          _ -> [schemaDiag ["extensions", show index, "config"] "extension config must be a JSON object"]
      ]
    entry (index, _) = [schemaDiag ["extensions", show index] "extension entry must be an object"]

mcpServerDiagnostics :: Json -> [Diagnostic]
mcpServerDiagnostics document =
  case lookupField "mcpServers" document of
    Nothing -> []
    Just (JArray items) -> concatMap entry (zip [0..] items)
    Just _ -> [schemaDiag ["mcpServers"] "mcpServers must be an array"]
  where
    allowedCapabilities = ["tools.list", "tools.call", "tools.read"]
    entry (index, item@(JObject _)) = concat
      [ unknownFields item ["id", "transport", "required", "capabilities", "binding"] ["mcpServers", show index]
      , case lookupField "id" item of
          Just (JString value) | isMcpServerId value -> []
          _ -> [schemaDiag ["mcpServers", show index, "id"] "MCP server id must be a versioned stable identifier"]
      , case lookupField "transport" item of
          Just (JString "host-bound") -> []
          _ -> [schemaDiag ["mcpServers", show index, "transport"] "only host-bound MCP transport is supported"]
      , case lookupField "required" item of
          Nothing -> []
          Just (JBool _) -> []
          _ -> [schemaDiag ["mcpServers", show index, "required"] "required must be a boolean"]
      , case lookupField "binding" item of
          Just (JString value) | not (null value) -> []
          _ -> [schemaDiag ["mcpServers", show index, "binding"] "MCP server binding is required"]
      , case lookupField "capabilities" item of
          Nothing -> []
          Just (JArray caps) ->
            let go _ _ [] = []
                go capIndex seen (cap:rest) = case cap of
                  JString value
                    | value `notElem` allowedCapabilities ->
                        schemaDiag ["mcpServers", show index, "capabilities", show capIndex] "unsupported MCP capability" : go (capIndex + 1) seen rest
                    | value `elem` seen ->
                        schemaDiag ["mcpServers", show index, "capabilities", show capIndex] "duplicate MCP capability" : go (capIndex + 1) seen rest
                    | otherwise -> go (capIndex + 1) (value:seen) rest
                  _ -> schemaDiag ["mcpServers", show index, "capabilities", show capIndex] "unsupported MCP capability" : go (capIndex + 1) seen rest
            in go (0 :: Int) [] caps
          Just _ -> [schemaDiag ["mcpServers", show index, "capabilities"] "capabilities must be an array"]
      ]
    entry (index, _) = [schemaDiag ["mcpServers", show index] "MCP server entry must be an object"]

semanticDiagnostics :: Bool -> Json -> [Diagnostic]
semanticDiagnostics allowNoPolicy document = concat
  [ contractSemantics document
  , policySemantics allowNoPolicy document
  , toolSemantics document
  , scopeSemantics document
  , extensionSemantics document
  , mcpServerSemantics document
  ]

contractSemantics :: Json -> [Diagnostic]
contractSemantics document =
  case lookupField "contractVersion" document of
    Just (JString value)
      | isSemver value && value /= supportedContractVersion ->
          [semanticDiag "CONFIG_CONTRACT_UNSUPPORTED" ["contractVersion"]
              "execution contract is not supported by this implementation"]
    _ -> []

policySemantics :: Bool -> Json -> [Diagnostic]
policySemantics allowNoPolicy document =
  let agent = fromMaybe (JObject []) (lookupField "agent" document)
      governance = fromMaybe (JObject []) (lookupField "governance" agent)
  in case lookupField "policy" governance of
      Nothing -> [semanticDiag "CONFIG_POLICY_REQUIRED" ["agent", "governance", "policy"] "policy must be explicitly configured or explicitly opted out"]
      Just policy ->
        let mode = asString (field "mode" policy)
            binding = asString (field "binding" policy)
        in (if mode == "none" && not allowNoPolicy
              then [semanticDiag "CONFIG_POLICY_NOT_PERMITTED" ["agent", "governance", "policy", "mode"] "no-policy mode requires a trusted host opt-in"]
              else [])
             ++ (if not (null binding) && not (bindingSafe binding)
                   then [semanticDiag "CONFIG_BINDING_INVALID" ["agent", "governance", "policy", "binding"] "binding must be a stable identifier, not a URL or path"]
                   else [])

toolSemantics :: Json -> [Diagnostic]
toolSemantics document =
  let agent = fromMaybe (JObject []) (lookupField "agent" document)
      tools = asArray (field "tools" agent)
      names = [ asString (field "name" item) | item <- tools, isString (field "name" item) ]
      duplicates = [ name | name <- uniqueList names, count name names > 1 ]
      bindingErrors = concat
        [ if not (null binding) && not (bindingSafe binding)
            then [semanticDiag "CONFIG_BINDING_INVALID" ["agent", "tools", show index, "binding"] "binding must be a stable identifier, not a URL or path"]
            else []
        | (index, item) <- zip [0..] tools
        , let binding = asString (field "binding" item)
        ]
  in bindingErrors
       ++ [ semanticDiag "CONFIG_DUPLICATE_TOOL" ["agent", "tools"] "duplicate tool name"
          | _ <- duplicates ]

scopeSemantics :: Json -> [Diagnostic]
scopeSemantics document =
  let agent = fromMaybe (JObject []) (lookupField "agent" document)
      governance = fromMaybe (JObject []) (lookupField "governance" agent)
      scope = field "toolScope" governance
      declared = [ asString (field "name" item) | item <- asArray (field "tools" agent) ]
      names = asArray (field "names" scope)
  in if asString (field "mode" scope) == "named"
       then concat
         [ if not (null name) && name `notElem` declared
             then [semanticDiag "CONFIG_SCOPE_UNKNOWN_TOOL" ["agent", "governance", "toolScope", "names", show index] "named scope references an undeclared tool"]
             else []
         | (index, value) <- zip [0..] names
         , let name = asString value
         ]
       else []

extensionSemantics :: Json -> [Diagnostic]
extensionSemantics document =
  let extensions = asArray (field "extensions" document)
      ids = [ asString (field "id" item) | item <- extensions, isString (field "id" item) ]
      duplicates = [ value | value <- uniqueList ids, count value ids > 1 ]
  in if null duplicates
       then []
       else [semanticDiag "CONFIG_DUPLICATE_EXTENSION" ["extensions"] "duplicate extension id"]

mcpServerSemantics :: Json -> [Diagnostic]
mcpServerSemantics document =
  let servers = asArray (field "mcpServers" document)
      ids = [ asString (field "id" item) | item <- servers, isString (field "id" item) ]
      duplicates = [ value | value <- uniqueList ids, count value ids > 1 ]
      bindingErrors = concat
        [ if not (null binding) && not (bindingSafe binding)
            then [semanticDiag "CONFIG_BINDING_INVALID" ["mcpServers", show index, "binding"] "binding must be a stable identifier, not a URL or path"]
            else []
        | (index, item) <- zip [0..] servers
        , let binding = asString (field "binding" item)
        ]
  in bindingErrors
       ++ [ semanticDiag "CONFIG_DUPLICATE_MCP_SERVER" ["mcpServers"] "duplicate MCP server id"
          | _ <- duplicates ]

uniqueList :: Eq a => [a] -> [a]
uniqueList [] = []
uniqueList (item:rest) = item : uniqueList (filter (/= item) rest)

count :: Eq a => a -> [a] -> Int
count value = length . filter (== value)

configFrom :: Json -> PortableConfig
configFrom document =
  let agent = fromMaybe (JObject []) (lookupField "agent" document)
      model = fromMaybe (JObject []) (lookupField "model" agent)
      governance = fromMaybe (JObject []) (lookupField "governance" agent)
      policyValue = lookupField "policy" governance
      scope = fromMaybe (JObject []) (lookupField "toolScope" governance)
      credentials = lookupField "credentials" model
      limits = lookupField "limits" agent
  in PortableConfig
      { portableApiVersion = asString (field "apiVersion" document)
      , portableContractVersion = asString (field "contractVersion" document)
      , portableAgent = AgentSpec
          { agentModel = ModelSpec
              { modelAdapter = asString (field "adapter" model)
              , modelName = asString (field "model" model)
              , modelBaseUrl = optionalString "baseUrl" model
              , modelCredentials = fmap (\value -> Credentials (asString (field "apiKeyEnv" value))) credentials
              , modelTimeoutMs = optionalInt "timeoutMs" model
              }
          , agentGovernance = Governance
              { governancePolicy = fmap (\value -> PolicySpec
                  { policyMode = asString (field "mode" value)
                  , policyBinding = optionalString "binding" value
                  }) policyValue
              , governanceToolScope = ToolScopeSpec
                  { toolScopeMode = asString (field "mode" scope)
                  , toolScopeNames = map asString (asArray (field "names" scope))
                  }
              }
          , agentTools =
              [ ToolSpec (asString (field "name" item)) (asString (field "binding" item))
              | item <- asArray (field "tools" agent)
              ]
          , agentMaxSteps = limits >>= optionalInt "maxSteps"
          , agentRequirements = map asString (asArray (field "requirements" agent))
          }
      , portableExtensions =
          [ ExtensionSpec
              (asString (field "id" item))
              (case lookupField "required" item of
                 Just (JBool flag) -> flag
                 _ -> True)
              (fromMaybe (JObject []) (lookupField "config" item))
          | item <- asArray (field "extensions" document)
          ]
      , portableMcpServers =
          [ ( asString (field "id" item)
            , case lookupField "required" item of
                Just (JBool flag) -> flag
                _ -> True
            , map asString (asArray (field "capabilities" item))
            , asString (field "binding" item)
            )
          | item <- asArray (field "mcpServers" document)
          ]
      }

optionalString :: String -> Json -> Maybe String
optionalString key value = case lookupField key value of
  Just (JString text) -> Just text
  _ -> Nothing

optionalInt :: String -> Json -> Maybe Int
optionalInt key value = case lookupField key value of
  Just item -> case isInteger item of
    Just integer -> Just (fromInteger integer)
    Nothing -> Nothing
  Nothing -> Nothing
