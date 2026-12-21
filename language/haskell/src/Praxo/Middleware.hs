module Praxo.Middleware
    ( piiRedact, redactValue, redactEventValue, extractJson, StructuredOutput(..), structuredOutput, applyStructured
    , CallLimit(..), callLimit, callLimitModel, callLimitTool
    , toolSelection, selectTools, checkToolSelected
    , fallbackGenerate, fallbackEither
    ) where

import Data.List (findIndex)
import Praxo.Agent (AgentError(..))
import Praxo.Json (Json(..), parseJson)
import Praxo.JsonSchema (validateSchema)
import qualified Praxo.Pii as Pii

piiRedact :: String -> String
piiRedact = Pii.piiRedact

redactValue :: Json -> Json
redactValue = Pii.redactValue

redactEventValue :: Json -> Either AgentError Json
redactEventValue = Pii.redactEventValue

extractJson :: String -> Maybe Json
extractJson text =
    let trimmed = trim text
        stripped = if take 3 trimmed == "```" then trim (stripFence trimmed) else trimmed
    in case findIndex (`elem` "{[" ) stripped of
        Nothing -> Nothing
        Just start -> either (const Nothing) Just (parseJson (drop start stripped))

stripFence :: String -> String
stripFence text = case break (== '\n') text of
    (_, '\n':rest) -> reverse (dropWhile (== '\n') (reverse rest))
    _ -> text

trim :: String -> String
trim = reverse . dropWhile (`elem` " \t\r\n") . reverse . dropWhile (`elem` " \t\r\n")

data StructuredOutput = StructuredOutput
    { outputSchema :: Json
    , maxRepairs :: Int
    , repairer :: Maybe (String -> Either String String)
    }

structuredOutput :: Json -> Int -> Maybe (String -> Either String String) -> StructuredOutput
structuredOutput = StructuredOutput

applyStructured :: StructuredOutput -> String -> Either String String
applyStructured config = attempt 0
  where
    attempt count text =
        case extractJson text of
            Just value | either (const False) null (validateSchema (outputSchema config) value) -> Right text
            _ | count >= maxRepairs config -> Left "AGENT_STRUCTURED_OUTPUT"
            _ -> case repairer config of
                Nothing -> Left "AGENT_STRUCTURED_OUTPUT"
                Just repair -> case repair text of
                    Left errorCode -> Left errorCode
                    Right repaired
                        | null (trim repaired) -> Left "AGENT_STRUCTURED_OUTPUT"
                        | otherwise -> attempt (count + 1) repaired

data CallLimit = CallLimit
    { limitModel :: Int
    , limitTool :: Int
    , modelsCalled :: Int
    , toolsCalled :: Int
    } deriving (Eq, Show)

callLimit :: Int -> Int -> CallLimit
callLimit model tool = CallLimit model tool 0 0

callLimitModel :: CallLimit -> Either String CallLimit
callLimitModel limit =
    let updated = limit { modelsCalled = modelsCalled limit + 1 }
    in if limitModel limit > 0 && modelsCalled updated > limitModel limit
        then Left "AGENT_MODEL_CALL_LIMIT"
        else Right updated

callLimitTool :: CallLimit -> Either String CallLimit
callLimitTool limit =
    let updated = limit { toolsCalled = toolsCalled limit + 1 }
    in if limitTool limit > 0 && toolsCalled updated > limitTool limit
        then Left "AGENT_TOOL_CALL_LIMIT"
        else Right updated

type ToolSelection = [String]

toolSelection :: [String] -> ToolSelection
toolSelection = id

selectTools :: ToolSelection -> [String] -> [String]
selectTools selection = filter (`elem` selection)

checkToolSelected :: ToolSelection -> String -> Either String ()
checkToolSelected selection name
    | name `elem` selection = Right ()
    | otherwise = Left "AGENT_TOOL_NOT_SELECTED"

fallbackEither :: Either e a -> Either e a -> Either e a
fallbackEither primary fallback = case primary of
    Left _ -> fallback
    Right _ -> primary

fallbackGenerate :: IO (Either e a) -> IO (Either e a) -> IO (Either e a)
fallbackGenerate primary fallback = do
    result <- primary
    case result of
        Left _ -> fallback
        Right _ -> pure result
