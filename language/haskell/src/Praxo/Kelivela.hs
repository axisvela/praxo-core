module Praxo.Kelivela
    ( kelivelaTools
    , invokeKelivela
    ) where

import Prelude hiding (readFile, writeFile)
import Control.Exception (SomeException, try)
import Data.Time.Clock.POSIX (getPOSIXTime)

import qualified Kelivela as K
import qualified Kelivela.Json as KJ
import Praxo.Agent
import Praxo.Json

kelivelaTools :: [String]
kelivelaTools = ["fs.read", "fs.write", "fs.list", "fs.delete", "fs.execute"]

invokeKelivela :: K.Client -> String -> ToolCall -> IO (Either AgentError Json)
invokeKelivela client sandboxId call = do
    result <- try (dispatch (toolCallName call) (toolCallArguments call))
    pure $ case result of
        Left (errorValue :: SomeException) ->
            Left (AgentError "KELIVELA_ERROR" (show errorValue))
        Right value -> Right value
  where
    dispatch "fs.read" arguments = do
        let path = asString (field "path" arguments)
        (dataValue, _) <- K.readFile client sandboxId path
        pure (JObject [("path", JString path), ("content", JString dataValue)])
    dispatch "fs.write" arguments = do
        let path = asString (field "path" arguments)
        let content = asString (field "content" arguments)
        K.writeFile client sandboxId path content >> pure (JObject [("path", JString path), ("status", JString "written")])
    dispatch "fs.list" arguments = do
        let path = asString (field "path" arguments)
        entries <- K.listEntries client sandboxId path
        pure (JObject [("entries", JArray (map toPraxo entries))])
    dispatch "fs.delete" arguments = do
        let path = asString (field "path" arguments)
        K.deleteFile client sandboxId path (asString (field "recursive" arguments) == "true")
        pure (JObject [("path", JString path), ("status", JString "deleted")])
    dispatch "fs.execute" arguments = do
        now <- round . (* 1000) <$> getPOSIXTime
        let body = JObject
                [ ("kind", JString "command")
                , ("argv", field "command" arguments)
                , ("timeoutMs", JNumber (fromIntegral (30000 :: Int)))
                ]
        operation <- K.submitOperation client sandboxId (show (now :: Integer)) (toSdk body)
        result <- K.waitOperation client (KJ.asString (KJ.field "id" operation)) 35000
        pure (toPraxo result)
    dispatch name _ =
        ioError (userError ("kelivela: unknown tool " ++ name))

toPraxo :: KJ.Json -> Json
toPraxo value = either (const JNull) id (parseJson (either id id (KJ.encodeJson value)))

toSdk :: Json -> KJ.Json
toSdk value = either (const (KJ.JObject [])) id (KJ.parseJson (either id id (encodeJson value)))
