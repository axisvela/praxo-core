module PraxoCorrelation
  ( CorrelationError(..)
  , errorCode
  , specVersion
  , profileName
  , propagationVersion
  , propagationKind
  , mcpMetaKey
  , invalidCode
  , conflictCode
  , canonicalJson
  , byteLength
  , newId
  , validIdText
  , validIdJson
  , validateRef
  , projectRef
  , validateLink
  , validateSnapshot
  , validateSnapshotUntrusted
  , startRun
  , startAction
  , startAttempt
  , authorizeRetry
  , resumeRun
  , addCausalLink
  , addDomainRef
  , resolveContext
  , project
  , validateTraceparent
  , formatTraceparent
  , validateTracestate
  , encodeObservation
  , decodeObservation
  , encodeEnvelope
  , decodeEnvelope
  , encodeWorker
  , decodeWorker
  , encodeMcpMeta
  , decodeMcpMeta
  , adoptContext
  , adoptWorkerContext
  , adoptMcpContext
  , mapRef
  , mapNomivelaEvidence
  , mapEidovelaContext
  , mapSymbivelaRecord
  , mapRheovelaRecord
  , mapAegivelaRecord
  , mapHarmovelaEnvelope
  , mapOntovelaAssertion
  , mapOntovelaEffect
  , mapKelivelaRecord
  ) where

import Data.Bits ((.&.), (.|.))
import Data.IORef (IORef, atomicModifyIORef', newIORef)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Numeric (showHex)
import System.CPUTime (getCPUTime)
import System.IO.Unsafe (unsafePerformIO)

import PraxoCorrelation.Types
import PraxoCorrelation.State
import PraxoCorrelation.Propagation
import PraxoCorrelation.Mapping

{-# NOINLINE idCounter #-}
idCounter :: IORef Integer
idCounter = unsafePerformIO (newIORef 0)

newId :: IO String
newId = do
  cpu <- getCPUTime
  now <- getPOSIXTime
  counter <- atomicModifyIORef' idCounter (\value -> (value + 1, value))
  let seed = toInteger cpu + truncate (toRational now * 1000000000) + counter * 1000003
      next value = (value * 6364136223846793005 + 1442695040888963407) `mod` 18446744073709551616
      raw = take 16 (map (\value -> fromInteger (value `mod` 256)) (iterate next seed))
      adjusted = [ if index == 6 then (byte .&. 0x0f) .|. 0x40
                 else if index == 8 then (byte .&. 0x3f) .|. 0x80
                 else byte
                 | (index, byte) <- zip [0 :: Int ..] raw ]
      hexByte byte = let digits = showHex byte "" in replicate (2 - length digits) '0' ++ digits
      encoded = map hexByte adjusted
      group start count = concat (take count (drop start encoded))
  pure (group 0 4 ++ "-" ++ group 4 2 ++ "-" ++ group 6 2 ++ "-" ++
        group 8 2 ++ "-" ++ group 10 6)
