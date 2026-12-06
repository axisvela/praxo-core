module Praxo.Candidate.Options
    ( Options(..)
    , ModelMiddleware
    , defaultOptions
    , allRegisteredTools
    ) where

import qualified Praxo.Agent as A
import Praxo.Json (Json)

type ModelMiddleware = [A.Message] -> (String -> IO ()) -> IO (Either A.AgentError A.Response) -> IO (Either A.AgentError A.Response)

data Options = Options
    { candidateBase :: A.AgentOptions
    , candidateScope :: Maybe [String]
    , candidateAllowWithoutPolicy :: Bool
    , candidateAllowAllRegisteredTools :: Bool
    , candidateRegisteredTools :: [String]
    , candidateFailureSink :: Maybe (Json -> IO ())
    , candidateModelMiddleware :: [ModelMiddleware]
    , candidateToolResultSink :: Maybe (A.ToolCall -> Either A.AgentError Json -> IO ())
    , candidateCancellation :: Maybe (String -> IO Bool)
    , candidateCleanup :: Maybe (IO ())
    }

defaultOptions :: A.AgentOptions -> Options
defaultOptions base = Options
    { candidateBase = base
    , candidateScope = Nothing
    , candidateAllowWithoutPolicy = False
    , candidateAllowAllRegisteredTools = False
    , candidateRegisteredTools = []
    , candidateFailureSink = Nothing
    , candidateModelMiddleware = []
    , candidateToolResultSink = Nothing
    , candidateCancellation = Nothing
    , candidateCleanup = Nothing
    }

allRegisteredTools :: [String] -> Options -> Options
allRegisteredTools names options = options { candidateScope = Just names }
