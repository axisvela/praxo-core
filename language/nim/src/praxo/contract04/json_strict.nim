import std/[json, math, sets, strutils]

type
  JsonStrictError04* = object of CatchableError
    code*: string

const
  StrictMaxInputBytes04* = 1 shl 20
  StrictMaxDepth04* = 128
  MaxSafeJsonInt04 = 9007199254740991'i64
  MinSafeJsonInt04 = -9007199254740991'i64

proc raiseStrict(code, message: string) {.noreturn.} =
  var err = newException(JsonStrictError04, code & "|" & message)
  err.code = code
  raise err

proc validUtf8Bytes(text: string): bool =
  var i = 0
  while i < text.len:
    let b0 = uint8(text[i])
    if b0 < 0x80'u8:
      inc i
      continue
    var extra = 0
    var code = 0'u32
    if (b0 and 0xE0'u8) == 0xC0'u8:
      extra = 1
      code = uint32(b0 and 0x1F'u8)
    elif (b0 and 0xF0'u8) == 0xE0'u8:
      extra = 2
      code = uint32(b0 and 0x0F'u8)
    elif (b0 and 0xF8'u8) == 0xF0'u8:
      extra = 3
      code = uint32(b0 and 0x07'u8)
    else:
      return false
    inc i
    for _ in 0 ..< extra:
      if i >= text.len:
        return false
      let bi = uint8(text[i])
      if (bi and 0xC0'u8) != 0x80'u8:
        return false
      code = (code shl 6) or uint32(bi and 0x3F'u8)
      inc i
    if extra == 1 and code < 0x80'u32:
      return false
    if extra == 2 and (code < 0x800'u32 or (code >= 0xD800'u32 and code <= 0xDFFF'u32)):
      return false
    if extra == 3 and (code < 0x10000'u32 or code > 0x10FFFF'u32):
      return false
  true

type StrictParser04 = object
  text: string
  pos: int

proc skipWs(p: var StrictParser04) =
  while p.pos < p.text.len and p.text[p.pos] in {' ', '\t', '\n', '\r'}:
    inc p.pos

proc hex4(p: var StrictParser04): int =
  if p.pos + 4 > p.text.len:
    raiseStrict("CONFIG_JSON_INVALID", "invalid unicode escape")
  result = 0
  for _ in 0 ..< 4:
    let ch = p.text[p.pos]
    inc p.pos
    var digit = -1
    if ch >= '0' and ch <= '9':
      digit = ord(ch) - ord('0')
    elif ch >= 'a' and ch <= 'f':
      digit = ord(ch) - ord('a') + 10
    elif ch >= 'A' and ch <= 'F':
      digit = ord(ch) - ord('A') + 10
    if digit < 0:
      raiseStrict("CONFIG_JSON_INVALID", "invalid unicode escape")
    result = result * 16 + digit

proc appendUtf8CodePoint(outp: var string, code: int) =
  let c = uint32(code)
  if c < 0x80'u32:
    outp.add(char(c))
  elif c < 0x800'u32:
    outp.add(char(0xC0'u32 or (c shr 6)))
    outp.add(char(0x80'u32 or (c and 0x3F'u32)))
  elif c < 0x10000'u32:
    outp.add(char(0xE0'u32 or (c shr 12)))
    outp.add(char(0x80'u32 or ((c shr 6) and 0x3F'u32)))
    outp.add(char(0x80'u32 or (c and 0x3F'u32)))
  else:
    outp.add(char(0xF0'u32 or (c shr 18)))
    outp.add(char(0x80'u32 or ((c shr 12) and 0x3F'u32)))
    outp.add(char(0x80'u32 or ((c shr 6) and 0x3F'u32)))
    outp.add(char(0x80'u32 or (c and 0x3F'u32)))

proc parseStr(p: var StrictParser04): string =
  inc p.pos
  result = ""
  while p.pos < p.text.len:
    let ch = p.text[p.pos]
    inc p.pos
    if ch == '"':
      return result
    if ch == '\\':
      if p.pos >= p.text.len:
        raiseStrict("CONFIG_JSON_INVALID", "unterminated escape")
      let esc = p.text[p.pos]
      inc p.pos
      case esc
      of '"': result.add('"')
      of '\\': result.add('\\')
      of '/': result.add('/')
      of 'b': result.add('\b')
      of 'f': result.add('\f')
      of 'n': result.add('\n')
      of 'r': result.add('\r')
      of 't': result.add('\t')
      of 'u':
        var code = p.hex4()
        if code >= 0xD800 and code <= 0xDBFF:
          if p.pos + 2 > p.text.len or p.text[p.pos] != '\\' or p.text[p.pos + 1] != 'u':
            raiseStrict("CONFIG_JSON_INVALID", "unpaired surrogate")
          p.pos += 2
          let low = p.hex4()
          if low < 0xDC00 or low > 0xDFFF:
            raiseStrict("CONFIG_JSON_INVALID", "unpaired surrogate")
          code = 0x10000 + ((code - 0xD800) shl 10) + (low - 0xDC00)
        elif code >= 0xDC00 and code <= 0xDFFF:
          raiseStrict("CONFIG_JSON_INVALID", "unpaired surrogate")
        appendUtf8CodePoint(result, code)
      else:
        raiseStrict("CONFIG_JSON_INVALID", "invalid escape sequence")
      continue
    if ord(ch) < 0x20:
      raiseStrict("CONFIG_JSON_INVALID", "unescaped control character")
    result.add(ch)
  raiseStrict("CONFIG_JSON_INVALID", "unterminated string")

proc isDigitCh(ch: char): bool = ch >= '0' and ch <= '9'

proc parseNum(p: var StrictParser04): JsonNode =
  let start = p.pos
  if p.pos < p.text.len and p.text[p.pos] == '-':
    inc p.pos
  if p.pos >= p.text.len:
    raiseStrict("CONFIG_JSON_INVALID", "invalid number")
  if p.text[p.pos] == '0':
    inc p.pos
  elif p.text[p.pos] >= '1' and p.text[p.pos] <= '9':
    inc p.pos
    while p.pos < p.text.len and isDigitCh(p.text[p.pos]):
      inc p.pos
  else:
    raiseStrict("CONFIG_JSON_INVALID", "invalid number")
  var isFloat = false
  if p.pos < p.text.len and p.text[p.pos] == '.':
    isFloat = true
    inc p.pos
    if p.pos >= p.text.len or not isDigitCh(p.text[p.pos]):
      raiseStrict("CONFIG_JSON_INVALID", "invalid fraction")
    while p.pos < p.text.len and isDigitCh(p.text[p.pos]):
      inc p.pos
  if p.pos < p.text.len and (p.text[p.pos] == 'e' or p.text[p.pos] == 'E'):
    isFloat = true
    inc p.pos
    if p.pos < p.text.len and (p.text[p.pos] == '+' or p.text[p.pos] == '-'):
      inc p.pos
    if p.pos >= p.text.len or not isDigitCh(p.text[p.pos]):
      raiseStrict("CONFIG_JSON_INVALID", "invalid exponent")
    while p.pos < p.text.len and isDigitCh(p.text[p.pos]):
      inc p.pos
  let token = p.text[start ..< p.pos]
  if not isFloat:
    var value = 0'i64
    try:
      value = parseBiggestInt(token)
    except ValueError:
      raiseStrict("CONFIG_JSON_INVALID", "integer exceeds exact JSON range")
    if value < MinSafeJsonInt04 or value > MaxSafeJsonInt04:
      raiseStrict("CONFIG_JSON_INVALID", "integer exceeds exact JSON range")
    return newJInt(value)
  var fval = 0.0
  try:
    fval = parseFloat(token)
  except ValueError:
    raiseStrict("CONFIG_JSON_INVALID", "non-finite number is not allowed")
  if classify(fval) in {fcNan, fcInf, fcNegInf}:
    raiseStrict("CONFIG_JSON_INVALID", "non-finite number is not allowed")
  result = newJFloat(fval)

proc parseVal(p: var StrictParser04, depth: int): JsonNode

proc parseObj(p: var StrictParser04, depth: int): JsonNode =
  inc p.pos
  result = newJObject()
  var seen = initHashSet[string]()
  p.skipWs()
  if p.pos < p.text.len and p.text[p.pos] == '}':
    inc p.pos
    return result
  while true:
    p.skipWs()
    if p.pos >= p.text.len or p.text[p.pos] != '"':
      raiseStrict("CONFIG_JSON_INVALID", "object key must be a string")
    let key = p.parseStr()
    if key in seen:
      raiseStrict("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key")
    seen.incl(key)
    p.skipWs()
    if p.pos >= p.text.len or p.text[p.pos] != ':':
      raiseStrict("CONFIG_JSON_INVALID", "expected colon after object key")
    inc p.pos
    result[key] = p.parseVal(depth)
    p.skipWs()
    if p.pos >= p.text.len:
      raiseStrict("CONFIG_JSON_INVALID", "unterminated object")
    let sep = p.text[p.pos]
    inc p.pos
    if sep == '}':
      return result
    if sep != ',':
      raiseStrict("CONFIG_JSON_INVALID", "expected comma or object end")

proc parseArr(p: var StrictParser04, depth: int): JsonNode =
  inc p.pos
  result = newJArray()
  p.skipWs()
  if p.pos < p.text.len and p.text[p.pos] == ']':
    inc p.pos
    return result
  while true:
    result.add(p.parseVal(depth))
    p.skipWs()
    if p.pos >= p.text.len:
      raiseStrict("CONFIG_JSON_INVALID", "unterminated array")
    let sep = p.text[p.pos]
    inc p.pos
    if sep == ']':
      return result
    if sep != ',':
      raiseStrict("CONFIG_JSON_INVALID", "expected comma or array end")

proc expectLit(p: var StrictParser04, lit: string, node: JsonNode): JsonNode =
  if p.pos + lit.len > p.text.len or p.text[p.pos ..< p.pos + lit.len] != lit:
    raiseStrict("CONFIG_JSON_INVALID", "invalid literal")
  p.pos += lit.len
  result = node

proc parseVal(p: var StrictParser04, depth: int): JsonNode =
  if depth > StrictMaxDepth04:
    raiseStrict("CONFIG_JSON_INVALID", "maximum nesting depth exceeded")
  p.skipWs()
  if p.pos >= p.text.len:
    raiseStrict("CONFIG_JSON_INVALID", "unexpected end of input")
  let ch = p.text[p.pos]
  case ch
  of '{': return p.parseObj(depth + 1)
  of '[': return p.parseArr(depth + 1)
  of '"': return newJString(p.parseStr())
  of 't': return p.expectLit("true", newJBool(true))
  of 'f': return p.expectLit("false", newJBool(false))
  of 'n': return p.expectLit("null", newJNull())
  of '-', '0'..'9': return p.parseNum()
  else:
    raiseStrict("CONFIG_JSON_INVALID", "unexpected character in JSON input")

proc parseStrictAny04*(text: string): JsonNode =
  if text.len > StrictMaxInputBytes04:
    raiseStrict("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
  if not validUtf8Bytes(text):
    raiseStrict("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8")
  var p = StrictParser04(text: text, pos: 0)
  p.skipWs()
  result = p.parseVal(0)
  p.skipWs()
  if p.pos != p.text.len:
    raiseStrict("CONFIG_JSON_TRAILING", "trailing data after JSON value")

proc parseStrictDoc04*(text: string): JsonNode =
  result = parseStrictAny04(text)
  if result.kind != JObject:
    raiseStrict("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")

proc deepCopy04*(value: JsonNode): JsonNode =
  if value.isNil:
    return nil
  case value.kind
  of JObject:
    result = newJObject()
    for k, v in value.pairs:
      result[k] = deepCopy04(v)
  of JArray:
    result = newJArray()
    for item in value.items:
      result.add(deepCopy04(item))
  of JString:
    result = newJString(value.getStr())
  of JInt:
    result = newJInt(value.getInt())
  of JFloat:
    result = newJFloat(value.getFloat())
  of JBool:
    result = newJBool(value.getBool())
  of JNull:
    result = newJNull()

proc deepUpdate04*(target: var JsonNode, patch: JsonNode) =
  if target.isNil or target.kind != JObject or patch.isNil or patch.kind != JObject:
    return
  for key, value in patch.pairs:
    if value.kind == JObject and target.hasKey(key) and target[key].kind == JObject:
      var child = target[key]
      deepUpdate04(child, value)
      target[key] = child
    else:
      target[key] = deepCopy04(value)
