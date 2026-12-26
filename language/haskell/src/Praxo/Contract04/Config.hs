module Praxo.Contract04.Config
  ( parseConfig04Bytes
  , validateConfig04Bytes
  , validateConfig04Text
  , loadConfig04Bytes
  , promoteContractVersionBytes
  , configContractVersion
  ) where

import qualified Data.ByteString as BS

import Praxo.Json (Json(..))
import Praxo.Contract04.Json
import Praxo.Contract04.Schema

parseConfig04Bytes :: BS.ByteString -> Either [ConfigDiagnostic] Json
parseConfig04Bytes bytes = case parseStrictDocumentBytes bytes of
    Left errorValue ->
        Left [ConfigDiagnostic "parse" (jsonParseErrorCode errorValue) [] (jsonParseErrorMessage errorValue)]
    Right document -> Right document

validateConfig04Bytes :: Bool -> BS.ByteString -> [ConfigDiagnostic]
validateConfig04Bytes allowNoPolicy bytes =
    case parseStrictDocumentBytes bytes of
        Left errorValue ->
            [ConfigDiagnostic "parse" (jsonParseErrorCode errorValue) [] (jsonParseErrorMessage errorValue)]
        Right document -> validateDocument04 allowNoPolicy document

validateConfig04Text :: Bool -> String -> [ConfigDiagnostic]
validateConfig04Text allowNoPolicy text =
    validateConfig04Bytes allowNoPolicy (BS.pack (map (fromIntegral . fromEnum) text))

loadConfig04Bytes :: Bool -> BS.ByteString -> Either [ConfigDiagnostic] Json
loadConfig04Bytes allowNoPolicy bytes =
    case validateConfig04Bytes allowNoPolicy bytes of
        [] -> parseConfig04Bytes bytes
        diagnostics -> Left diagnostics

promoteContractVersionBytes :: BS.ByteString -> BS.ByteString
promoteContractVersionBytes input =
    replaceBytes (bytes "\"contractVersion\": \"0.3.0\"") (bytes "\"contractVersion\": \"0.4.0\"") input

configContractVersion :: Json -> String
configContractVersion document = case document of
    JObject fields -> case lookup "contractVersion" fields of
        Just (JString value) -> value
        _ -> ""
    _ -> ""

bytes :: String -> BS.ByteString
bytes = BS.pack . map (fromIntegral . fromEnum)
