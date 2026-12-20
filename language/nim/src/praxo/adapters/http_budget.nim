import std/[strutils, tables, uri]

import ../errors
import ./http_transport

const
  httpResponseLimit* = 16 * 1024 * 1024
  httpStreamLimit* = 64 * 1024 * 1024
  httpErrorDetailLimit* = 512
  httpHeaderLimit* = 64 * 1024
  httpTrailerLimit* = 64 * 1024
  httpTrailerCountLimit* = 128
  httpInformationalLimit* = 8

const
  httpStatusLineLimit = 8192
  httpChunkLineLimit = 1024

type
  HttpResponse* = object
    status*: int
    body*: string

proc boundedDetail*(body: string, limit: int = httpErrorDetailLimit): string =
  if body.len > limit:
    return body[0 ..< limit]
  return body

proc requireResponseBudget*(body: string, limit: int, code: string,
                            message: string = "response body exceeds size limit") =
  if body.len > limit:
    raisePraxo(code, message)

proc hasControlOrSpace(value: string): bool =
  for ch in value:
    if ord(ch) <= 0x20 or ord(ch) == 0x7f:
      return true
  return false

proc validateHeader(name, value: string) =
  if name.len == 0:
    raise newException(ValueError, "http: empty header name")
  for ch in name:
    if ch notin {'!', '#', '$', '%', '&', '\'', '*', '+', '-', '.',
                 '^', '_', '`', '|', '~'} and
       not (ch in {'0'..'9', 'a'..'z', 'A'..'Z'}):
      raise newException(ValueError, "http: invalid header name")
  for ch in value:
    if (ord(ch) < 0x20 and ch != '\t') or ord(ch) == 0x7f:
      raise newException(ValueError, "http: invalid header value")

proc parseTarget(url: string): tuple[scheme, host, path: string, port: int,
                                     isIpv6: bool] =
  if url.len == 0 or hasControlOrSpace(url):
    raise newException(ValueError, "http: invalid URL")
  let parsed = parseUri(url)
  result.scheme = parsed.scheme.toLowerAscii
  if result.scheme != "http" and result.scheme != "https":
    raise newException(ValueError, "http: unsupported URL scheme")
  if parsed.username.len > 0 or parsed.password.len > 0:
    raise newException(ValueError, "http: URL credentials are not supported")
  if parsed.hostname.len == 0:
    raise newException(ValueError, "http: missing URL host")
  result.host = parsed.hostname
  result.isIpv6 = parsed.isIpv6
  if parsed.port.len == 0:
    result.port = if result.scheme == "https": 443 else: 80
  else:
    try:
      result.port = parseInt(parsed.port)
    except ValueError:
      raise newException(ValueError, "http: invalid URL port")
    if result.port < 1 or result.port > 65535:
      raise newException(ValueError, "http: invalid URL port")
  result.path = if parsed.path.len == 0: "/" else: parsed.path
  if parsed.query.len > 0:
    result.path.add("?" & parsed.query)

proc parseStatusLine(line: string): int =
  let parts = line.splitWhitespace()
  if parts.len < 2 or not parts[0].startsWith("HTTP/"):
    raise newException(IOError, "http: invalid status line")
  if parts[1].len != 3:
    raise newException(IOError, "http: invalid status code")
  for ch in parts[1]:
    if ch notin {'0'..'9'}:
      raise newException(IOError, "http: invalid status code")
  result = parseInt(parts[1])
  if result < 100 or result > 999:
    raise newException(IOError, "http: invalid status code")

proc parseResponseHeader(line, kind: string): (string, string) =
  let colon = line.find(':')
  if colon <= 0:
    raise newException(IOError, "http: invalid " & kind)
  let name = line[0 ..< colon].strip().toLowerAscii()
  if name.len == 0:
    raise newException(IOError, "http: invalid " & kind)
  let value = line[colon + 1 .. ^1].strip()
  for ch in name:
    if ch notin {'!', '#', '$', '%', '&', '\'', '*', '+', '-', '.',
                 '^', '_', '`', '|', '~'} and
       not (ch in {'0'..'9', 'a'..'z'}):
      raise newException(IOError, "http: invalid " & kind)
  for ch in value:
    if (ord(ch) < 0x20 and ch != '\t') or ord(ch) == 0x7f:
      raise newException(IOError, "http: invalid " & kind)
  result = (name, value)

proc parseHexSize(line: string): int =
  let hexPart = line.split(';')[0].strip()
  if hexPart.len == 0:
    raise newException(IOError, "http: invalid chunk size")
  var value = 0
  for ch in hexPart:
    let digit =
      if ch in {'0'..'9'}: ord(ch) - ord('0')
      elif ch in {'a'..'f'}: ord(ch) - ord('a') + 10
      elif ch in {'A'..'F'}: ord(ch) - ord('A') + 10
      else: raise newException(IOError, "http: invalid chunk size")
    if value > (high(int) - digit) div 16:
      raise newException(IOError, "http: invalid chunk size")
    value = value * 16 + digit
  result = value

proc parseContentLength(value: string): int =
  let raw = value.strip()
  if raw.len == 0:
    raise newException(IOError, "http: invalid content length")
  var parsed = 0
  for ch in raw:
    if ch notin {'0'..'9'}:
      raise newException(IOError, "http: invalid content length")
    let digit = ord(ch) - ord('0')
    if parsed > (high(int) - digit) div 10:
      raise newException(IOError, "http: invalid content length")
    parsed = parsed * 10 + digit
  result = parsed

proc readResponseHead(connection: var HttpConnection, deadline: Deadline,
                      headerLimit, informationalLimit: int):
                      tuple[status: int, headers: Table[string, string]] =
  var headerBytes = 0
  var informationalCount = 0
  while true:
    checkDeadline(deadline)
    let statusLine = httpReadLine(connection, httpStatusLineLimit)
    headerBytes += statusLine.len + 2
    if headerBytes > headerLimit:
      raise newException(IOError, "http: response headers too large")
    let status = parseStatusLine(statusLine)
    var headers = initTable[string, string]()
    while true:
      checkDeadline(deadline)
      let line = httpReadLine(connection, headerLimit)
      headerBytes += line.len + 2
      if headerBytes > headerLimit:
        raise newException(IOError, "http: response headers too large")
      if line.len == 0:
        break
      let (name, value) = parseResponseHeader(line, "response header")
      headers[name] = value
    if status == 101 or headers.hasKey("upgrade"):
      raise newException(IOError, "http: unsupported protocol upgrade")
    if status >= 100 and status < 200:
      inc informationalCount
      if informationalCount > informationalLimit:
        raise newException(IOError, "http: too many informational responses")
      continue
    if status >= 300 and status < 400:
      raise newException(IOError,
        "http: redirect responses are not supported")
    return (status, headers)

proc readTrailers(connection: var HttpConnection, deadline: Deadline,
                  trailerLimit, trailerCountLimit: int) =
  var trailerBytes = 0
  var trailerCount = 0
  while true:
    checkDeadline(deadline)
    let line = httpReadLine(connection, trailerLimit + 2)
    trailerBytes += line.len + 2
    if trailerBytes > trailerLimit:
      raise newException(IOError, "http: response trailers too large")
    if line.len == 0:
      return
    inc trailerCount
    if trailerCount > trailerCountLimit:
      raise newException(IOError, "http: too many response trailers")
    let (name, value) = parseResponseHeader(line, "response trailer")
    discard name
    discard value

type LineSink = object
  callback: proc(line: string)
  pending: string

proc pushLineSink(sink: var LineSink, chunk: string) =
  if sink.callback == nil or chunk.len == 0:
    return
  sink.pending.add(chunk)
  while true:
    let newline = sink.pending.find('\n')
    if newline < 0:
      break
    var line = sink.pending[0 ..< newline]
    if line.len > 0 and line[^1] == '\r':
      line.setLen(line.len - 1)
    if newline + 1 < sink.pending.len:
      sink.pending = sink.pending[newline + 1 .. ^1]
    else:
      sink.pending.setLen(0)
    sink.callback(line)

proc finishLineSink(sink: var LineSink) =
  if sink.callback == nil or sink.pending.len == 0:
    return
  var line = sink.pending
  sink.pending.setLen(0)
  if line.len > 0 and line[^1] == '\r':
    line.setLen(line.len - 1)
  sink.callback(line)

proc readChunkedBody(connection: var HttpConnection, deadline: Deadline,
                     limit, trailerLimit, trailerCountLimit: int,
                     sink: var LineSink): string =
  var payload = ""
  while true:
    checkDeadline(deadline)
    let sizeLine = httpReadLine(connection, httpChunkLineLimit).strip()
    let chunkSize = parseHexSize(sizeLine)
    if chunkSize == 0:
      readTrailers(connection, deadline, trailerLimit, trailerCountLimit)
      break
    if payload.len > limit or chunkSize > limit - payload.len:
      raise newException(ValueError, "response body exceeds size limit")
    let chunk = httpReadExact(connection, chunkSize)
    payload.add(chunk)
    pushLineSink(sink, chunk)
    if httpReadExact(connection, 2) != "\r\n":
      raise newException(IOError, "http: invalid chunk terminator")
  result = payload

proc readBody(connection: var HttpConnection, deadline: Deadline,
              verb: string, status: int,
              headers: Table[string, string], limit, trailerLimit,
              trailerCountLimit: int,
              onLine: proc(line: string) = nil): string =
  if verb == "HEAD" or status == 204 or status == 304:
    return ""
  var sink = LineSink(callback: onLine)
  let transferEncoding =
    headers.getOrDefault("transfer-encoding", "").toLowerAscii()
  if transferEncoding.contains("chunked"):
    result = readChunkedBody(connection, deadline, limit, trailerLimit,
                             trailerCountLimit, sink)
    finishLineSink(sink)
    return
  if headers.hasKey("content-length"):
    let expected = parseContentLength(headers["content-length"])
    if expected > limit:
      raise newException(ValueError, "response body exceeds size limit")
    var payload = ""
    var remaining = expected
    while remaining > 0:
      checkDeadline(deadline)
      let chunk = httpReadChunk(connection, min(remaining, 8192))
      if chunk.len == 0:
        raise newException(IOError,
          "http: connection closed before complete body")
      remaining -= chunk.len
      payload.add(chunk)
      pushLineSink(sink, chunk)
    finishLineSink(sink)
    return payload
  var payload = ""
  while true:
    checkDeadline(deadline)
    let chunk = httpReadChunk(connection, 8192)
    if chunk.len == 0:
      break
    if payload.len > limit or chunk.len > limit - payload.len:
      raise newException(ValueError, "response body exceeds size limit")
    payload.add(chunk)
    pushLineSink(sink, chunk)
  finishLineSink(sink)
  result = payload

proc fail(code, baseMessage, detail: string) {.noreturn.} =
  if baseMessage.len > 0:
    raisePraxo(code, baseMessage & ": " & detail)
  raisePraxo(code, detail)

proc boundedRequest*(url, verb: string,
                     headers: openArray[(string, string)],
                     body: string, limit, timeoutMs: int, code: string,
                     baseMessage: string = "", caFile: string = "",
                     headerLimit: int = httpHeaderLimit,
                     trailerLimit: int = httpTrailerLimit,
                     trailerCountLimit: int = httpTrailerCountLimit,
                     informationalLimit: int = httpInformationalLimit,
                     onLine: proc(line: string) = nil
                     ): HttpResponse =
  if limit < 1:
    raisePraxo(code, "http: invalid response size limit")
  if headerLimit < 1:
    raisePraxo(code, "http: invalid response header limit")
  if trailerLimit < 0 or trailerCountLimit < 0 or informationalLimit < 0:
    raisePraxo(code, "http: invalid response budget")
  if verb.len == 0 or hasControlOrSpace(verb):
    raisePraxo(code, "http: invalid request method")
  for ch in verb:
    if ch notin {'A'..'Z', 'a'..'z'}:
      raisePraxo(code, "http: invalid request method")
  let deadline = newDeadline(timeoutMs)
  try:
    checkDeadline(deadline)
    let target = parseTarget(url)
    for (name, value) in headers:
      validateHeader(name, value)

    let hostValue = if target.isIpv6: "[" & target.host & "]" else: target.host
    let defaultPort = if target.scheme == "https": 443 else: 80
    let hostHeader = if target.port == defaultPort:
        hostValue
      else:
        hostValue & ":" & $target.port

    var headerLines = @[
      verb & " " & target.path & " HTTP/1.1",
      "Host: " & hostHeader,
      "Connection: close",
    ]
    var hasContentLength = false
    var hasUserAgent = false
    for (name, value) in headers:
      let lowerName = name.toLowerAscii
      if lowerName == "connection" or lowerName == "host":
        continue
      if lowerName == "content-length":
        hasContentLength = true
      if lowerName == "user-agent":
        hasUserAgent = true
      headerLines.add(name & ": " & value)
    if not hasContentLength:
      headerLines.add("Content-Length: " & $body.len)
    if not hasUserAgent:
      headerLines.add("User-Agent: praxo-core-nim")
    let requestText = headerLines.join("\r\n") & "\r\n\r\n" & body

    var connection = newHttpConnection()
    try:
      connection = connectHttp(target.host, target.port,
        target.scheme == "https", target.isIpv6, deadline, caFile)
      connection.sendAll(requestText)
      let head = readResponseHead(connection, deadline, headerLimit,
                                  informationalLimit)
      let successOnLine: proc(line: string) =
        if head.status >= 200 and head.status < 300: onLine else: nil
      let payload = readBody(connection, deadline, verb, head.status,
        head.headers, limit, trailerLimit, trailerCountLimit, successOnLine)
      return HttpResponse(status: head.status, body: payload)
    finally:
      closeHttp(connection)
  except PraxoError:
    raise
  except CatchableError as error:
    fail(code, baseMessage, error.msg)
