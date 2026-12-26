module Praxo.Contract04.Governance
  ( runGovernedAgent
  ) where

import Data.List (nub, sort)

import qualified Praxo.Agent as A

runGovernedAgent :: [String] -> A.AgentOptions -> [A.Message] -> String -> IO (Either A.AgentError A.RunResult)
runGovernedAgent tools options history prompt =
    A.runAgent options
        { A.allowedTools = if null names then [emptyScopeSentinel] else names
        , A.requirePolicy = True
        , A.requireToolScope = True
        }
        history
        prompt
  where
    names = sort (nub tools)
    emptyScopeSentinel = "\x01praxo.contract04.empty-scope"
