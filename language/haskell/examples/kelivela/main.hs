{-# LANGUAGE OverloadedStrings #-}

import qualified Kelivela as K
import Praxo.Agent (ToolCall (..))
import Praxo.Json (Json (..))
import Praxo.Kelivela (invokeKelivela)

main :: IO ()
main = do
    let transport _ _ _ _ =
            pure (200, "{\"path\":\"notes.txt\",\"contentBase64\":\"aGVsbG8gZnJvbSBLEUxJVkVMQQ==\"}")
    let client = K.newClient "http://127.0.0.1:18080" "demo-token" transport
    result <- invokeKelivela client "sbx-demo"
        (ToolCall "call-1" "fs.read" (JObject [("path", JString "notes.txt")]))
    case result of
        Left errorValue -> error (show errorValue)
        Right (JObject fields) -> do
            print fields
            putStrLn "kelivela example: ok"
        Right _ -> error "unexpected response"
