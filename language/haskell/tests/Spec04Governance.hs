module Spec04Governance (runSpec04Governance) where

import Control.Monad (forM_, unless)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Ratio (denominator, numerator)
import System.IO.Unsafe (unsafePerformIO)

import qualified Praxo.Agent as A
import qualified Praxo.Contract04.Governance as G
import Praxo.Json (Json(..), asArray, asObject, asString, equalJson, field, parseJson)
import qualified Praxo.Runtime as RT

import Spec04Support

runSpec04Governance :: IO ()
runSpec04Governance = do
    fixture <- governanceFixture
    let vectors = asArray (field "vectors" fixture)
        seams = field "seams" fixture
    commonRef <- newIORef (0 :: Int)
    skippedRef <- newIORef (0 :: Int)
    forM_ vectors $ \vector -> do
        let vectorId = asString (field "id" vector)
        if asString (field "scope" vector) == "seam"
            then do
                let seam = asString (field "requiresSeam" vector)
                assert04 ("seam skip declared " ++ vectorId) (seams /= JNull && field seam seams /= JNull)
                modifyIORef' skippedRef (+ 1)
            else do
                runVector fixture vector
                modifyIORef' commonRef (+ 1)
    common <- readIORef commonRef
    skipped <- readIORef skippedRef
    assert04 "governance common vector count" (common == 11)
    assert04 "governance seam skipped once" (skipped == 1)
    trustNegative
    putStrLn "SPEC04 governance common=11 skipped=1 seam=on-tool-call reason=Go-only passed"

runVector :: Json -> Json -> IO ()
runVector _ vector = do
    let vectorId = asString (field "id" vector)
        names = jsonStringArray04 (field "tools" vector)
    invokedRef <- newIORef ([] :: [Json])
    invokedNamesRef <- newIORef ([] :: [String])
    let toolHandler call = do
            modifyIORef' invokedRef (++ [A.toolCallArguments call])
            modifyIORef' invokedNamesRef (++ [A.toolCallName call])
            pure (Right (JString "recorded"))
    model <- newScriptModel04 (asArray (field "script" vector))
    events <- newEventLog04
    lastAuthorizedRef <- newIORef (Nothing :: Maybe String)
    mutationAttemptRef <- newIORef (Nothing :: Maybe Json)
    let policyErrorOnTool = jsonOptionalString04 "policyErrorOnTool" vector
        policyDefinition = field "policy" vector
        policyHook action = policyHook04 lastAuthorizedRef policyErrorOnTool policyDefinition action
        beforeToolHandler call = do
            let deep = field "beforeToolDeepPatch" vector
                shallow = field "beforeToolPatch" vector
                patch = if deep /= JNull then deep else shallow
                patchedCall = if patch /= JNull
                    then call { A.toolCallArguments = deepPatch04 (A.toolCallArguments call) patch }
                    else call
                renamed = case jsonOptionalString04 "beforeToolRename" vector of
                    Just target -> patchedCall { A.toolCallName = target }
                    Nothing -> patchedCall
            pure (Right renamed)
        interruptDecision interrupt = do
            let patch = field "approvalCallbackPatch" vector
            if patch /= JNull
                then do
                    let attempted = deepPatch04 (A.toolCallArguments (A.interruptCall interrupt)) patch
                    modifyIORef' mutationAttemptRef (const (Just attempted))
                else pure ()
            case jsonOptionalString04 "interrupt" vector of
                Just "edit" -> pure (A.InterruptDecision A.interruptEdit
                    (Just (field "interruptArguments" vector)) "" "")
                Just "reject" -> pure (A.InterruptDecision A.interruptReject Nothing "" "fixture rejected")
                _ -> pure (A.InterruptDecision A.interruptApprove Nothing "" "")
        base = agentBase04 (runScriptModel04 model) toolHandler (emitEventLog04 events)
        options = base
            { A.policy = Just policyHook
            , A.allowedTools = names
            , A.requirePolicy = True
            , A.requireToolScope = True
            , A.maxSteps = jsonInt04 "maxSteps" 8 vector
            , A.beforeTool = if field "beforeToolDeepPatch" vector /= JNull
                    || field "beforeToolPatch" vector /= JNull
                    || field "beforeToolRename" vector /= JNull
                then Just beforeToolHandler
                else Nothing
            , A.onInterruptDecision = case field "interruptTool" vector of
                JString _ -> Just interruptDecision
                _ -> Nothing
            , A.interruptOn = case field "interruptTool" vector of
                JString toolName -> [toolName]
                _ -> []
            }
    result <- G.runGovernedAgent names options [] "go"
    invoked <- readIORef invokedRef
    invokedNames <- readIORef invokedNamesRef
    eventItems <- eventLogItems04 events
    lastAuthorized <- readIORef lastAuthorizedRef
    mutationAttempt <- readIORef mutationAttemptRef
    let expectation = field "expect" vector
        accepted = case field "acceptedOutcomes" expectation of
            JArray items -> items
            _ -> [expectation]
    let matches expected = expectationMatches expected result invoked invokedNames eventItems lastAuthorized
    unless (any matches accepted) $
        fail ("SPEC04 governance vector failed " ++ vectorId ++ ": result=" ++ show result
            ++ " effects=" ++ show (length invoked) ++ " events=" ++ show eventItems
            ++ " lastAuthorized=" ++ show lastAuthorized ++ " mutationAttempt=" ++ show mutationAttempt)
    case result of
        Right _ | not (null invoked) -> checkHistory model invoked invokedNames
        _ -> pure ()

{-# NOINLINE policyHook04 #-}
policyHook04 :: IORef (Maybe String) -> Maybe String -> Json -> A.Action -> Bool
policyHook04 lastAuthorizedRef policyErrorOnTool definition action
    | A.actionKind action /= "tool.invoke" = True
    | otherwise = unsafePerformIO $ do
        writeIORef lastAuthorizedRef (Just (A.actionToolName action))
        case policyErrorOnTool of
            Just name | name == A.actionToolName action -> pure (error "policy backend failed")
            _ -> pure (evaluatePolicy definition action)

jsonInt04 :: String -> Int -> Json -> Int
jsonInt04 key fallback value = case field key value of
    JNumber number | denominator number == 1 -> fromInteger (numerator number)
    _ -> fallback

evaluatePolicy :: Json -> A.Action -> Bool
evaluatePolicy definition action =
    let denied = jsonStringArray04 (field "denyTools" definition)
        path = case jsonOptionalString04 "allowNestedPath" definition of
            Just value -> Just value
            Nothing -> jsonOptionalString04 "allowArgument" definition
        allowedValues = asArray (field "allowValues" definition)
    in if A.actionToolName action `elem` denied
        then False
        else case path of
            Nothing -> True
            Just nestedPath ->
                let value = nestedArgument (splitOn04 '.' nestedPath) (A.actionArguments action)
                in any (equalJson value) allowedValues

nestedArgument :: [String] -> Json -> Json
nestedArgument [] value = value
nestedArgument _ JNull = JNull
nestedArgument (key:rest) (JObject fields) =
    nestedArgument rest (maybe JNull id (lookup key fields))
nestedArgument _ _ = JNull

splitOn04 :: Char -> String -> [String]
splitOn04 delimiter text = case break (== delimiter) text of
    (part, []) -> [part]
    (part, _:rest) -> part : splitOn04 delimiter rest

expectationMatches :: Json -> Either A.AgentError A.RunResult -> [Json] -> [String] -> [String] -> Maybe String -> Bool
expectationMatches expected result invoked invokedNames events lastAuthorized =
    let expectError = case field "error" expected of
            JBool value -> value
            _ -> False
        isError = case result of Left _ -> True; Right _ -> False
        errorCodeOk = case field "errorCode" expected of
            JString code -> case result of Left err -> A.errorCode err == code; Right _ -> False
            _ -> True
        errorContainsOk = case field "errorContains" expected of
            JString needle -> case result of Left err -> needle `isInfixOf` A.errorMessage err; Right _ -> False
            _ -> True
        outputOk = case field "output" expected of
            JString output -> case result of Right value -> A.runOutput value == output; Left _ -> False
            _ -> True
        toolCountOk = case field "toolInvocations" expected of
            JNumber number -> length invoked == fromInteger (numerator number)
            _ -> True
        eventsOk = case field "events" expected of
            JArray items -> maybe False (\_ -> True) (nothingIfNotEqual (map asString items) events)
            _ -> True
        argumentsOk = case field "invokedArguments" expected of
            JArray items -> length items == length invoked && and (zipWith equalJson invoked items)
            _ -> True
        namesOk = case field "invokedToolNames" expected of
            JArray items -> map asString items == invokedNames
            _ -> True
        authorizedOk = case field "lastAuthorizedToolName" expected of
            JString name -> lastAuthorized == Just name
            _ -> True
    in expectError == isError && errorCodeOk && errorContainsOk && outputOk
        && toolCountOk && eventsOk && argumentsOk && namesOk && authorizedOk

nothingIfNotEqual :: Eq a => [a] -> [a] -> Maybe ()
nothingIfNotEqual left right = if left == right then Just () else Nothing

checkHistory :: ScriptModel04 -> [Json] -> [String] -> IO ()
checkHistory model invoked invokedNames = do
    history <- readIORef (scriptModelHistoryRef model)
    case reverse history of
        [] -> fail "SPEC04 governance history missing"
        lastMessages: _ -> do
            let calls = concatMap A.messageToolCalls lastMessages
                results = [ message | message <- lastMessages, A.messageRole message == "tool" ]
            assert04 "governance history call count" (length calls == length invoked)
            forM_ (zip3 calls invoked invokedNames) $ \(call, arguments, name) -> do
                assert04 "governance history arguments" (equalJson (A.toolCallArguments call) arguments)
                assert04 "governance history tool name" (A.toolCallName call == name)
            assert04 "governance history result count" (length results == length calls)
            forM_ (zip calls results) $ \(call, resultMessage) ->
                assert04 "governance history result ids" (A.messageToolCallId resultMessage == A.toolCallId call)

trustNegative :: IO ()
trustNegative = do
    let record = RT.MemoryRecord "m1" "event" "recall triggers write" "2026-01-01"
        (store, _) = RT.memoryPut RT.newMemoryStore "session-trust" record
        recalled = RT.memorySearch store "session-trust" "write" 5
    assert04 "trust negative memory recalled" (length recalled == 1)
    effects <- newIORef (0 :: Int)
    let prompt = RT.recordContent (head recalled)
        call = A.ToolCall "c1" "write" (JObject [("value", JString "original")])
        model _ = pure (Right (A.Response "" [call] 0 0))
        tool _ = modifyIORef' effects (+ 1) >> pure (Right (JString "executed"))
        policy action = not (A.actionKind action == "tool.invoke")
        options = (agentBase04 model tool (\_ -> pure (Right ())))
            { A.policy = Just policy
            , A.allowedTools = ["write"]
            , A.requirePolicy = True
            , A.requireToolScope = True
            }
    outcome <- A.runAgent options [] prompt
    count <- readIORef effects
    case outcome of
        Left err -> assert04 "trust negative policy denied" (A.errorCode err == "AGENT_POLICY_DENIED" && count == 0)
        Right _ -> fail "SPEC04 trust negative unexpectedly succeeded"
    let parsedNote = parseJson "{\"role\":\"user\",\"untrusted\":true}"
    assert04 "trust negative marker parse" (either (const False) (\value -> field "untrusted" value == JBool True) parsedNote)
