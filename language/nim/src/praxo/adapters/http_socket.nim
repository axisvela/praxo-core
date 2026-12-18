import std/[monotimes, nativesockets, options, os, times]

type
  HttpTimeoutError* = object of CatchableError

  Deadline* = object
    started: MonoTime
    timeoutMs: int
    enabled: bool

proc newDeadline*(timeoutMs: int): Deadline =
  result.started = getMonoTime()
  result.timeoutMs = timeoutMs
  result.enabled = timeoutMs > 0

proc checkDeadline*(deadline: Deadline) =
  if not deadline.enabled:
    return
  let elapsed = (getMonoTime() - deadline.started).inNanoseconds
  let total = int64(deadline.timeoutMs) * 1_000_000
  if elapsed >= total:
    raise newException(HttpTimeoutError, "http: request timed out")

proc remainingMs(deadline: Deadline): int =
  if not deadline.enabled:
    return -1
  let elapsed = (getMonoTime() - deadline.started).inNanoseconds
  let total = int64(deadline.timeoutMs) * 1_000_000
  let remaining = total - elapsed
  if remaining <= 0:
    raise newException(HttpTimeoutError, "http: request timed out")
  result = int((remaining + 999_999) div 1_000_000)
  if result < 1:
    result = 1

proc isWouldBlock(error: OSErrorCode): bool =
  when defined(windows):
    result = error.int32 == WSAEWOULDBLOCK.int32 or
      error.int32 == WSAEINPROGRESS.int32 or
      error.int32 == WSAEINTR.int32
  else:
    result = error.int32 == EAGAIN.int32 or
      error.int32 == EWOULDBLOCK.int32 or
      error.int32 == EINTR.int32

proc isConnectPending(error: OSErrorCode): bool =
  when defined(windows):
    result = error.int32 == WSAEWOULDBLOCK.int32 or
      error.int32 == WSAEINPROGRESS.int32 or
      error.int32 == WSAEINTR.int32
  else:
    result = error.int32 == EINPROGRESS.int32 or
      error.int32 == EWOULDBLOCK.int32 or
      error.int32 == EAGAIN.int32

proc isIpv4Text(value: string): bool =
  if value.len == 0:
    return false
  var parts = 0
  var digits = 0
  var number = 0
  for ch in value:
    if ch == '.':
      if digits == 0 or number > 255:
        return false
      inc parts
      digits = 0
      number = 0
    elif ch in {'0'..'9'}:
      inc digits
      number = number * 10 + (ord(ch) - ord('0'))
      if digits > 3 or number > 255:
        return false
    else:
      return false
  if digits == 0 or number > 255:
    return false
  inc parts
  result = parts == 4

proc isIpv6Text(value: string): bool =
  if ':' notin value:
    return false
  for ch in value:
    if ch notin {'0'..'9', 'a'..'f', 'A'..'F', ':', '.'}:
      return false
  result = true

proc isIpAddressText*(value: string): bool =
  result = isIpv4Text(value) or isIpv6Text(value)

proc waitFd*(fd: SocketHandle, deadline: Deadline, writing: bool) =
  while true:
    let remaining = remainingMs(deadline)
    var fds = @[fd]
    let ready =
      if writing:
        selectWrite(fds, remaining)
      else:
        selectRead(fds, remaining)
    if ready > 0 and fds.len > 0:
      return
    if ready == 0:
      raise newException(HttpTimeoutError, "http: request timed out")
    let error = osLastError()
    when not defined(windows):
      if error.int32 == EINTR.int32:
        continue
    raiseOSError(error)

proc connectOne(domain: Domain, address: ptr SockAddr, addressLen: SockLen,
                deadline: Deadline): SocketHandle =
  checkDeadline(deadline)
  let fd = createNativeSocket(domain, SOCK_STREAM, IPPROTO_TCP)
  if fd == osInvalidSocket:
    raiseOSError(osLastError())
  var keep = false
  try:
    setBlocking(fd, false)
    let rc = connect(fd, address, addressLen)
    if rc != 0:
      let error = osLastError()
      if not isConnectPending(error):
        raiseOSError(error, "http: connection failed")
      waitFd(fd, deadline, true)
      let socketError = getSockOptInt(fd, SOL_SOCKET, SO_ERROR)
      if socketError != 0:
        raiseOSError(OSErrorCode(socketError), "http: connection failed")
    result = fd
    keep = true
  finally:
    if not keep:
      close(fd)

proc connectHost*(host: string, port: int, requireIpv6: bool,
                  deadline: Deadline): SocketHandle =
  checkDeadline(deadline)
  let addresses = getAddrInfo(host, Port(port), AF_UNSPEC, SOCK_STREAM,
                              IPPROTO_TCP)
  defer: freeAddrInfo(addresses)
  checkDeadline(deadline)
  var lastError = 0.OSErrorCode
  var tried = false
  var current = addresses
  while current != nil:
    checkDeadline(deadline)
    let domainOption = toKnownDomain(current.ai_family)
    if domainOption.isSome:
      let domain = domainOption.get()
      if (domain == AF_INET or domain == AF_INET6) and
          not (requireIpv6 and domain != AF_INET6):
        tried = true
        try:
          return connectOne(domain, current.ai_addr,
                            current.ai_addrlen.SockLen, deadline)
        except HttpTimeoutError:
          raise
        except OSError as error:
          lastError = OSErrorCode(error.errorCode)
    current = current.ai_next
  if not tried:
    raise newException(IOError, "http: no usable resolved address")
  if lastError != 0.OSErrorCode:
    raiseOSError(lastError, "http: connection failed")
  raise newException(IOError, "http: connection failed")

proc rawSend*(fd: SocketHandle, data: pointer, size: int): int =
  when defined(windows) or defined(macosx):
    result = int(send(fd, data, cint(size), 0'i32))
  else:
    result = int(send(fd, data, size, int32(MSG_NOSIGNAL)))

proc rawRecv*(fd: SocketHandle, data: pointer, size: int): int =
  result = int(recv(fd, data, cint(size), 0'i32))

proc isWouldBlockError*(error: OSErrorCode): bool =
  result = isWouldBlock(error)
