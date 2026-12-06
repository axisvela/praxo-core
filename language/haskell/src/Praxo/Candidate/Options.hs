module Praxo.Candidate.Options
    ( Options(..)
    , defaultOptions
    , allRegisteredTools
    ) where

import Praxo.Agent (AgentOptions)
import Praxo.Json (Json)

data Options = Options
    { candidateBase :: AgentOptions
    , candidateScope :: Maybe [String]
    , candidateAllowWithoutPolicy :: Bool
    , candidateAllowAllRegisteredTools :: Bool
    , candidateRegisteredTools :: [String]
    , candidateFailureSink :: Maybe (Json -> IO ())
    }

defaultOptions :: AgentOptions -> Options
defaultOptions base = Options
    { candidateBase = base
    , candidateScope = Nothing
    , candidateAllowWithoutPolicy = False
    , candidateAllowAllRegisteredTools = False
    , candidateRegisteredTools = []
    , candidateFailureSink = Nothing
    }

allRegisteredTools :: [String] -> Options -> Options
allRegisteredTools names options = options { candidateScope = Just names }
