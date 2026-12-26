module Praxo.Contract04.Json
  ( JsonParseError(..)
  , parseStrictDocumentBytes
  , parseStrictDocumentText
  , mergeJsonObject
  , replaceBytes
  , maxContract04InputBytes
  ) where

import Data.Char (chr, digitToInt, isDigit, isHexDigit, ord)
import Data.List (foldl')
import Data.Ratio ((%))
import Text.Read (readMaybe)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE

import Praxo.Json (Json(..))

data JsonParseError = JsonParseError
  { jsonParseErrorCode :: String
  , jsonParseErrorMessage :: String
  } deriving (Eq, Show)

maxContract04InputBytes :: Int
maxContract04InputBytes = 1048576

type ParseResult a = Either JsonParseError (a, String)

failParse :: String -> String -> ParseResult a
failParse code message = Left (JsonParseError code message)

parseStrictDocumentBytes :: BS.ByteString -> Either JsonParseError Json
parseStrictDocumentBytes bytes
    | BS.length bytes > maxContract04InputBytes =
        Left (JsonParseError "CONFIG_JSON_TOO_LARGE" "configuration exceeds the input limit")
    | otherwise = case TE.decodeUtf8' bytes of
        Left _ -> Left (JsonParseError "CONFIG_JSON_INVALID_UTF8" "configuration is not valid UTF-8")
        Right text -> parseStrictDocumentText (T.unpack text)

parseStrictDocumentText :: String -> Either JsonParseError Json
parseStrictDocumentText text
    | length text > maxContract04InputBytes =
        Left (JsonParseError "CONFIG_JSON_TOO_LARGE" "configuration exceeds the input limit")
    | otherwise = case parseValue 0 text of
        Left errorValue -> Left errorValue
        Right (value, rest) ->
            let remaining = skipSpace rest
            in if not (null remaining)
                then Left (JsonParseError "CONFIG_JSON_TRAILING" "trailing data after JSON value")
                else case value of
                    JObject _ -> Right value
                    _ -> Left (JsonParseError "CONFIG_JSON_NOT_OBJECT" "configuration must be a JSON object")

skipSpace :: String -> String
skipSpace = dropWhile (`elem` " \t\r\n")

parseValue :: Int -> String -> ParseResult Json
parseValue depth input
    | depth > 128 = failParse "CONFIG_JSON_INVALID" "maximum nesting depth exceeded"
    | otherwise = case skipSpace input of
        [] -> failParse "CONFIG_JSON_INVALID" "unexpected end of input"
        '{':rest -> parseObject (depth + 1) rest
        '[':rest -> parseArray (depth + 1) rest
        '"':rest -> do
            (value, remaining) <- parseString rest
            Right (JString value, remaining)
        't':rest -> parseLiteral "rue" (JBool True) rest
        'f':rest -> parseLiteral "alse" (JBool False) rest
        'n':rest -> parseLiteral "ull" JNull rest
        '-':rest -> parseNumber ('-':rest)
        first:rest | isDigit first -> parseNumber (first:rest)
        _ -> failParse "CONFIG_JSON_INVALID" "unexpected character in JSON input"

parseLiteral :: String -> Json -> String -> ParseResult Json
parseLiteral suffix value rest
    | take (length suffix) rest == suffix = Right (value, drop (length suffix) rest)
    | otherwise = failParse "CONFIG_JSON_INVALID" "invalid literal"

parseObject :: Int -> String -> ParseResult Json
parseObject depth input = case skipSpace input of
    '}':rest -> Right (JObject [], rest)
    _ -> go [] [] (skipSpace input)
  where
    go seen fields remaining = do
        case remaining of
            '"':rest -> do
                (key, afterKey) <- parseString rest
                if key `elem` seen
                    then failParse "CONFIG_JSON_DUPLICATE_KEY" "duplicate JSON object key"
                    else do
                        case skipSpace afterKey of
                            ':':afterColon -> do
                                (value, afterValue) <- parseValue depth afterColon
                                case skipSpace afterValue of
                                    '}':afterObject -> Right (JObject (fields ++ [(key, value)]), afterObject)
                                    ',':afterComma -> go (key:seen) (fields ++ [(key, value)]) (skipSpace afterComma)
                                    _ -> failParse "CONFIG_JSON_INVALID" "expected comma or object end"
                            _ -> failParse "CONFIG_JSON_INVALID" "expected colon after object key"
            _ -> failParse "CONFIG_JSON_INVALID" "object key must be a string"

parseArray :: Int -> String -> ParseResult Json
parseArray depth input = case skipSpace input of
    ']':rest -> Right (JArray [], rest)
    _ -> go [] (skipSpace input)
  where
    go items remaining = do
        (value, afterValue) <- parseValue depth remaining
        case skipSpace afterValue of
            ']':afterArray -> Right (JArray (items ++ [value]), afterArray)
            ',':afterComma -> go (items ++ [value]) (skipSpace afterComma)
            _ -> failParse "CONFIG_JSON_INVALID" "expected comma or array end"

parseString :: String -> ParseResult String
parseString = go []
  where
    go accumulated remaining = case remaining of
        [] -> failParse "CONFIG_JSON_INVALID" "unterminated string"
        '"':rest -> Right (reverse accumulated, rest)
        '\\':rest -> case rest of
            [] -> failParse "CONFIG_JSON_INVALID" "unterminated escape"
            escaped:afterEscape -> case escaped of
                '"' -> go ('"':accumulated) afterEscape
                '\\' -> go ('\\':accumulated) afterEscape
                '/' -> go ('/':accumulated) afterEscape
                'b' -> go ('\b':accumulated) afterEscape
                'f' -> go ('\f':accumulated) afterEscape
                'n' -> go ('\n':accumulated) afterEscape
                'r' -> go ('\r':accumulated) afterEscape
                't' -> go ('\t':accumulated) afterEscape
                'u' -> parseUnicode accumulated afterEscape
                _ -> failParse "CONFIG_JSON_INVALID" "invalid escape sequence"
        character:rest
            | ord character < 32 -> failParse "CONFIG_JSON_INVALID" "unescaped control character"
            | otherwise -> go (character:accumulated) rest
    parseUnicode accumulated afterEscape = do
        (code, afterHex) <- hex4 afterEscape
        if code >= 0xD800 && code <= 0xDBFF
            then case afterHex of
                '\\':'u':lowStart -> do
                    (low, afterLow) <- hex4 lowStart
                    if low < 0xDC00 || low > 0xDFFF
                        then failParse "CONFIG_JSON_INVALID" "unpaired surrogate"
                        else
                            let combined = 0x10000 + ((code - 0xD800) * 1024) + (low - 0xDC00)
                            in go (chr combined : accumulated) afterLow
                _ -> failParse "CONFIG_JSON_INVALID" "unpaired surrogate"
            else if code >= 0xDC00 && code <= 0xDFFF
                then failParse "CONFIG_JSON_INVALID" "unpaired surrogate"
                else go (chr code : accumulated) afterHex
    hex4 remaining
        | length remaining < 4 = failParse "CONFIG_JSON_INVALID" "invalid unicode escape"
        | all isHexDigit (take 4 remaining) =
            let digits = take 4 remaining
                value = foldl' (\acc digit -> acc * 16 + digitToInt digit) 0 digits
            in Right (value, drop 4 remaining)
        | otherwise = failParse "CONFIG_JSON_INVALID" "invalid unicode escape"

parseNumber :: String -> ParseResult Json
parseNumber input =
    let (token, rest) = span isNumberChar input
    in if not (validNumber token)
        then failParse "CONFIG_JSON_INVALID" "invalid number"
        else if hasFloatMarker token
            then case readMaybe token :: Maybe Double of
                Nothing -> failParse "CONFIG_JSON_INVALID" "invalid number"
                Just number
                    | isNaN number || isInfinite number ->
                        failParse "CONFIG_JSON_INVALID" "non-finite number is not allowed"
                    | otherwise -> Right (JNumber (toRationalSafe number), rest)
            else case readMaybe token :: Maybe Integer of
                Nothing -> failParse "CONFIG_JSON_INVALID" "integer exceeds exact JSON range"
                Just number
                    | abs number > 9007199254740991 ->
                        failParse "CONFIG_JSON_INVALID" "integer exceeds exact JSON range"
                    | otherwise -> Right (JNumber (fromInteger number % 1), rest)
  where
    isNumberChar c = isDigit c || c `elem` "-+.eE"
    hasFloatMarker = any (`elem` ".eE")
    toRationalSafe value = toRational value

validNumber :: String -> Bool
validNumber token = case token of
    [] -> False
    '-':rest -> validUnsigned rest
    _ -> validUnsigned token
  where
    validUnsigned value =
        let (integerPart, afterInteger) = span isDigit value
        in validInteger integerPart && validRest afterInteger
    validInteger [] = False
    validInteger "0" = True
    validInteger (first:rest) = first >= '1' && first <= '9' && all isDigit rest
    validRest value = case value of
        [] -> True
        '.':rest -> let (digits, afterDigits) = span isDigit rest in not (null digits) && (null afterDigits || validExponent afterDigits)
        'e':rest -> validExponent ('e':rest)
        'E':rest -> validExponent ('E':rest)
        _ -> False
    validExponent value = case value of
        [] -> False
        e:rest | e == 'e' || e == 'E' ->
            let afterSign = case rest of
                    '+':inner -> inner
                    '-':inner -> inner
                    _ -> rest
            in not (null afterSign) && all isDigit afterSign
        _ -> False

mergeJsonObject :: Json -> Json -> Json
mergeJsonObject (JObject target) (JObject patch) = JObject (foldl' apply target patch)
  where
    apply fields (key, value) = case (lookup key fields, value) of
        (Just (JObject child), JObject _) ->
            replaceKey key (mergeJsonObject (JObject child) value) fields
        _ -> replaceKey key value fields
    replaceKey key value fields =
        if any ((== key) . fst) fields
            then map (\(existing, item) -> if existing == key then (key, value) else (existing, item)) fields
            else fields ++ [(key, value)]
mergeJsonObject target _ = target

replaceBytes :: BS.ByteString -> BS.ByteString -> BS.ByteString -> BS.ByteString
replaceBytes needle replacement input
    | BS.null needle = input
    | otherwise = BS.concat (go input)
  where
    go remaining =
        let (prefix, suffix) = BS.breakSubstring needle remaining
        in if BS.null suffix
            then [prefix]
            else prefix : replacement : go (BS.drop (BS.length needle) suffix)
