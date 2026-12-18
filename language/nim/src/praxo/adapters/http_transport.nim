import std/[nativesockets, os, strutils]

import ./http_socket
export http_socket

when defined(ssl):
  import ./http_tls_client

type
  HttpConnection* = object
    fd: SocketHandle
    deadline: Deadline
    buffer: string
    position: int
    when defined(ssl):
      sslHandle: pointer
      sslContext: pointer

proc newHttpConnection*(): HttpConnection =
  HttpConnection(fd: osInvalidSocket)

proc isOpen*(connection: HttpConnection): bool =
  connection.fd != osInvalidSocket

proc closeHttp*(connection: var HttpConnection) =
  when defined(ssl):
    if connection.sslHandle != nil:
      freeTlsClientSession(connection.sslHandle)
      connection.sslHandle = nil
  if connection.fd != osInvalidSocket:
    close(connection.fd)
    connection.fd = osInvalidSocket
  when defined(ssl):
    if connection.sslContext != nil:
      freeTlsClientContext(connection.sslContext)
      connection.sslContext = nil

proc connectHttp*(host: string, port: int, useTls: bool, isIpv6: bool,
                  deadline: Deadline, caFile: string = ""): HttpConnection =
  checkDeadline(deadline)
  when not defined(ssl):
    if useTls:
      raise newException(IOError, "http: HTTPS requires SSL support")
  result.fd = osInvalidSocket
  result.deadline = deadline
  result.fd = connectHost(host, port, isIpv6, deadline)
  try:
    if useTls:
      when defined(ssl):
        checkDeadline(deadline)
        let context = createTlsClientContext(caFile)
        result.sslContext = context
        result.sslHandle = connectTlsClient(context, result.fd, host, deadline)
  except CatchableError:
    closeHttp(result)
    raise

proc sendAll*(connection: var HttpConnection, data: string) =
  when defined(ssl):
    if connection.sslHandle != nil:
      tlsClientSendAll(connection.sslHandle, connection.fd,
                       connection.deadline, data)
      return
  var offset = 0
  while offset < data.len:
    checkDeadline(connection.deadline)
    let sent = rawSend(connection.fd,
      cast[pointer](unsafeAddr data[offset]), data.len - offset)
    if sent > 0:
      offset += sent
    elif sent == 0:
      raise newException(IOError, "http: connection closed while sending")
    else:
      let error = osLastError()
      if isWouldBlockError(error):
        waitFd(connection.fd, connection.deadline, true)
      else:
        raiseOSError(error)

proc recvSome(connection: var HttpConnection, maxBytes: int): string =
  if maxBytes <= 0:
    return ""
  var buffer = newString(maxBytes)
  when defined(ssl):
    if connection.sslHandle != nil:
      let received = tlsClientRecvSome(connection.sslHandle, connection.fd,
        connection.deadline, cast[pointer](addr buffer[0]), maxBytes)
      if received <= 0:
        return ""
      buffer.setLen(received)
      return buffer
  while true:
    checkDeadline(connection.deadline)
    waitFd(connection.fd, connection.deadline, false)
    let received = rawRecv(connection.fd,
      cast[pointer](addr buffer[0]), maxBytes)
    if received > 0:
      buffer.setLen(received)
      return buffer
    if received == 0:
      return ""
    let error = osLastError()
    if isWouldBlockError(error):
      continue
    raiseOSError(error)

proc fillBuffer(connection: var HttpConnection): bool =
  if connection.position < connection.buffer.len:
    return true
  connection.buffer.setLen(0)
  connection.position = 0
  let chunk = recvSome(connection, 8192)
  if chunk.len == 0:
    return false
  connection.buffer.add(chunk)
  result = true

proc httpReadLine*(connection: var HttpConnection, maxBytes: int): string =
  result = ""
  while true:
    checkDeadline(connection.deadline)
    if not fillBuffer(connection):
      raise newException(IOError, "http: connection closed")
    let newline = connection.buffer.find('\n', connection.position)
    if newline >= 0:
      let segmentLen = newline - connection.position
      if result.len + segmentLen + 1 > maxBytes:
        raise newException(IOError, "http: protocol line too long")
      if segmentLen > 0:
        result.add(connection.buffer[connection.position ..< newline])
      connection.position = newline + 1
      if result.len > 0 and result[^1] == '\r':
        result.setLen(result.len - 1)
      return
    let segmentLen = connection.buffer.len - connection.position
    if result.len + segmentLen > maxBytes:
      raise newException(IOError, "http: protocol line too long")
    if segmentLen > 0:
      result.add(connection.buffer[connection.position .. ^1])
    connection.position = connection.buffer.len

proc httpReadExact*(connection: var HttpConnection, size: int): string =
  if size < 0:
    raise newException(ValueError, "http: invalid read size")
  result = newStringOfCap(size)
  while result.len < size:
    checkDeadline(connection.deadline)
    if not fillBuffer(connection):
      raise newException(IOError,
        "http: connection closed before complete body")
    let available = connection.buffer.len - connection.position
    let take = min(available, size - result.len)
    result.add(connection.buffer[connection.position ..
      connection.position + take - 1])
    connection.position += take

proc httpReadChunk*(connection: var HttpConnection,
                    maxBytes: int): string =
  if maxBytes <= 0:
    raise newException(ValueError, "http: invalid read size")
  checkDeadline(connection.deadline)
  if connection.position < connection.buffer.len:
    let available = connection.buffer.len - connection.position
    let take = min(available, maxBytes)
    result = connection.buffer[connection.position ..
      connection.position + take - 1]
    connection.position += take
    return
  result = recvSome(connection, maxBytes)
