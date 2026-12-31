module Praxo.Lifecycle
    ( LifecycleSpan(..)
    , LifecycleObserver(..)
    , withLifecycleObserver
    , currentLifecycleSpan
    , observeExecution
    , observeEither
    , modelDispatch
    , providerAttempt
    , providerOperation
    , lifecycleOutcome
    ) where

import Control.Concurrent (ThreadId, myThreadId)
import Control.Exception (AsyncException, SomeException, finally, fromException, mask, throwIO, try)
import GHC.Clock (getMonotonicTimeNSec)
import Data.IORef
import qualified Data.Map.Strict as Map
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Unique (hashUnique, newUnique)
import Numeric (showHex)
import System.IO.Unsafe (unsafePerformIO)
import qualified Praxo.Execution as EX

data LifecycleSpan = LifecycleSpan
    { lifecycleName :: String
    , lifecycleId :: String
    , lifecycleParentId :: String
    , lifecycleTraceId :: String
    , lifecycleRunId :: String
    , lifecycleActionId :: String
    , lifecycleAttemptId :: String
    , lifecycleStart :: Integer
    , lifecycleEnd :: Integer
    , lifecycleResult :: String
    , lifecycleCode :: String
    } deriving (Eq, Show)

newtype LifecycleObserver = LifecycleObserver
    { observeLifecycle :: LifecycleSpan -> IO ()
    }

data Context = Context LifecycleObserver [LifecycleSpan] (Maybe (IORef Bool))

{-# NOINLINE contexts #-}
contexts :: IORef (Map.Map ThreadId Context)
contexts = unsafePerformIO (newIORef Map.empty)

withContext :: Context -> IO a -> IO a
withContext context action = mask $ \restore -> do
    thread <- myThreadId
    old <- atomicModifyIORef' contexts (\items -> (Map.insert thread context items, Map.lookup thread items))
    restore action `finally` atomicModifyIORef' contexts (\items ->
        (maybe (Map.delete thread items) (\value -> Map.insert thread value items) old, ()))

getContext :: IO (Maybe Context)
getContext = do
    thread <- myThreadId
    Map.lookup thread <$> readIORef contexts

withLifecycleObserver :: LifecycleObserver -> IO a -> IO a
withLifecycleObserver observer action = withContext (Context observer [] Nothing) action

currentLifecycleSpan :: IO (Maybe LifecycleSpan)
currentLifecycleSpan = do
    context <- getContext
    pure $ case context of
        Just (Context _ (spanValue:_) _) -> Just spanValue
        _ -> Nothing

lifecycleOutcome :: String -> String
lifecycleOutcome code
    | null code = "completed"
    | code `elem` ["AGENT_POLICY_DENIED", "AGENT_TOOL_NOT_ALLOWED", "AGENT_APPROVAL_DENIED"] = "policy-denied"
    | code `elem` ["AGENT_CANCELLED", "AGENT_ABORTED"] = "cancelled"
    | code `elem` ["AGENT_DEADLINE_EXCEEDED", "EXECUTION_TIMEOUT"] = "timeout"
    | otherwise = "failed"

{-# NOINLINE lifecycleEpoch #-}
lifecycleEpoch :: Integer
lifecycleEpoch = unsafePerformIO (round . (* 1000000000) <$> getPOSIXTime)

clock :: IO Integer
clock = do
    monotonic <- getMonotonicTimeNSec
    pure (lifecycleEpoch + fromIntegral monotonic)

fresh :: IO String
fresh = do
    unique <- hashUnique <$> newUnique
    now <- clock
    let text = showHex (now * 4294967296 + fromIntegral unique) ""
        padded = replicate (32 - length text) '0' ++ text
    pure (take 8 padded ++ "-" ++ take 4 (drop 8 padded) ++ "-4"
        ++ take 3 (drop 13 padded) ++ "-8" ++ take 3 (drop 17 padded) ++ "-" ++ drop 20 padded)

safeObserve :: LifecycleObserver -> LifecycleSpan -> IO ()
safeObserve observer value = do
    _ <- try (observeLifecycle observer value) :: IO (Either SomeException ())
    pure ()

observeExecution :: String -> String -> (a -> String) -> IO a -> IO a
observeExecution name run classify action = do
    context <- getContext
    case context of
        Nothing -> action
        Just value -> observeWith value True name run classify action

observeWith :: Context -> Bool -> String -> String -> (a -> String) -> IO a -> IO a
observeWith (Context observer stack dispatch) push name run classify action = mask $ \restore -> do
    identity <- fresh
    start <- clock
    let parent = case stack of
            value:_ -> Just value
            _ -> Nothing
        actionId = if name `elem` ["model.generate", "tool.invoke"] then identity
            else maybe "" lifecycleActionId parent
        spanValue = LifecycleSpan name identity (maybe "" lifecycleId parent)
            (maybe identity lifecycleTraceId parent)
            (if null run then maybe "" lifecycleRunId parent else run)
            actionId (if name `elem` ["model.attempt", "tool.attempt"] then identity else "")
            start start "unknown" ""
        active = Context observer (if push then spanValue:stack else stack) dispatch
    result <- try (restore (withContext active action))
    end <- clock
    expired <- EX.deadlineExpired
    let rawCode = case result of
            Right value -> classify value
            Left exception -> case fromException exception :: Maybe AsyncException of
                Just _ -> "AGENT_CANCELLED"
                Nothing -> "EXECUTION_INTERNAL"
        code = if expired && rawCode /= "AGENT_CANCELLED" then "AGENT_DEADLINE_EXCEEDED" else rawCode
    shouldEmit <- if push then pure True else maybe (pure True) (fmap not . readIORef) dispatch
    if shouldEmit then safeObserve observer spanValue
        { lifecycleEnd = max start end, lifecycleResult = lifecycleOutcome code, lifecycleCode = code }
        else pure ()
    case result of
        Left exception -> throwIO (exception :: SomeException)
        Right value -> pure value

observeEither :: String -> String -> (e -> String) -> IO (Either e a) -> IO (Either e a)
observeEither name run classify = observeExecution name run (either classify (const ""))

modelDispatch :: (e -> String) -> IO (Either e a) -> IO (Either e a)
modelDispatch classify action = do
    context <- getContext
    case context of
        Nothing -> action
        Just (Context observer stack _) -> do
            dispatched <- newIORef False
            observeWith (Context observer stack (Just dispatched)) False "model.attempt" ""
                (either classify (const "")) action

providerAttempt :: (e -> String) -> IO (Either e a) -> IO (Either e a)
providerAttempt classify action = providerOperation (observeEither "model.attempt" "" classify action)

providerOperation :: IO a -> IO a
providerOperation action = do
    context <- getContext
    case context of
        Just (Context _ _ (Just dispatched)) -> writeIORef dispatched True
        _ -> pure ()
    action
