import std/[net, strutils, tables, uri]

import ../errors

const
  httpResponseLimit* = 16 * 1024 * 1024
  httpStreamLimit* = 64 * 1024 * 1024
  httpErrorDetailLimit* = 512
  httpHeaderLimit* = 64 * 1024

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

proc readLine(sock: Socket, timeoutMs, maxBytes: int): string =
  result = ""
  while true:
    let ch = sock.recv(1, timeoutMs)
    if ch.len == 0:
      raise newException(IOError, "http: connection closed")
    result.add(ch)
    if result.len > maxBytes:
      raise newException(IOError, "http: protocol line too long")
    if ch == "\n":
      if result.len >= 2 and result[^2] == '\r':
        result.setLen(result.len - 2)
      else:
        result.setLen(result.len - 1)
      return

proc readExact(sock: Socket, size, timeoutMs: int): string =
  result = ""
  while result.len < size:
    let chunk = sock.recv(min(size - result.len, 8192), timeoutMs)
    if chunk.len == 0:
      raise newException(IOError, "http: connection closed before complete body")
    result.add(chunk)

proc fail(code, baseMessage, detail: string) {.noreturn.} =
  if baseMessage.len > 0:
    raisePraxo(code, baseMessage & ": " & detail)
  raisePraxo(code, detail)

proc boundedRequest*(url, verb: string,
                     headers: openArray[(string, string)],
                     body: string, limit, timeoutMs: int, code: string,
                     baseMessage: string = ""): HttpResponse =
  if limit < 1:
    raisePraxo(code, "http: invalid response size limit")
  if verb.len == 0 or hasControlOrSpace(verb):
    raisePraxo(code, "http: invalid request method")
  for ch in verb:
    if ch notin {'A'..'Z', 'a'..'z'}:
      raisePraxo(code, "http: invalid request method")
  try:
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

    var sock = newSocket()
    try:
      if target.scheme == "https":
        when defined(ssl):
          let context = newContext(verifyMode = CVerifyPeer)
          context.wrapSocket(sock)
        else:
          raise newException(IOError, "http: HTTPS requires SSL support")
      if timeoutMs > 0:
        sock.connect(target.host, Port(target.port), timeoutMs)
      else:
        sock.connect(target.host, Port(target.port))
      sock.send(requestText)

      let statusLine = readLine(sock, timeoutMs, 8192)
      let statusParts = statusLine.splitWhitespace()
      if statusParts.len < 2 or not statusParts[0].startsWith("HTTP/"):
        raise newException(IOError, "http: invalid status line")
      let status =
        try:
          parseInt(statusParts[1])
        except ValueError:
          raise newException(IOError, "http: invalid status code")

      var responseHeaders = initTable[string, string]()
      var headerBytes = 0
      while true:
        let line = readLine(sock, timeoutMs, httpHeaderLimit)
        headerBytes += line.len + 2
        if headerBytes > httpHeaderLimit:
          raise newException(IOError, "http: response headers too large")
        if line.len == 0:
          break
        let colon = line.find(':')
        if colon <= 0:
          raise newException(IOError, "http: invalid response header")
        let name = line[0 ..< colon].strip().toLowerAscii
        let value = line[colon + 1 .. ^1].strip()
        responseHeaders[name] = value

      var payload = ""
      if verb != "HEAD" and status != 204:
        let transferEncoding = responseHeaders.getOrDefault("transfer-encoding", "").toLowerAscii
        if transferEncoding.contains("chunked"):
          while true:
            let sizeLine = readLine(sock, timeoutMs, 1024).strip()
            let hexPart = sizeLine.split(';')[0].strip()
            if hexPart.len == 0:
              raise newException(IOError, "http: invalid chunk size")
            let chunkSize =
              try:
                parseHexInt(hexPart)
              except ValueError:
                raise newException(IOError, "http: invalid chunk size")
            if chunkSize < 0:
              raise newException(IOError, "http: invalid chunk size")
            if chunkSize == 0:
              while readLine(sock, timeoutMs, httpHeaderLimit).len > 0:
                discard
              break
            if payload.len + chunkSize > limit:
              raise newException(ValueError, "response body exceeds size limit")
            payload.add(readExact(sock, chunkSize, timeoutMs))
            if readExact(sock, 2, timeoutMs) != "\r\n":
              raise newException(IOError, "http: invalid chunk terminator")
        elif responseHeaders.hasKey("content-length"):
          let expected =
            try:
              parseInt(responseHeaders["content-length"])
            except ValueError:
              raise newException(IOError, "http: invalid content length")
          if expected < 0:
            raise newException(IOError, "http: invalid content length")
          if expected > limit:
            raise newException(ValueError, "response body exceeds size limit")
          payload = readExact(sock, expected, timeoutMs)
        else:
          while true:
            let chunk = sock.recv(8192, timeoutMs)
            if chunk.len == 0:
              break
            if payload.len + chunk.len > limit:
              raise newException(ValueError, "response body exceeds size limit")
            payload.add(chunk)
      return HttpResponse(status: status, body: payload)
    finally:
      try:
        sock.close()
      except CatchableError:
        discard
  except PraxoError:
    raise
  except CatchableError as error:
    fail(code, baseMessage, error.msg)
