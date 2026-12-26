module Praxo.Contract04.Schema
  ( ConfigDiagnostic(..)
  , config04SpecVersion
  , config04ApiVersion
  , configDiagnosticPair
  , isPortableInt04
  , schemaDiagnostics04
  , semanticDiagnostics04
  , validateDocument04
  , sortConfigDiagnostics04
  ) where

import Data.Char (isAlpha, isAlphaNum, isAsciiLower, isDigit)
import Data.List (sortBy)
import Data.Maybe (fromMaybe)
import Data.Ratio (denominator, numerator)

import Praxo.Json (Json(..))

data ConfigDiagnostic = ConfigDiagnostic
  { configDiagnosticStage :: String
  , configDiagnosticCode :: String
  , configDiagnosticPath :: [String]
  , configDiagnosticMessage :: String
  } deriving (Eq, Show)

config04SpecVersion :: String
config04SpecVersion = "0.4.0"

config04ApiVersion :: String
config04ApiVersion = "praxo.config/v1"

configDiagnosticPair :: ConfigDiagnostic -> String
configDiagnosticPair item = configDiagnosticStage item ++ "/" ++ configDiagnosticCode item

diag04 :: String -> String -> [String] -> String -> ConfigDiagnostic
diag04 = ConfigDiagnostic

schemaError :: [String] -> String -> ConfigDiagnostic
schemaError path message = diag04 "schema" "CONFIG_SCHEMA_INVALID" path message

lookupField04 :: String -> Json -> Maybe Json
lookupField04 key value@(JObject _) = lookup key (objectFields value)
lookupField04 _ _ = Nothing

objectFields :: Json -> [(String, Json)]
objectFields (JObject fields) = fields
objectFields _ = []

mappingOrEmpty :: Json -> Json
mappingOrEmpty value@(JObject _) = value
mappingOrEmpty _ = JObject []

stringOrEmpty :: Json -> String
stringOrEmpty (JString value) = value
stringOrEmpty _ = ""

isNonEmptyString :: Json -> Bool
isNonEmptyString (JString value) = not (null value)
isNonEmptyString _ = False

isSemverText04 :: String -> Bool
isSemverText04 text = case splitOn04 '.' text of
    [major, minor, patch] -> all (\part -> not (null part) && all isDigit part) [major, minor, patch]
    _ -> False

splitOn04 :: Char -> String -> [String]
splitOn04 delimiter text = case break (== delimiter) text of
    (part, []) -> [part]
    (part, _:rest) -> part : splitOn04 delimiter rest

isPortableInt04 :: Json -> Integer -> Bool
isPortableInt04 (JNumber value) minimumValue
    | denominator value == 1 =
        let integer = toInteger (numerator value)
        in integer >= minimumValue && integer <= 2147483647
isPortableInt04 _ _ = False

validHttpBaseUrl :: String -> Bool
validHttpBaseUrl value
    | take 7 value == "http://" = validRest (drop 7 value) value
    | take 8 value == "https://" = validRest (drop 8 value) value
    | otherwise = False
  where
    validRest rest full =
        not (null hostPart) && all (\c -> fromEnum c > 32 && fromEnum c /= 127) full
      where
        hostPart = takeWhile (\c -> c /= '/' && c /= '?' && c /= '#') rest

envName04 :: String -> Bool
envName04 [] = False
envName04 (first:rest) =
    (isAlpha first || first == '_') && all (\c -> isAlphaNum c || c == '_') rest

requirementId04 :: String -> Bool
requirementId04 [] = False
requirementId04 (first:rest) =
    ((first >= 'a' && first <= 'z') || isDigit first)
        && all (\c -> (c >= 'a' && c <= 'z') || isDigit c || c == '.' || c == '-') rest

versionedId04 :: Bool -> String -> Bool
versionedId04 extensionId text =
    let parts = splitOn04 '.' text
        minimumParts = if extensionId then 3 else 2
    in length parts >= minimumParts
        && validFirst (head parts)
        && all validMiddle (init (tail parts))
        && validLast (last parts)
  where
    validFirst [] = False
    validFirst (c:rest) = isAsciiLower c && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validMiddle [] = False
    validMiddle (c:rest) = (isAsciiLower c || isDigit c) && all (\x -> isAsciiLower x || isDigit x || x == '-') rest
    validLast ('v':digits) = not (null digits) && all isDigit digits
    validLast _ = False

bindingSafe04 :: String -> Bool
bindingSafe04 value =
    not (null value)
        && head value /= '.'
        && not (any (`contains04` value) ["://", "/", "\\", " ", "\t", "\n"])

contains04 :: String -> String -> Bool
contains04 needle haystack = case haystack of
    [] -> False
    _:rest -> prefix needle haystack || contains04 needle rest
  where
    prefix [] _ = True
    prefix _ [] = False
    prefix (a:as) (b:bs) = a == b && prefix as bs

uniqueNonEmptyStrings04 :: Json -> Bool
uniqueNonEmptyStrings04 (JArray items) =
    not (null items) && all isNonEmptyString items && uniqueStrings04 (map stringOrEmpty items)
uniqueNonEmptyStrings04 _ = False

uniqueStrings04 :: [String] -> Bool
uniqueStrings04 [] = True
uniqueStrings04 (item:rest) = item `notElem` rest && uniqueStrings04 rest

checkKeys04 :: Json -> [String] -> [String] -> [String] -> [ConfigDiagnostic]
checkKeys04 value allowed required path =
    [ schemaError (path ++ [key]) "required field is missing" | key <- required, not (hasKey key value) ]
    ++ [ schemaError (path ++ [key]) "unknown field"
       | (key, _) <- objectFields value, key `notElem` allowed ]
  where
    hasKey key item = isJustField (lookupField04 key item)
    isJustField (Just _) = True
    isJustField Nothing = False

checkModel04 :: Json -> [ConfigDiagnostic]
checkModel04 model
    | not (isObject04 model) = [schemaError ["agent", "model"] "model must be an object"]
    | otherwise = concat
        [ checkKeys04 model ["adapter", "model", "baseUrl", "credentials", "timeoutMs"] ["adapter", "model"] path
        , [ schemaError (path ++ [field]) (field ++ " must be a non-empty string")
          | field <- ["adapter", "model"], not (isNonEmptyString (fromMaybe JNull (lookupField04 field model))) ]
        , case lookupField04 "baseUrl" model of
            Nothing -> []
            Just value -> if validHttpBaseUrl (stringOrEmpty value) && isString04 value
                then [] else [schemaError (path ++ ["baseUrl"]) "baseUrl must be an HTTP(S) URI"]
        , case lookupField04 "credentials" model of
            Nothing -> []
            Just credentials
                | not (isObject04 credentials) -> [schemaError (path ++ ["credentials"]) "credentials must be an object"]
                | otherwise ->
                    let credPath = path ++ ["credentials"]
                    in checkKeys04 credentials ["apiKeyEnv"] ["apiKeyEnv"] credPath
                        ++ [ schemaError (credPath ++ ["apiKeyEnv"]) "apiKeyEnv must be an environment variable name"
                           | not (isValidEnv (fromMaybe JNull (lookupField04 "apiKeyEnv" credentials))) ]
        , case lookupField04 "timeoutMs" model of
            Nothing -> []
            Just value -> if isPortableInt04 value 1
                then [] else [schemaError (path ++ ["timeoutMs"]) "timeoutMs is outside the portable range"]
        ]
  where
    path = ["agent", "model"]
    isString04 (JString _) = True
    isString04 _ = False
    isValidEnv (JString value) = envName04 value
    isValidEnv _ = False

checkPolicy04 :: Json -> [String] -> [ConfigDiagnostic]
checkPolicy04 policy path
    | not (isObject04 policy) = [schemaError path "policy must be an object"]
    | otherwise =
        let modeValue = fromMaybe JNull (lookupField04 "mode" policy)
            mode = stringOrEmpty modeValue
            isRequired = modeValue == JString "required"
            isNone = modeValue == JString "none"
        in checkKeys04 policy ["mode", "binding"] ["mode"] path
            ++ [ schemaError (path ++ ["mode"]) "unsupported policy mode"
               | not isRequired && not isNone ]
            ++ [ schemaError (path ++ ["binding"]) "binding must be a non-empty string"
               | Just binding <- [lookupField04 "binding" policy], not (isNonEmptyString binding) ]
            ++ [ schemaError (path ++ ["binding"]) "required policy needs a binding"
               | isRequired, lookupField04 "binding" policy == Nothing ]
            ++ [ schemaError (path ++ ["binding"]) "binding is not permitted for this policy mode"
               | not isRequired, lookupField04 "binding" policy /= Nothing ]

checkToolScope04 :: Json -> [String] -> [ConfigDiagnostic]
checkToolScope04 scope path
    | not (isObject04 scope) = [schemaError path "toolScope must be an object"]
    | otherwise =
        let modeValue = fromMaybe JNull (lookupField04 "mode" scope)
            mode = stringOrEmpty modeValue
            knownMode = mode `elem` ["none", "named", "all-registered"]
            hasNames = lookupField04 "names" scope /= Nothing
        in checkKeys04 scope ["mode", "names"] ["mode"] path
            ++ [ schemaError (path ++ ["mode"]) "unsupported tool scope mode" | not knownMode ]
            ++ [ schemaError (path ++ ["names"]) "names must be a non-empty unique string array"
               | Just names <- [lookupField04 "names" scope], not (uniqueNonEmptyStrings04 names) ]
            ++ [ schemaError (path ++ ["names"]) "named scope requires names" | mode == "named", not hasNames ]
            ++ [ schemaError (path ++ ["names"]) "names are not permitted for this scope mode"
               | mode /= "named", hasNames ]

checkTools04 :: Json -> [ConfigDiagnostic]
checkTools04 toolsValue
    | not (isArray04 toolsValue) = [schemaError ["agent", "tools"] "tools must be an array"]
    | otherwise = concatMap checkEntry (zip [0..] (asArray04 toolsValue))
  where
    path = ["agent", "tools"]
    checkEntry (index, entry)
        | not (isObject04 entry) = [schemaError (path ++ [show index]) "tool entry must be an object"]
        | otherwise =
            let entryPath = path ++ [show index]
            in checkKeys04 entry ["name", "binding"] ["name", "binding"] entryPath
                ++ [ schemaError (entryPath ++ [field]) (field ++ " must be a non-empty string")
                   | field <- ["name", "binding"], not (isNonEmptyString (fromMaybe JNull (lookupField04 field entry))) ]

checkGovernance04 :: Json -> [ConfigDiagnostic]
checkGovernance04 governance
    | not (isObject04 governance) = [schemaError ["agent", "governance"] "governance must be an object"]
    | otherwise =
        let path = ["agent", "governance"]
        in checkKeys04 governance ["policy", "toolScope"] ["toolScope"] path
            ++ maybe [] (\policy -> checkPolicy04 policy (path ++ ["policy"])) (lookupField04 "policy" governance)
            ++ maybe [] (\scope -> checkToolScope04 scope (path ++ ["toolScope"])) (lookupField04 "toolScope" governance)

checkLimits04 :: Json -> [ConfigDiagnostic]
checkLimits04 limits
    | not (isObject04 limits) = [schemaError ["agent", "limits"] "limits must be an object"]
    | otherwise =
        let path = ["agent", "limits"]
        in checkKeys04 limits ["maxSteps"] [] path
            ++ [ schemaError (path ++ ["maxSteps"]) "maxSteps is outside the portable range"
               | Just value <- [lookupField04 "maxSteps" limits], not (isPortableInt04 value 1) ]

checkRequirements04 :: Json -> [ConfigDiagnostic]
checkRequirements04 requirements
    | not (isArray04 requirements) = [schemaError ["agent", "requirements"] "requirements must be an array"]
    | otherwise = go 0 [] (asArray04 requirements)
  where
    path = ["agent", "requirements"]
    go _ _ [] = []
    go index seen (item:rest) =
        let duplicate = case item of JString value -> value `elem` seen; _ -> False
            seenNext = case item of JString value -> value : seen; _ -> seen
            invalid = case item of JString value -> not (requirementId04 value) || duplicate; _ -> True
        in [ schemaError (path ++ [show index]) "invalid capability identifier" | invalid ]
            ++ go (index + 1) seenNext rest

checkAgent04 :: Json -> [ConfigDiagnostic]
checkAgent04 agent
    | not (isObject04 agent) = [schemaError ["agent"] "agent must be an object"]
    | otherwise =
        let path = ["agent"]
        in checkKeys04 agent ["model", "governance", "tools", "limits", "requirements"]
                ["model", "governance"] path
            ++ maybe [] checkModel04 (lookupField04 "model" agent)
            ++ maybe [] checkGovernance04 (lookupField04 "governance" agent)
            ++ maybe [] checkTools04 (lookupField04 "tools" agent)
            ++ maybe [] checkLimits04 (lookupField04 "limits" agent)
            ++ maybe [] checkRequirements04 (lookupField04 "requirements" agent)

checkExtensions04 :: Json -> [ConfigDiagnostic]
checkExtensions04 extensionsValue
    | not (isArray04 extensionsValue) = [schemaError ["extensions"] "extensions must be an array"]
    | otherwise = concatMap checkEntry (zip [0..] (asArray04 extensionsValue))
  where
    checkEntry (index, item)
        | not (isObject04 item) = [schemaError ["extensions", show index] "extension entry must be an object"]
        | otherwise =
            let path = ["extensions", show index]
            in checkKeys04 item ["id", "required", "config"] ["id"] path
                ++ [ schemaError (path ++ ["id"]) "extension id must be a versioned stable identifier"
                   | not (maybe False isValidExtension (lookupField04 "id" item)) ]
                ++ [ schemaError (path ++ ["required"]) "required must be a boolean"
                   | Just required <- [lookupField04 "required" item], not (isBool04 required) ]
                ++ [ schemaError (path ++ ["config"]) "extension config must be a JSON object"
                   | Just config <- [lookupField04 "config" item], not (isObject04 config) ]
    isValidExtension (JString value) = versionedId04 True value
    isValidExtension _ = False

checkMcpServers04 :: Json -> [ConfigDiagnostic]
checkMcpServers04 serversValue
    | not (isArray04 serversValue) = [schemaError ["mcpServers"] "mcpServers must be an array"]
    | otherwise = concatMap checkEntry (zip [0..] (asArray04 serversValue))
  where
    allowedCapabilities = ["tools.list", "tools.call", "tools.read"]
    checkEntry (index, item)
        | not (isObject04 item) = [schemaError ["mcpServers", show index] "MCP server entry must be an object"]
        | otherwise =
            let path = ["mcpServers", show index]
            in checkKeys04 item ["id", "transport", "required", "capabilities", "binding"]
                    ["id", "transport", "binding"] path
                ++ [ schemaError (path ++ ["id"]) "invalid MCP server id"
                   | not (maybe False isValidServer (lookupField04 "id" item)) ]
                ++ [ schemaError (path ++ ["transport"]) "transport must be host-bound"
                   | lookupField04 "transport" item /= Just (JString "host-bound") ]
                ++ [ schemaError (path ++ ["required"]) "required must be a boolean"
                   | Just required <- [lookupField04 "required" item], not (isBool04 required) ]
                ++ [ schemaError (path ++ ["binding"]) "binding must be a non-empty string"
                   | not (isNonEmptyString (fromMaybe JNull (lookupField04 "binding" item))) ]
                ++ case lookupField04 "capabilities" item of
                    Nothing -> []
                    Just capabilities ->
                        if validCapabilities capabilities
                            then []
                            else [schemaError (path ++ ["capabilities"]) "unsupported or duplicate MCP capability"]
    isValidServer (JString value) = versionedId04 False value
    isValidServer _ = False
    validCapabilities (JArray items) =
        let values = [ value | JString value <- items ]
            allString = length values == length items
            validValue value = value `elem` allowedCapabilities
        in allString && all validValue values && uniqueStrings04 values
    validCapabilities _ = False

isObject04 :: Json -> Bool
isObject04 (JObject _) = True
isObject04 _ = False

isArray04 :: Json -> Bool
isArray04 (JArray _) = True
isArray04 _ = False

isBool04 :: Json -> Bool
isBool04 (JBool _) = True
isBool04 _ = False

asArray04 :: Json -> [Json]
asArray04 (JArray items) = items
asArray04 _ = []

schemaDiagnostics04 :: Json -> [ConfigDiagnostic]
schemaDiagnostics04 document
    | not (isObject04 document) = [schemaError [] "configuration must be an object"]
    | otherwise =
        let rootKeys = checkKeys04 document
                ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"]
                ["apiVersion", "contractVersion", "agent"] []
            apiVersion = fromMaybe JNull (lookupField04 "apiVersion" document)
            contractVersion = fromMaybe JNull (lookupField04 "contractVersion" document)
        in rootKeys
            ++ [ schemaError ["apiVersion"] "unsupported apiVersion"
               | apiVersion /= JString config04ApiVersion ]
            ++ [ schemaError ["contractVersion"] "contractVersion must be a semantic version string"
               | not (case contractVersion of JString value -> isSemverText04 value; _ -> False) ]
            ++ maybe [] checkAgent04 (lookupField04 "agent" document)
            ++ maybe [] checkExtensions04 (lookupField04 "extensions" document)
            ++ maybe [] checkMcpServers04 (lookupField04 "mcpServers" document)

semanticDiagnostics04 :: Bool -> Json -> [ConfigDiagnostic]
semanticDiagnostics04 hostAllowNoPolicy document = concat
    [ contractSemantics
    , policySemantics
    , toolSemantics
    , scopeSemantics
    , extensionSemantics
    , mcpSemantics
    ]
  where
    agent = mappingOrEmpty (fromMaybe (JObject []) (lookupField04 "agent" document))
    governance = mappingOrEmpty (fromMaybe (JObject []) (lookupField04 "governance" agent))
    contractSemantics = case lookupField04 "contractVersion" document of
        Just (JString value) | isSemverText04 value && value /= config04SpecVersion ->
            [diag04 "semantics" "CONFIG_CONTRACT_UNSUPPORTED" ["contractVersion"]
                "execution contract must match the installed release"]
        _ -> []
    policySemantics =
        let missing = case lookupField04 "policy" governance of
                Nothing -> True
                Just JNull -> True
                _ -> False
            policy = mappingOrEmpty (fromMaybe (JObject []) (lookupField04 "policy" governance))
            mode = stringOrEmpty (fromMaybe JNull (lookupField04 "mode" policy))
            bindingValue = lookupField04 "binding" policy
        in [ diag04 "semantics" "CONFIG_POLICY_REQUIRED" ["agent", "governance", "policy"]
                "policy must be explicitly configured or explicitly opted out" | missing ]
            ++ [ diag04 "semantics" "CONFIG_POLICY_NOT_PERMITTED" ["agent", "governance", "policy", "mode"]
                    "no-policy mode requires a trusted host opt-in"
               | mode == "none", not hostAllowNoPolicy ]
            ++ [ diag04 "semantics" "CONFIG_BINDING_INVALID" ["agent", "governance", "policy", "binding"]
                    "binding must be a stable identifier, not a URL or path"
               | Just (JString value) <- [bindingValue], not (bindingSafe04 value) ]
    toolsList = asArray04 (fromMaybe (JArray []) (lookupField04 "tools" agent))
    toolNames = [ value | tool <- toolsList, Just (JString value) <- [lookupField04 "name" tool] ]
    declaredTools = toolNames
    toolSemantics =
        concat
            [ [ diag04 "semantics" "CONFIG_BINDING_INVALID" ["agent", "tools", show index, "binding"]
                    "binding must be a stable identifier, not a URL or path"
              | Just (JString value) <- [lookupField04 "binding" tool], not (bindingSafe04 value) ]
            | (index, tool) <- zip [0..] toolsList
            ]
        ++ [ diag04 "semantics" "CONFIG_DUPLICATE_TOOL" ["agent", "tools"] "duplicate tool name"
           | name <- uniqueList04 toolNames
           , countOccurrences name declaredTools > 1 ]
    scopeNode = mappingOrEmpty (fromMaybe (JObject []) (lookupField04 "toolScope" governance))
    scopeMode = stringOrEmpty (fromMaybe JNull (lookupField04 "mode" scopeNode))
    scopeNames = asArray04 (fromMaybe (JArray []) (lookupField04 "names" scopeNode))
    scopeSemantics =
        if scopeMode == "named"
            then [ diag04 "semantics" "CONFIG_SCOPE_UNKNOWN_TOOL"
                    ["agent", "governance", "toolScope", "names", show index]
                    "named scope references undeclared tool"
                 | (index, JString name) <- zip [0..] scopeNames, name `notElem` declaredTools ]
            else []
    extensionIds = [ value | entry <- asArray04 (fromMaybe (JArray []) (lookupField04 "extensions" document))
                           , Just (JString value) <- [lookupField04 "id" entry] ]
    extensionSemantics =
        [ diag04 "semantics" "CONFIG_DUPLICATE_EXTENSION" ["extensions"] "duplicate extension id"
        | any (\name -> countOccurrences name extensionIds > 1) (uniqueList04 extensionIds) ]
    serversList = asArray04 (fromMaybe (JArray []) (lookupField04 "mcpServers" document))
    serverIds = [ value | server <- serversList, Just (JString value) <- [lookupField04 "id" server] ]
    mcpSemantics = concat
        [ [ diag04 "semantics" "CONFIG_BINDING_INVALID" ["mcpServers", show index, "binding"]
                "binding must be a stable identifier, not a URL or path"
          | Just (JString value) <- [lookupField04 "binding" server]
          , not (null value), not (bindingSafe04 value) ]
        | (index, server) <- zip [0..] serversList
        ]
        ++ [ diag04 "semantics" "CONFIG_DUPLICATE_MCP_SERVER" ["mcpServers"] "duplicate MCP server id"
           | any (\name -> countOccurrences name serverIds > 1) (uniqueList04 serverIds) ]

uniqueList04 :: Eq a => [a] -> [a]
uniqueList04 [] = []
uniqueList04 (item:rest) = item : uniqueList04 (filter (/= item) rest)

countOccurrences :: Eq a => a -> [a] -> Int
countOccurrences value = length . filter (== value)

sortConfigDiagnostics04 :: [ConfigDiagnostic] -> [ConfigDiagnostic]
sortConfigDiagnostics04 = sortBy compareDiagnostic
  where
    compareDiagnostic left right =
        compare (stageRank (configDiagnosticStage left)) (stageRank (configDiagnosticStage right))
            <> compare (configDiagnosticPath left) (configDiagnosticPath right)
            <> compare (configDiagnosticCode left) (configDiagnosticCode right)
    stageRank stage = case stage of
        "parse" -> 0 :: Int
        "schema" -> 1
        "semantics" -> 2
        "binding" -> 3
        _ -> 9

validateDocument04 :: Bool -> Json -> [ConfigDiagnostic]
validateDocument04 allowNoPolicy document =
    sortConfigDiagnostics04 (schemaDiagnostics04 document ++ semanticDiagnostics04 allowNoPolicy document)
