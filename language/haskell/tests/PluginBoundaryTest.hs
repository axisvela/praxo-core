module PluginBoundaryTest (run) where

import Control.Monad (unless)
import System.Directory (findExecutable)
import qualified Praxo.PluginProcess as P

run :: IO ()
run = do
    python <- findExecutable "python"
    case python of
        Nothing -> fail "plugin boundary test requires python"
        Just interpreter -> do
            let config = P.PluginProcessConfig
                    "com.example.echo" interpreter
                    ["tests/fixtures/process_plugin.py"] Nothing Nothing
                    "" "" 2000 2000 1000
            started <- P.startPluginProcess config
            case started of
                Left value -> fail (P.processMessage value)
                Right host -> do
                    denied <- P.invokePluginProcess config host "tool.provider" "denied" ""
                    unless (code denied == "CAPABILITY_DENIED") $
                        fail "plugin business denial changed"
                    echoed <- P.invokePluginProcess config host "tool.provider" "echo" "ok"
                    unless (echoed == Right "ok") $
                        fail "business denial must not corrupt session"
                    closed <- P.invokePluginProcess config host "tool.provider" "close" ""
                    unless (code closed == "INTERNAL") $
                        fail "closed transport must fail"
                    after <- P.invokePluginProcess config host "tool.provider" "echo" ""
                    unless (code after == "NOT_ACTIVE") $
                        fail "closed transport must clear active state"
                    P.stopPluginProcess config host
  where
    code (Left value) = P.processCode value
    code (Right _) = ""
