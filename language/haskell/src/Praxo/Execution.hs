module Praxo.Execution
    ( EffectCertainty(..)
    , EffectAssessment(..)
    , ExecutionOutcome(..)
    , OutcomeRecord(..)
    , OutcomeLedger(..)
    , MemoryOutcomeLedger
    , newMemoryOutcomeLedger
    , memoryOutcomeLedger
    , loadOutcome
    , allOutcomeRecords
    , allRecords
    , validateOutcomeRecord
    , assessEffects
    , executionOutcome
    , withExecutionDeadline
    , withMaybeExecutionDeadline
    , currentDeadline
    , remainingTime
    , deadlineExpired
    , deadlineOwned
    ) where

import Control.Exception (finally)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.Time.Clock.POSIX (POSIXTime, getPOSIXTime)
import System.IO.Unsafe (unsafePerformIO)

data EffectCertainty
    = EffectCommitted
    | EffectNoEffect
    | EffectUnknown
    deriving (Eq, Show)

data EffectAssessment = EffectAssessment
    { assessmentCertainty :: EffectCertainty
    , assessmentRetryAuthorized :: Bool
    } deriving (Eq, Show)

data ExecutionOutcome = ExecutionOutcome
    { executionState :: String
    , executionReason :: String
    , executionEffectCertainty :: EffectCertainty
    , executionRetryAuthorized :: Bool
    } deriving (Eq, Show)

data OutcomeRecord = OutcomeRecord
    { outcomeRunId :: String
    , outcomeSessionId :: String
    , outcomeState :: String
    , outcomeReason :: String
    , outcomeEffectCertainty :: EffectCertainty
    , outcomeRetryAuthorized :: Bool
    } deriving (Eq, Show)

data OutcomeLedger = OutcomeLedger
    { recordOutcome :: OutcomeRecord -> IO ()
    }

newtype MemoryOutcomeLedger = MemoryOutcomeLedger (IORef [OutcomeRecord])

newMemoryOutcomeLedger :: IO MemoryOutcomeLedger
newMemoryOutcomeLedger = fmap MemoryOutcomeLedger (newIORef [])

memoryOutcomeLedger :: MemoryOutcomeLedger -> OutcomeLedger
memoryOutcomeLedger (MemoryOutcomeLedger ref) =
    OutcomeLedger (store ref)
  where
    store target record = case validateOutcomeRecord record of
        Left detail -> ioError (userError detail)
        Right () -> modifyIORef' target $ \records ->
            if any ((== outcomeRunId record) . outcomeRunId) records
                then map (\item -> if outcomeRunId item == outcomeRunId record then record else item) records
                else records ++ [record]

loadOutcome :: MemoryOutcomeLedger -> String -> IO (Maybe OutcomeRecord)
loadOutcome (MemoryOutcomeLedger ref) runIdValue = do
    records <- readIORef ref
    pure (findRecord records)
  where
    findRecord [] = Nothing
    findRecord (record:rest)
        | outcomeRunId record == runIdValue = Just record
        | otherwise = findRecord rest

allOutcomeRecords :: MemoryOutcomeLedger -> IO [OutcomeRecord]
allOutcomeRecords (MemoryOutcomeLedger ref) = readIORef ref

allRecords :: MemoryOutcomeLedger -> IO [OutcomeRecord]
allRecords = allOutcomeRecords

validateOutcomeRecord :: OutcomeRecord -> Either String ()
validateOutcomeRecord record
    | null (outcomeRunId record) = Left "execution: outcome run id required"
    | outcomeState record `notElem` ["succeeded", "failed", "cancelled"] =
        Left ("execution: invalid state: " ++ outcomeState record)
    | null (outcomeReason record) = Left "execution: reason code required"
    | outcomeEffectCertainty record `notElem` [EffectCommitted, EffectNoEffect, EffectUnknown] =
        Left "execution: invalid effect certainty"
    | outcomeRetryAuthorized record && outcomeEffectCertainty record == EffectUnknown =
        Left "execution: retry requires known effect certainty"
    | otherwise = Right ()

assessEffects :: Bool -> Bool -> Bool -> Either String EffectAssessment
assessEffects effectVerified preEffectVerified retrySafe
    | effectVerified && preEffectVerified = Left "execution: contradictory effect evidence"
    | otherwise =
        let certainty = if effectVerified
                then EffectCommitted
                else if preEffectVerified
                    then EffectNoEffect
                    else EffectUnknown
        in Right (EffectAssessment certainty (retrySafe && certainty /= EffectUnknown))

executionOutcome :: String -> String -> Bool -> Bool -> Bool -> Either String ExecutionOutcome
executionOutcome state reason effectVerified preEffectVerified retrySafe
    | state `notElem` ["succeeded", "failed", "cancelled"] =
        Left ("execution: invalid state: " ++ state)
    | null reason = Left "execution: reason code required"
    | otherwise = do
        assessment <- assessEffects effectVerified preEffectVerified retrySafe
        Right (ExecutionOutcome state reason
            (assessmentCertainty assessment)
            (assessmentRetryAuthorized assessment))

data DeadlineContext = DeadlineContext
    { contextDeadlineAt :: POSIXTime
    , contextOwned :: Bool
    }

{-# NOINLINE deadlineContextRef #-}
deadlineContextRef :: IORef (Maybe DeadlineContext)
deadlineContextRef = unsafePerformIO (newIORef Nothing)

withExecutionDeadline :: Double -> IO a -> IO a
withExecutionDeadline timeout action
    | timeout <= 0 = action
    | otherwise = do
        now <- getPOSIXTime
        previous <- readIORef deadlineContextRef
        let candidate = now + realToFrac timeout
            deadline = case previous of
                Just existing -> min (contextDeadlineAt existing) candidate
                Nothing -> candidate
        writeIORef deadlineContextRef (Just (DeadlineContext deadline True))
        action `finally` writeIORef deadlineContextRef previous

withMaybeExecutionDeadline :: Maybe Double -> IO a -> IO a
withMaybeExecutionDeadline Nothing action = action
withMaybeExecutionDeadline (Just timeout) action = withExecutionDeadline timeout action

currentDeadline :: IO (Maybe POSIXTime)
currentDeadline = fmap (fmap contextDeadlineAt) (readIORef deadlineContextRef)

remainingTime :: IO (Maybe Double)
remainingTime = do
    current <- readIORef deadlineContextRef
    case current of
        Nothing -> pure Nothing
        Just context -> do
            now <- getPOSIXTime
            let remaining = realToFrac (contextDeadlineAt context - now) :: Double
            pure (Just (max 0 remaining))

deadlineExpired :: IO Bool
deadlineExpired = do
    current <- readIORef deadlineContextRef
    case current of
        Nothing -> pure False
        Just context -> do
            now <- getPOSIXTime
            pure (now >= contextDeadlineAt context)

deadlineOwned :: IO Bool
deadlineOwned = fmap (maybe False contextOwned) (readIORef deadlineContextRef)
