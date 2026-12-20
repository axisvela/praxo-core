module Praxo.Pattern (matchPattern) where

import Control.Monad (foldM)
import Data.Array (Array, (!), listArray)
import Data.Char (chr, digitToInt, isAlphaNum, isHexDigit, ord)
import qualified Data.IntSet as IntSet
import Data.List (foldl', sortBy)

maxPatternLength :: Int
maxPatternLength = 256

maxDepth :: Int
maxDepth = 32

maxRepeat :: Int
maxRepeat = 1000

maxOverlapping :: Int
maxOverlapping = 3

maxCodePoint :: Int
maxCodePoint = 0x10FFFF

type CharSet = [(Int, Int)]

unsupported :: Either String a
unsupported = Left "SCHEMA_PATTERN_UNSUPPORTED"

emptySet :: CharSet
emptySet = []

singleSet :: Char -> CharSet
singleSet c = [(ord c, ord c)]

rangeSet :: Char -> Char -> CharSet
rangeSet low high = [(ord low, ord high)]

predicateSet :: String -> CharSet
predicateSet = normalizeSet . map (\c -> (ord c, ord c))

normalizeSet :: [(Int, Int)] -> CharSet
normalizeSet = merge . sortBy (\(a, _) (b, _) -> compare a b)
  where
    merge [] = []
    merge [item] = [item]
    merge ((low, high) : (low2, high2) : rest)
        | low2 <= high + 1 = merge ((low, max high high2) : rest)
        | otherwise = (low, high) : merge ((low2, high2) : rest)

unionSet :: CharSet -> CharSet -> CharSet
unionSet left right = normalizeSet (left ++ right)

overlaps :: CharSet -> CharSet -> Bool
overlaps left right = any (\((low1, high1), (low2, high2)) -> low1 <= high2 && low2 <= high1)
    [(a, b) | a <- left, b <- right]

negateSet :: CharSet -> CharSet
negateSet = normalizeSet . go 0
  where
    go next [] = [(next, maxCodePoint) | next <= maxCodePoint]
    go next ((low, high) : rest)
        | next < low = (next, low - 1) : go (high + 1) rest
        | otherwise = go (high + 1) rest

containsChar :: CharSet -> Char -> Bool
containsChar set c = any (\(low, high) -> code >= low && code <= high) set
  where
    code = ord c

singleCode :: CharSet -> Either String Char
singleCode [(low, high)] | low == high = Right (chr low)
singleCode _ = unsupported

dotSet :: CharSet
dotSet = negateSet (singleSet '\n')

wordChars :: String
wordChars = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"

spaceChars :: String
spaceChars = " \t\n\f\r"

digitSet :: CharSet
digitSet = predicateSet "0123456789"

wordSet :: CharSet
wordSet = predicateSet wordChars

spaceSet :: CharSet
spaceSet = predicateSet spaceChars

isWordChar :: Char -> Bool
isWordChar c = c `elem` wordChars

isAsciiDigit :: Char -> Bool
isAsciiDigit c = c >= '0' && c <= '9'

data Assert = AStart | AEnd | AWord | ANonWord

data Quant = Quant Int (Maybe Int)

data AtomNode = AChar CharSet | AAssert Assert | AGroup [Branch]

type Term = (AtomNode, Quant)

type Branch = [Term]

data Node = NEmpty | NChar CharSet | NAssert Assert | NSeq [Node] | NAlt [Node] | NRepeat Node Int (Maybe Int)

data AtomInfo = AtomInfo
    { aiCharset :: CharSet
    , aiFirst :: CharSet
    , aiNullable :: Bool
    , aiHasVariable :: Bool
    , aiInnerOverlap :: Bool
    , aiAmbiguous :: Bool
    , aiActive :: Maybe (CharSet, Int)
    , aiGroup :: Bool
    }

data GState = GState
    { gFirst :: CharSet
    , gBranchFirst :: CharSet
    , gAllChars :: CharSet
    , gNullable :: Bool
    , gAnyNullable :: Bool
    , gHasAlt :: Bool
    , gAmbiguous :: Bool
    , gHasVariable :: Bool
    , gInnerOverlap :: Bool
    , gActive :: CharSet
    , gOverlapCount :: Int
    }

initialGroup :: GState
initialGroup = GState emptySet emptySet emptySet True False False False False False emptySet 0

matchPattern :: String -> String -> Either String Bool
matchPattern patternText input
    | length patternText > maxPatternLength
        || (toInteger (length patternText) + 1) * (toInteger (length input) + 1) ^ (2 :: Int) > 2000000 = Left "SCHEMA_PATTERN_CAPACITY"
    | otherwise = do
        branches <- parsePattern patternText
        analyzePattern branches
        let node = compilePattern branches
            size = length input
            chars = listArray (0, size - 1) input :: Array Int Char
            initial = IntSet.fromList [0 .. size]
            final = evaluate chars size node initial
        Right (not (IntSet.null final))

parsePattern :: String -> Either String [Branch]
parsePattern input = do
    (branches, remaining) <- parseAlternation 0 input
    case remaining of
        [] -> Right branches
        _ -> unsupported

parseAlternation :: Int -> String -> Either String ([Branch], String)
parseAlternation depth input = do
    (branch, remaining) <- parseBranch depth input
    case remaining of
        '|' : rest -> do
            (branches, final) <- parseAlternation depth rest
            Right (branch : branches, final)
        _ -> Right ([branch], remaining)

parseBranch :: Int -> String -> Either String (Branch, String)
parseBranch depth = go []
  where
    go acc [] = Right (reverse acc, [])
    go acc input@('|' : _) = Right (reverse acc, input)
    go acc input@(')' : _) = Right (reverse acc, input)
    go acc input = do
        (term, remaining) <- parseTerm depth input
        go (term : acc) remaining

parseTerm :: Int -> String -> Either String (Term, String)
parseTerm depth input = case input of
    '\\' : rest -> do
        (atom, remaining) <- parseEscapeOutside rest
        case atom of
            AAssert _ -> Right ((atom, Quant 1 (Just 1)), remaining)
            _ -> parseQuantification atom remaining
    '^' : rest -> Right ((AAssert AStart, Quant 1 (Just 1)), rest)
    '$' : rest -> Right ((AAssert AEnd, Quant 1 (Just 1)), rest)
    '.' : rest -> parseQuantification (AChar dotSet) rest
    '[' : rest -> do
        (set, remaining) <- parseClass rest
        parseQuantification (AChar set) remaining
    '(' : rest -> parseGroupStart depth rest
    ']' : _ -> unsupported
    first : _ | first `elem` "*+?{}" -> unsupported
    first : rest -> parseQuantification (AChar (singleSet first)) rest
    [] -> unsupported

parseGroupStart :: Int -> String -> Either String (Term, String)
parseGroupStart depth rest
    | depth + 1 >= maxDepth = unsupported
    | take 2 rest == "?:" = consumeGroup (drop 2 rest)
    | take 1 rest == "?" = unsupported
    | otherwise = consumeGroup rest
  where
    consumeGroup body = do
        (branches, remaining) <- parseAlternation (depth + 1) body
        case remaining of
            ')' : after -> parseQuantification (AGroup branches) after
            _ -> unsupported

parseQuantification :: AtomNode -> String -> Either String (Term, String)
parseQuantification atom input = case input of
    '*' : rest -> applyQuant atom (Quant 0 Nothing) rest
    '+' : rest -> applyQuant atom (Quant 1 Nothing) rest
    '?' : rest -> applyQuant atom (Quant 0 (Just 1)) rest
    '{' : rest -> do
        (quant, remaining) <- parseBraced rest
        applyQuant atom quant remaining
    _ -> withQuant atom (Quant 1 (Just 1)) input

withQuant :: AtomNode -> Quant -> String -> Either String (Term, String)
withQuant atom quant input = case input of
    '?' : rest -> Right ((atom, quant), rest)
    '+' : _ -> unsupported
    _ -> Right ((atom, quant), input)

applyQuant :: AtomNode -> Quant -> String -> Either String (Term, String)
applyQuant = withQuant

parseBraced :: String -> Either String (Quant, String)
parseBraced input = do
    let (minDigits, afterMin) = span isAsciiDigit input
    if null minDigits then unsupported else do
        let minimum = countValue minDigits
        (maximum, rest) <- case afterMin of
            ',' : afterComma -> do
                let (maxDigits, afterMax) = span isAsciiDigit afterComma
                Right (if null maxDigits then Nothing else Just (countValue maxDigits), afterMax)
            _ -> Right (Just minimum, afterMin)
        case rest of
            '}' : remaining
                | minimum > maxRepeat || maybe False (> maxRepeat) maximum -> unsupported
                | maybe False (< minimum) maximum -> unsupported
                | otherwise -> Right (Quant minimum maximum, remaining)
            _ -> unsupported

countValue :: String -> Int
countValue = foldl' (\value c -> min (maxRepeat + 1) (value * 10 + ord c - ord '0')) 0

parseEscapeOutside :: String -> Either String (AtomNode, String)
parseEscapeOutside [] = unsupported
parseEscapeOutside (code : rest)
    | code `elem` "dDwWsS" = Right (AChar (shorthandSet code), rest)
    | code == 'b' = Right (AAssert AWord, rest)
    | code == 'B' = Right (AAssert ANonWord, rest)
    | code `elem` "nrtf" = Right (AChar (singleSet (simpleEscape code)), rest)
    | code == 'x' = do
        (char, remaining) <- parseHex rest
        Right (AChar (singleSet char), remaining)
    | isAlphaNum code || code == '_' = unsupported
    | otherwise = Right (AChar (singleSet code), rest)

shorthandSet :: Char -> CharSet
shorthandSet code = case code of
    'd' -> digitSet
    'D' -> negateSet digitSet
    'w' -> wordSet
    'W' -> negateSet wordSet
    's' -> spaceSet
    'S' -> negateSet spaceSet
    _ -> emptySet

simpleEscape :: Char -> Char
simpleEscape code = case code of
    'n' -> '\n'
    'r' -> '\r'
    't' -> '\t'
    _ -> '\f'

parseHex :: String -> Either String (Char, String)
parseHex (high : low : rest) | isHexDigit high && isHexDigit low =
    Right (chr (digitToInt high * 16 + digitToInt low), rest)
parseHex _ = unsupported

parseClass :: String -> Either String (CharSet, String)
parseClass input = do
    let (negated, body) = case input of
            '^' : rest -> (True, rest)
            _ -> (False, input)
    (set, remaining) <- classItems body False emptySet Nothing
    Right (if negated then negateSet set else set, remaining)

classItems :: String -> Bool -> CharSet -> Maybe CharSet -> Either String (CharSet, String)
classItems [] _ _ _ = unsupported
classItems (']' : rest) content acc _
    | not content = unsupported
    | otherwise = Right (acc, rest)
classItems ('-' : next : rest) _ acc (Just previous)
    | next /= ']' = do
        low <- singleCode previous
        (highSet, remaining) <- classAtom (next : rest)
        high <- singleCode highSet
        if ord high < ord low then unsupported else
            classItems remaining True (unionSet acc (rangeSet low high)) Nothing
classItems input _ acc _ = do
    (set, remaining) <- classAtom input
    classItems remaining True (unionSet acc set) (Just set)

classAtom :: String -> Either String (CharSet, String)
classAtom [] = unsupported
classAtom ['\\'] = unsupported
classAtom ('\\' : code : rest) = do
    (set, remaining) <- classEscape code rest
    Right (set, remaining)
classAtom ('[' : rest) = Right (singleSet '[', rest)
classAtom (first : rest) = Right (singleSet first, rest)

classEscape :: Char -> String -> Either String (CharSet, String)
classEscape code rest
    | code `elem` "dws" = Right (shorthandSet code, rest)
    | code `elem` "DWS" = unsupported
    | code == 'b' || code == 'B' = unsupported
    | code `elem` "nrtf" = Right (singleSet (simpleEscape code), rest)
    | code == 'x' = do
        (char, remaining) <- parseHex rest
        Right (singleSet char, remaining)
    | isAlphaNum code || code == '_' = unsupported
    | otherwise = Right (singleSet code, rest)

analyzePattern :: [Branch] -> Either String ()
analyzePattern branches = analyzeBranches branches >> Right ()

analyzeBranches :: [Branch] -> Either String GState
analyzeBranches [] = Right initialGroup
analyzeBranches (branch : remaining) = do
    state <- foldTerms initialGroup branch
    go state remaining
  where
    go state [] = Right state
    go state (next : rest) = do
        afterSwitch <- foldTerms (switchBranch state) next
        go afterSwitch rest

switchBranch :: GState -> GState
switchBranch state = stateAfter
    { gHasAlt = True
    , gAmbiguous = gAmbiguous stateAfter || gNullable stateAfter
    , gBranchFirst = emptySet
    , gNullable = True
    , gActive = emptySet
    , gOverlapCount = 0
    }
  where
    stateAfter = endBranch state

endBranch :: GState -> GState
endBranch state = state
    { gAnyNullable = gAnyNullable state || gNullable state
    , gFirst = unionSet (gFirst state) (gBranchFirst state)
    }

noteBranchFirst :: CharSet -> GState -> GState
noteBranchFirst chars state
    | not (gNullable state) = state
    | otherwise = state
        { gAmbiguous = gAmbiguous state || (gHasAlt state && overlaps (gFirst state) chars)
        , gBranchFirst = unionSet (gBranchFirst state) chars
        }

foldTerms :: GState -> [Term] -> Either String GState
foldTerms = foldM step
  where
    step state (atom, quant) = case atom of
        AAssert AStart -> Right state
        AAssert AEnd -> Right state
        AAssert _ -> applyQuantifier (AtomInfo emptySet emptySet True False False False Nothing False) quant state
        AChar set -> applyQuantifier (AtomInfo set set False False False False Nothing False) quant state
        AGroup branches -> do
            info <- analyzeGroup branches
            applyQuantifier info quant state

analyzeGroup :: [Branch] -> Either String AtomInfo
analyzeGroup branches = finishGroup <$> analyzeBranches branches

finishGroup :: GState -> AtomInfo
finishGroup state = AtomInfo
    (gAllChars state')
    (gFirst state')
    (gAnyNullable state')
    (gHasVariable state')
    (gInnerOverlap state')
    (gAmbiguous state')
    (Just (gActive state', gOverlapCount state'))
    True
  where
    state' = endBranch state

applyQuantifier :: AtomInfo -> Quant -> GState -> Either String GState
applyQuantifier atom (Quant minimum maximum) state
    | quantifierVariable maximum = addVariable atom state
    | otherwise =
        let adjusted = if minimum == 0 then atom { aiNullable = True } else atom
        in addUnquantified adjusted state

quantifierVariable :: Maybe Int -> Bool
quantifierVariable maximum = case maximum of
    Just limit -> limit > 1
    Nothing -> True

addUnquantified :: AtomInfo -> GState -> Either String GState
addUnquantified atom state = do
    let state1 = noteBranchFirst (aiFirst atom) state
        state2 = state1
            { gAllChars = unionSet (gAllChars state1) (aiCharset atom)
            , gHasVariable = gHasVariable state1 || aiHasVariable atom
            }
        state3 = case aiActive atom of
            Nothing -> state2
            Just (atomActive, atomCount)
                | not (aiNullable atom) && not (overlaps (gActive state2) (aiFirst atom)) ->
                    state2 { gActive = atomActive, gOverlapCount = atomCount }
                | overlaps (gActive state2) atomActive ->
                    state2
                        { gActive = unionSet (gActive state2) atomActive
                        , gOverlapCount = max (gOverlapCount state2) atomCount
                        }
                | otherwise -> state2 { gActive = atomActive, gOverlapCount = atomCount }
    if gOverlapCount state3 > maxOverlapping then unsupported else
        Right state3 { gNullable = aiNullable atom }

addVariable :: AtomInfo -> GState -> Either String GState
addVariable atom state = do
    if aiGroup atom && aiNullable atom then unsupported else Right ()
    if aiGroup atom && aiHasVariable atom && aiInnerOverlap atom then unsupported else Right ()
    if aiGroup atom && aiAmbiguous atom then unsupported else Right ()
    let chars = if aiGroup atom && aiHasVariable atom then aiFirst atom else aiCharset atom
        state1 = noteBranchFirst chars state
        state2 = state1
            { gAllChars = unionSet (gAllChars state1) (aiCharset atom)
            , gHasVariable = True
            , gInnerOverlap = gInnerOverlap state1 || overlaps (gBranchFirst state1) chars
            }
        state3 = if aiGroup atom && aiHasVariable atom && not (overlaps (gActive state2) chars)
            then state2 { gActive = emptySet, gOverlapCount = 0 }
            else state2
        state4 = if overlaps (gActive state3) chars
            then state3
                { gActive = unionSet (gActive state3) chars
                , gOverlapCount = gOverlapCount state3 + 1
                }
            else state3 { gActive = chars, gOverlapCount = 1 }
    if gOverlapCount state4 > maxOverlapping then unsupported else
        Right state4 { gNullable = False }

compilePattern :: [Branch] -> Node
compilePattern branches = case map compileBranch branches of
    [single] -> single
    nodes -> NAlt nodes

compileBranch :: Branch -> Node
compileBranch terms = case map compileTerm terms of
    [] -> NEmpty
    [single] -> single
    nodes -> NSeq nodes

compileTerm :: Term -> Node
compileTerm (atom, Quant minimum maximum) =
    let node = compileAtom atom
    in if minimum == 1 && maximum == Just 1 then node else NRepeat node minimum maximum

compileAtom :: AtomNode -> Node
compileAtom atom = case atom of
    AChar set -> NChar set
    AAssert assertion -> NAssert assertion
    AGroup branches -> compilePattern branches

evaluate :: Array Int Char -> Int -> Node -> IntSet.IntSet -> IntSet.IntSet
evaluate chars size node positions = case node of
    NEmpty -> positions
    NChar set -> IntSet.fromList
        [position + 1 | position <- IntSet.toList positions, position < size, containsChar set (chars ! position)]
    NAssert assertion -> IntSet.filter (assertionHolds chars size assertion) positions
    NSeq nodes -> foldl' (\current child -> evaluate chars size child current) positions nodes
    NAlt nodes -> IntSet.unions [evaluate chars size child positions | child <- nodes]
    NRepeat child minimum maximum -> repeatPositions chars size child minimum maximum positions

repeatPositions :: Array Int Char -> Int -> Node -> Int -> Maybe Int -> IntSet.IntSet -> IntSet.IntSet
repeatPositions chars size child minimum maximum positions = case maximum of
    Just limit -> bounded 0 positions IntSet.empty
      where
        bounded step current acc
            | step > limit = acc
            | otherwise =
                let acc' = if step >= minimum then IntSet.union acc current else acc
                in if IntSet.null current
                    then acc'
                    else bounded (step + 1) (evaluate chars size child current) acc'
    Nothing -> closure (applyTimes minimum positions)
      where
        applyTimes count current
            | count <= 0 = current
            | IntSet.null current = current
            | otherwise = applyTimes (count - 1) (evaluate chars size child current)
        closure reached =
            let next = IntSet.union reached (evaluate chars size child reached)
            in if next == reached then reached else closure next

assertionHolds :: Array Int Char -> Int -> Assert -> Int -> Bool
assertionHolds chars size assertion position = case assertion of
    AStart -> position == 0
    AEnd -> position == size
    AWord -> leftWord /= rightWord
    ANonWord -> leftWord == rightWord
  where
    leftWord = position > 0 && isWordChar (chars ! (position - 1))
    rightWord = position < size && isWordChar (chars ! position)
