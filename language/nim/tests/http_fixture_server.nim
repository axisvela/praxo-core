import std/[nativesockets, os, strutils]

when defined(ssl):
  import ./http_tls_server

type
  FixtureConn = object
    fd: SocketHandle
    when defined(ssl):
      useTls: bool
      tls: TlsServerConn

proc rawSend(fd: SocketHandle, data: pointer, size: int): int =
  when defined(windows) or defined(macosx):
    result = int(send(fd, data, cint(size), 0'i32))
  else:
    result = int(send(fd, data, size, int32(MSG_NOSIGNAL)))

proc rawRecv(fd: SocketHandle, data: pointer, size: int): int =
  result = int(recv(fd, data, cint(size), 0'i32))

proc sendPlain(fd: SocketHandle, data: string) =
  var offset = 0
  while offset < data.len:
    let sent = rawSend(fd, cast[pointer](unsafeAddr data[offset]),
                       data.len - offset)
    if sent <= 0:
      raise newException(IOError, "fixture send failed")
    offset += sent

proc recvPlain(fd: SocketHandle, maxBytes, timeoutMs: int): string =
  var fds = @[fd]
  while true:
    let ready = selectRead(fds, timeoutMs)
    if ready > 0 and fds.len > 0:
      break
    if ready == 0:
      return ""
    let error = osLastError()
    when not defined(windows):
      if error.int32 == EINTR.int32:
        fds = @[fd]
        continue
    raiseOSError(error)
  var buffer = newString(maxBytes)
  let received = rawRecv(fd, cast[pointer](addr buffer[0]), maxBytes)
  if received <= 0:
    return ""
  buffer.setLen(received)
  result = buffer

proc recvConn(conn: var FixtureConn, maxBytes, timeoutMs: int): string =
  when defined(ssl):
    if conn.useTls:
      return tlsServerRead(conn.tls, maxBytes)
  discard timeoutMs
  result = recvPlain(conn.fd, maxBytes, timeoutMs)

proc sendResponse(conn: FixtureConn, text: string) =
  when defined(ssl):
    if conn.useTls:
      tlsServerSendAll(conn.tls, text)
      return
  sendPlain(conn.fd, text)

proc readRequest(conn: var FixtureConn): string =
  var data = ""
  var headerEnd = -1
  while headerEnd < 0:
    let chunk = recvConn(conn, 4096, 3000)
    if chunk.len == 0:
      return data
    data.add(chunk)
    if data.len > 65536:
      raise newException(IOError, "fixture request too large")
    headerEnd = data.find("\r\n\r\n")
  let headerText = data[0 ..< headerEnd]
  var contentLength = 0
  for line in headerText.split("\r\n"):
    let colon = line.find(':')
    if colon > 0 and
        line[0 ..< colon].strip().toLowerAscii() == "content-length":
      try:
        contentLength = parseInt(line[colon + 1 .. ^1].strip())
      except ValueError:
        contentLength = 0
  let bodyStart = headerEnd + 4
  while data.len < bodyStart + contentLength:
    let chunk = recvConn(conn, 4096, 3000)
    if chunk.len == 0:
      break
    data.add(chunk)
  result = data

proc acceptClient(listenFd: SocketHandle, timeoutMs: int): SocketHandle =
  while true:
    var fds = @[listenFd]
    let ready = selectRead(fds, timeoutMs)
    if ready > 0 and fds.len > 0:
      break
    if ready == 0:
      raise newException(IOError, "fixture accept timed out")
    let error = osLastError()
    when not defined(windows):
      if error.int32 == EINTR.int32:
        continue
    raiseOSError(error)
  let accepted = accept(listenFd, nil, nil)
  if accepted == osInvalidSocket:
    raiseOSError(osLastError())
  result = accepted

proc runHttpFixtureServer*(scenario, family, readyFile,
                           fixtureDir: string): int =
  let domain = if family == "ipv6": AF_INET6 else: AF_INET
  let bindHost = if family == "ipv6": "::1" else: "127.0.0.1"
  let addresses = getAddrInfo(bindHost, Port(0), domain, SOCK_STREAM,
                              IPPROTO_TCP)
  defer: freeAddrInfo(addresses)
  let listenFd = createNativeSocket(domain, SOCK_STREAM, IPPROTO_TCP)
  if listenFd == osInvalidSocket:
    raiseOSError(osLastError())
  try:
    setSockOptInt(listenFd, SOL_SOCKET, SO_REUSEADDR, 1)
    if bindAddr(listenFd, addresses.ai_addr,
                addresses.ai_addrlen.SockLen) < 0:
      raiseOSError(osLastError())
    if listen(listenFd, 4) < 0:
      raiseOSError(osLastError())
    let local = getLocalAddr(listenFd, domain)
    writeFile(readyFile, $local[1])
    let clientFd = acceptClient(listenFd, 5000)
    var conn = FixtureConn(fd: clientFd)
    try:
      if scenario == "ssl-good" or scenario == "ssl-bad":
        when defined(ssl):
          let certName = if scenario == "ssl-good": "server.pem" else: "bad.pem"
          let keyName = if scenario == "ssl-good": "server.key" else: "bad.key"
          try:
            conn.tls = tlsServerAccept(clientFd,
              fixtureDir / certName, fixtureDir / keyName)
            conn.useTls = true
          except CatchableError:
            return 0
        else:
          return 0
      var request = ""
      try:
        request = readRequest(conn)
      except CatchableError:
        when defined(ssl):
          if conn.useTls:
            return 0
        raise
      when defined(ssl):
        if conn.useTls and request.len == 0:
          return 0
      discard request
      try:
        case scenario
        of "fixed", "ssl-good", "ssl-bad":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nalpha")
        of "chunked":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            "5\r\nalpha\r\n6\r\n bravo\r\n0\r\n\r\n")
        of "sse-lines":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            "b\r\ndata: one\n\n\r\n6\r\ndata: \r\n5\r\ntwo\n\n\r\n0\r\n\r\n")
        of "sse-openai":
          let body = "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n" &
            "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n" &
            "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n" &
            "data: [DONE]\n\n"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            toHex(body.len) & "\r\n" & body & "\r\n0\r\n\r\n")
        of "sse-anthropic":
          let body =
            "data: {\"type\":\"message_start\",\"message\":{\"usage\":{\"input_tokens\":2}}}\n\n" &
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"he\"}}\n\n" &
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"llo\"}}\n\n" &
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":2}}\n\n" &
            "data: {\"type\":\"message_stop\"}\n\n"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            toHex(body.len) & "\r\n" & body & "\r\n0\r\n\r\n")
        of "sse-gemini":
          let body =
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n" &
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"}]}}]}\n\n" &
            "data: {\"candidates\":[{\"content\":{\"parts\":[]},\"finishReason\":\"STOP\"}]}\n\n"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            toHex(body.len) & "\r\n" & body & "\r\n0\r\n\r\n")
        of "json-openai":
          let body = "{\"choices\":[{\"message\":{\"role\":\"assistant\"," &
            "\"content\":\"hello\"},\"finish_reason\":\"stop\"}]," &
            "\"usage\":{\"prompt_tokens\":2,\"completion_tokens\":3}}"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nContent-Length: " &
            $body.len & "\r\n\r\n" & body)
        of "json-anthropic":
          let body = "{\"content\":[{\"type\":\"text\",\"text\":\"hello\"}]," &
            "\"stop_reason\":\"end_turn\"," &
            "\"usage\":{\"input_tokens\":2,\"output_tokens\":3}}"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nContent-Length: " &
            $body.len & "\r\n\r\n" & body)
        of "json-gemini":
          let body = "{\"candidates\":[{\"content\":{\"parts\":[" &
            "{\"text\":\"hello\"}]},\"finishReason\":\"STOP\"}]," &
            "\"usageMetadata\":{\"promptTokenCount\":2," &
            "\"candidatesTokenCount\":3}}"
          sendResponse(conn, "HTTP/1.1 200 OK\r\nContent-Length: " &
            $body.len & "\r\n\r\n" & body)
        of "accepted":
          sendResponse(conn,
            "HTTP/1.1 201 Created\r\nContent-Length: 2\r\n\r\n{}")
        of "close":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nclose body")
        of "truncated":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nshort")
        of "truncated-chunk":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab")
        of "redirect":
          sendResponse(conn,
            "HTTP/1.1 302 Found\r\nLocation: /target\r\n" &
            "Content-Length: 0\r\n\r\n")
        of "informational":
          sendResponse(conn,
            "HTTP/1.1 100 Continue\r\n\r\n" &
            "HTTP/1.1 103 Early Hints\r\nLink: </x>\r\n\r\n" &
            "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
        of "informational-many":
          var response = ""
          for _ in 0 ..< 5:
            response.add("HTTP/1.1 100 Continue\r\n\r\n")
          response.add("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
          try:
            sendResponse(conn, response)
          except CatchableError:
            discard
        of "upgrade":
          sendResponse(conn,
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n" &
            "Connection: Upgrade\r\n\r\n")
        of "stall":
          sleep(1500)
        of "trickle":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n")
          for _ in 0 ..< 10:
            sleep(80)
            try:
              sendResponse(conn, "x")
            except CatchableError:
              break
        of "trailers-five":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            "2\r\ntr\r\n0\r\n" &
            "X1: a\r\nX2: b\r\nX3: c\r\nX4: d\r\nX5: e\r\n\r\n")
        of "trailers-truncated":
          sendResponse(conn,
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" &
            "0\r\nX-A: 1\r\n")
        else:
          raise newException(IOError,
            "unknown fixture scenario: " & scenario)
      except CatchableError:
        when defined(ssl):
          if conn.useTls:
            return 0
        raise
    finally:
      when defined(ssl):
        if conn.useTls:
          closeTlsServerConn(conn.tls)
      close(clientFd)
    if scenario == "redirect":
      var fds = @[listenFd]
      let ready = selectRead(fds, 300)
      if ready > 0 and fds.len > 0:
        let second = accept(listenFd)
        if second[0] != osInvalidSocket:
          close(second[0])
        return 2
    result = 0
  finally:
    close(listenFd)
