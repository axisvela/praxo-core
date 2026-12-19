type
  TokenKind = enum
    tkLiteral, tkAny, tkDigit, tkWord, tkSpace, tkClass

  Token = object
    kind: TokenKind
    literal: char
    ranges: seq[(char, char)]
    negated: bool
    minimum: int
    maximum: int

  ParsedPattern = object
    tokens: seq[Token]
    anchoredStart: bool
    anchoredEnd: bool
    valid: bool

proc addRange(token: var Token, first, last: char) =
  token.ranges.add((first, last))

proc parseClass(pattern: string, start: int): tuple[token: Token, next: int, valid: bool] =
  result.token.kind = tkClass
  result.token.minimum = 1
  result.token.maximum = 1
  var index = start + 1
  if index < pattern.len and pattern[index] == '^':
    result.token.negated = true
    inc index
  var closed = false
  while index < pattern.len:
    if pattern[index] == ']':
      closed = true
      break
    var first = pattern[index]
    if first == '\\' and index + 1 < pattern.len:
      inc index
      first = pattern[index]
      case first
      of 'd':
        result.token.addRange('0', '9')
        inc index
        continue
      of 'w':
        result.token.addRange('a', 'z')
        result.token.addRange('A', 'Z')
        result.token.addRange('0', '9')
        result.token.addRange('_', '_')
        inc index
        continue
      of 's':
        result.token.addRange(' ', ' ')
        result.token.addRange('\t', '\r')
        inc index
        continue
      else:
        discard
    if index + 2 < pattern.len and pattern[index + 1] == '-' and pattern[index + 2] != ']':
      let last = pattern[index + 2]
      if last < first:
        return
      result.token.addRange(first, last)
      index += 3
    else:
      result.token.addRange(first, first)
      inc index
  if not closed or result.token.ranges.len == 0:
    return
  result.next = index + 1
  result.valid = true

proc parsePattern(pattern: string): ParsedPattern =
  result.valid = true
  var index = 0
  if index < pattern.len and pattern[index] == '^':
    result.anchoredStart = true
    inc index
  let endLimit = if pattern.len > index and pattern[pattern.len - 1] == '$' and
      (pattern.len < 2 or pattern[pattern.len - 2] != '\\'):
    result.anchoredEnd = true
    pattern.len - 1
  else:
    pattern.len
  while index < endLimit:
    var token = Token(kind: tkLiteral, minimum: 1, maximum: 1)
    let character = pattern[index]
    var consumed = false
    if character == '\\' and index + 1 < endLimit:
      inc index
      let escaped = pattern[index]
      case escaped
      of 'd':
        token.kind = tkDigit
      of 'w':
        token.kind = tkWord
      of 's':
        token.kind = tkSpace
      of 'n':
        token.literal = '\n'
      of 'r':
        token.literal = '\r'
      of 't':
        token.literal = '\t'
      else:
        token.literal = escaped
      inc index
      consumed = true
    elif character == '.':
      token.kind = tkAny
      inc index
      consumed = true
    elif character == '[':
      let parsed = parseClass(pattern, index)
      if not parsed.valid:
        result.valid = false
        return
      token = parsed.token
      index = parsed.next
      consumed = true
    elif character in {'(', ')', '|', '{', '}', '*', '+', '?', ']'}:
      result.valid = false
      return
    else:
      token.literal = character
      inc index
      consumed = true
    if not consumed:
      result.valid = false
      return
    if index < endLimit:
      case pattern[index]
      of '*':
        token.minimum = 0
        token.maximum = high(int)
        inc index
      of '+':
        token.minimum = 1
        token.maximum = high(int)
        inc index
      of '?':
        token.minimum = 0
        token.maximum = 1
        inc index
      of '{':
        inc index
        var minimum = 0
        var digits = 0
        while index < endLimit and pattern[index] in {'0'..'9'}:
          minimum = minimum * 10 + ord(pattern[index]) - ord('0')
          inc index
          inc digits
          if digits > 6:
            result.valid = false
            return
        if digits == 0:
          result.valid = false
          return
        var maximum = minimum
        if index < endLimit and pattern[index] == ',':
          inc index
          if index < endLimit and pattern[index] == '}':
            maximum = high(int)
          else:
            maximum = 0
            digits = 0
            while index < endLimit and pattern[index] in {'0'..'9'}:
              maximum = maximum * 10 + ord(pattern[index]) - ord('0')
              inc index
              inc digits
              if digits > 6:
                result.valid = false
                return
            if digits == 0:
              result.valid = false
              return
        if index >= endLimit or pattern[index] != '}' or maximum < minimum:
          result.valid = false
          return
        inc index
        token.minimum = minimum
        token.maximum = maximum
      else:
        discard
      if index < endLimit and pattern[index] == '?':
        inc index
      if index < endLimit and pattern[index] in {'*', '+', '?'}:
        result.valid = false
        return
    result.tokens.add(token)

proc isWord(character: char): bool =
  return character in {'a'..'z', 'A'..'Z', '0'..'9', '_'}

proc atomMatches(token: Token, character: char): bool =
  case token.kind
  of tkLiteral:
    return character == token.literal
  of tkAny:
    return character != '\n'
  of tkDigit:
    return character in {'0'..'9'}
  of tkWord:
    return isWord(character)
  of tkSpace:
    return character in {' ', '\t', '\n', '\r', '\f', '\v'}
  of tkClass:
    var found = false
    for (first, last) in token.ranges:
      if character >= first and character <= last:
        found = true
        break
    if token.negated:
      return not found
    return found

proc matchFrom(tokens: seq[Token], tokenIndex: int, text: string, textIndex: int,
               anchoredEnd: bool): bool =
  if tokenIndex >= tokens.len:
    return (not anchoredEnd) or textIndex == text.len
  let token = tokens[tokenIndex]
  if token.maximum == 1 and token.minimum == 1:
    if textIndex < text.len and atomMatches(token, text[textIndex]):
      return matchFrom(tokens, tokenIndex + 1, text, textIndex + 1, anchoredEnd)
    return false
  var ends: seq[int] = @[]
  var position = textIndex
  ends.add(position)
  while ends.len - 1 < token.maximum and position < text.len and atomMatches(token, text[position]):
    inc position
    ends.add(position)
  var count = ends.high
  while count >= token.minimum:
    if matchFrom(tokens, tokenIndex + 1, text, ends[count], anchoredEnd):
      return true
    dec count
  return false

proc patternMatchesChecked*(value, pattern: string): tuple[matched: bool, valid: bool] =
  let parsed = parsePattern(pattern)
  result.valid = parsed.valid
  if not parsed.valid:
    return
  if parsed.anchoredStart:
    result.matched = matchFrom(parsed.tokens, 0, value, 0, parsed.anchoredEnd)
    return
  for start in 0 .. value.len:
    if matchFrom(parsed.tokens, 0, value, start, parsed.anchoredEnd):
      result.matched = true
      return

proc patternMatches*(value: string, pattern: string): bool =
  return patternMatchesChecked(value, pattern).matched
