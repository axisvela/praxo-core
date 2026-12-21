module Praxo.Pii
    ( piiRedact, redactValue, redactEventValue
    ) where

import Control.Monad (foldM)
import Data.Char (isAlphaNum, isDigit, isLetter, ord)
import Data.List (findIndex)
import Praxo.Agent (AgentError(..))
import Praxo.Json (Json(..))

piiRedact :: String -> String
piiRedact = redactPhone . redactCard . redactSsn . redactEmails

redactEmails :: String -> String
redactEmails text = go 0 ""
  where
    n = length text
    go cursor output
        | cursor >= n = output ++ drop cursor text
        | otherwise = case findIndex (== '@') (drop cursor text) of
            Nothing -> output ++ drop cursor text
            Just offset ->
                let at = cursor + offset
                    first = expandLeft at
                    endPos = expandRight (at + 1)
                    dots = [i | i <- [at + 1 .. endPos - 1], atChar i == '.']
                    dot = if null dots then 0 else last dots
                    suffix = expandLetters (dot + 1) endPos
                in if first < at && dot > at + 1 && suffix - dot - 1 >= 2
                    then go suffix (output ++ take (first - cursor) (drop cursor text) ++ "[REDACTED:email]")
                    else go (at + 1) (output ++ take (at - cursor + 1) (drop cursor text))
    atChar i = text !! i
    expandLeft i = if i > 0 && atChar (i - 1) `elem` emailLocal then expandLeft (i - 1) else i
    expandRight i = if i < n && atChar i `elem` emailDomain then expandRight (i + 1) else i
    expandLetters i limit = if i < limit && isLetter (atChar i) then expandLetters (i + 1) limit else i
    emailLocal = ['a'..'z'] ++ ['A'..'Z'] ++ ['0'..'9'] ++ "._%+-"
    emailDomain = ['a'..'z'] ++ ['A'..'Z'] ++ ['0'..'9'] ++ ".-"

redactSsn :: String -> String
redactSsn = replaceMatches match "[REDACTED:ssn]"
  where
    match i text
        | i + 10 < length text && boundaryLeft i text && digitsAt i 3 text
            && atChar (i + 3) text == '-' && digitsAt (i + 4) 2 text
            && atChar (i + 6) text == '-' && digitsAt (i + 7) 4 text
            && boundaryRight (i + 10) text = Just (i + 10)
        | otherwise = Nothing
    atChar i text = text !! i
    boundaryLeft i text = i == 0 || not (isWord (text !! (i - 1)))
    boundaryRight i text = i >= length text - 1 || not (isWord (text !! (i + 1)))
    digitsAt i count text = i >= 0 && i + count <= length text && all isDigit (take count (drop i text))
    isWord c = isAlphaNum c || c == '_'

redactCard :: String -> String
redactCard = replaceMatches match "[REDACTED:credit_card]"
  where
    match i text
        | boundaryLeft i text = case parseGroups i text of
            Just finish | boundaryRight finish text -> Just finish
            _ -> Nothing
        | otherwise = Nothing
    parseGroups i text = go i (1 :: Int)
      where
        go position group
            | group > 4 = Just (position - 1)
            | not (digitsAt position 4 text) = Nothing
            | otherwise =
                let next = position + 4
                    after = if group < 4 && next < length text && text !! next `elem` " -" then next + 1 else next
                in go after (group + 1)
    digitsAt i count text = i + count <= length text && all isDigit (take count (drop i text))
    boundaryLeft i text = i == 0 || not (isWord (text !! (i - 1)))
    boundaryRight i text = i >= length text - 1 || not (isWord (text !! (i + 1)))
    isWord c = isAlphaNum c || c == '_'

redactPhone :: String -> String
redactPhone = replaceMatches match "[REDACTED:phone]"
  where
    match i text
        | not (boundaryLeft i text) = Nothing
        | otherwise = case [finish | Just finish <- candidates, boundaryRightAt text finish] of
            (finish:_) -> Just finish
            [] -> Nothing
      where
        candidates =
            [parseBody i text] ++
            [parseBody (skipSeparator (i + 1) text) text | atChar i text == '1'] ++
            [parseBody (skipSeparator (i + 2) text) text | take 2 (drop i text) == "+1"]
    parseBody start text = go start
      where
        go position
            | position > length text = Nothing
            | position < length text && text !! position == '(' =
                if digitsAt (position + 1) 3 text && position + 4 < length text && text !! (position + 4) == ')'
                    then finish (position + 5)
                    else Nothing
            | digitsAt position 3 text = finish (position + 3)
            | otherwise = Nothing
        finish position =
            let p1 = skipSeparator position text
            in if digitsAt p1 3 text
                then let p2 = skipSeparator (p1 + 3) text
                     in if digitsAt p2 4 text then Just (p2 + 3) else Nothing
                else Nothing
    digitsAt i count text = i >= 0 && i + count <= length text && all isDigit (take count (drop i text))
    atChar i text = if i < length text then text !! i else '\0'
    skipSeparator i text = if i < length text && text !! i `elem` " -." then i + 1 else i
    boundaryLeft i text = i == 0 || not (isWord (text !! (i - 1)))
    boundaryRightAt text finish = finish >= length text - 1 || not (isWord (text !! (finish + 1)))
    isWord c = isAlphaNum c || c == '_'

replaceMatches :: (Int -> String -> Maybe Int) -> String -> String -> String
replaceMatches match replacement text = go 0 ""
  where
    n = length text
    go cursor output
        | cursor >= n = output
        | Just finish <- match cursor text = go (finish + 1) (output ++ replacement)
        | otherwise = go (cursor + 1) (output ++ [text !! cursor])

redactValue :: Json -> Json
redactValue (JString text) = JString (piiRedact text)
redactValue (JArray values) = JArray (map redactValue values)
redactValue (JObject fields) = JObject [(key, redactValue value) | (key, value) <- fields]
redactValue value = value

redactEventValue :: Json -> Either AgentError Json
redactEventValue value = fst <$> go 0 1 value
  where
    policyError message = AgentError "POLICY_ERROR" message
    go :: Int -> Int -> Json -> Either AgentError (Json, Int)
    go depth nodes item
        | depth > 32 = Left (policyError "pii: event data exceeds redaction max depth")
        | depth > 0 && counted > 4096 = Left (policyError "pii: event data exceeds redaction max nodes")
        | otherwise = case item of
            JString text
                | utf8Length text > 1048576 ->
                    Left (policyError "pii: event data exceeds redaction max string size")
                | otherwise -> Right (JString (piiRedact text), counted)
            JArray values -> do
                (items, finalNodes) <- foldM collect ([], counted) values
                Right (JArray (reverse items), finalNodes)
            JObject fields -> do
                (pairs, finalNodes) <- foldM collectField ([], counted) fields
                Right (JObject (reverse pairs), finalNodes)
            _ -> Right (item, counted)
      where
        counted = if depth > 0 then nodes + 1 else nodes
        collect (acc, current) child = do
            (redacted, next) <- go (depth + 1) current child
            Right (redacted : acc, next)
        collectField (acc, current) (key, child) = do
            (redacted, next) <- go (depth + 1) current child
            Right ((key, redacted) : acc, next)

utf8Length :: String -> Int
utf8Length = sum . map charBytes
  where
    charBytes ch
        | code <= 0x7f = 1
        | code <= 0x7ff = 2
        | code <= 0xffff = 3
        | otherwise = 4
      where
        code = ord ch
