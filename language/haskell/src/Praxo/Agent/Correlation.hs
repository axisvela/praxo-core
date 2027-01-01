module Praxo.Agent.Correlation
    ( ExecutionCorrelation(..)
    , currentCorrelation
    , withExecutionCorrelation
    , newRunId
    , correlationFor
    ) where

import Control.Concurrent (ThreadId, myThreadId)
import Control.Exception (finally)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import qualified Data.Map.Strict as Map
import Data.Time.Clock.POSIX (getPOSIXTime)
import System.IO.Unsafe (unsafePerformIO)

data ExecutionCorrelation = ExecutionCorrelation
    { correlationRunId :: String
    , correlationRootRunId :: String
    , correlationParentRunId :: String
    , correlationSessionId :: String
    } deriving (Eq, Show)

{-# NOINLINE correlationStateRef #-}
correlationStateRef :: IORef (Map.Map ThreadId (Maybe ExecutionCorrelation))
correlationStateRef = unsafePerformIO (newIORef Map.empty)

{-# NOINLINE correlationSequenceRef #-}
correlationSequenceRef :: IORef Int
correlationSequenceRef = unsafePerformIO (newIORef 0)

currentCorrelation :: IO (Maybe ExecutionCorrelation)
currentCorrelation = do
    thread <- myThreadId
    state <- readIORef correlationStateRef
    pure (Map.findWithDefault Nothing thread state)

withExecutionCorrelation :: ExecutionCorrelation -> IO a -> IO a
withExecutionCorrelation correlation action = do
    thread <- myThreadId
    previous <- currentCorrelation
    atomicModifyIORef' correlationStateRef (\state -> (Map.insert thread (Just correlation) state, ()))
    action `finally` atomicModifyIORef' correlationStateRef (\state ->
        let updated = case previous of
                Nothing -> Map.delete thread state
                Just value -> Map.insert thread (Just value) state
        in (updated, ()))

newRunId :: IO String
newRunId = do
    sequenceNumber <- atomicModifyIORef' correlationSequenceRef (\value -> (value + 1, value + 1))
    now <- getPOSIXTime
    pure ("run-" ++ show (round (now * 1000000000) :: Integer) ++ "-" ++ show sequenceNumber)

correlationFor :: String -> String -> IO ExecutionCorrelation
correlationFor runIdValue sessionIdValue = do
    parent <- currentCorrelation
    let root = case parent of
            Just value | not (null (correlationRootRunId value)) -> correlationRootRunId value
            _ -> runIdValue
    pure (ExecutionCorrelation runIdValue root (maybe "" correlationRunId parent) sessionIdValue)
