module Main (main) where

import Data.IORef (modifyIORef', newIORef, readIORef)
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)

import qualified Praxo.Agent as A
import qualified Praxo.Candidate.Errors as CE
import qualified Praxo.Candidate.Options as CO
import qualified Praxo.Candidate.Runner as CR
import Praxo.Json (Json(..))

runCase :: Bool -> IO (Either CE.ClassifiedError A.RunResult, Int)
runCase allow = do
    effects <- newIORef (0 :: Int)
    steps <- newIORef (0 :: Int)
    let call = A.ToolCall "call-1" "record" JNull
        model _ = do
            n <- readIORef steps
            modifyIORef' steps (+1)
            pure (Right (if n == 0 then A.Response "" [call] 0 0 else A.Response "recorded" [] 0 0))
        tool _ = modifyIORef' effects (+1) >> pure (Right (JString "recorded"))
        policy action
            | A.actionKind action == "model.generate" = True
            | otherwise = allow
        base = A.AgentOptions
            { A.generate = model
            , A.invoke = tool
            , A.emit = \_ -> pure (Right ())
            , A.maxSteps = 4
            , A.maxTokens = 0
            , A.policy = Just policy
            , A.allowedTools = []
            , A.requirePolicy = False
            , A.requireToolScope = False
            , A.runId = "run-consumer"
            , A.sessionId = "session-consumer"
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
        options = (CO.defaultOptions base)
            { CO.candidateScope = Just ["record"]
            }
    result <- CR.runCandidate (CR.newRunner options) [] "go"
    count <- readIORef effects
    pure (result, count)

main :: IO ()
main = do
    (allowed, allowedEffects) <- runCase True
    case allowed of
        Right value
            | A.runOutput value == "recorded" && allowedEffects == 1 ->
                putStrLn "allow: recorded; effects=1"
            | otherwise -> do
                hPutStrLn stderr ("allow verification failed: output=" ++ A.runOutput value
                    ++ " effects=" ++ show allowedEffects)
                exitFailure
        Left classified -> do
            hPutStrLn stderr ("allow verification failed: " ++ CE.classifiedCode classified)
            exitFailure

    (denied, deniedEffects) <- runCase False
    case denied of
        Left classified
            | CE.classifiedCode classified == "AGENT_POLICY_DENIED" && deniedEffects == 0 ->
                putStrLn "deny: policy rejected; effects=0"
            | otherwise -> do
                hPutStrLn stderr ("deny verification failed: code=" ++ CE.classifiedCode classified
                    ++ " effects=" ++ show deniedEffects)
                exitFailure
        Right _ -> do
            hPutStrLn stderr "deny verification failed: run unexpectedly succeeded"
            exitFailure
