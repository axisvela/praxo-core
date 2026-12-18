import std/[nativesockets, os, ssl_certs]

import ./http_socket
import ./http_tls_api

proc loadTrustStore(ctx: pointer, caFile: string) =
  if caFile.len > 0:
    if tlsApi.ctxLoadVerify(ctx, caFile.cstring, nil) != 1:
      raise newException(IOError, "http: failed to load CA certificates")
    return
  var found = false
  for path in scanSSLCertificates(useEnvVars = true):
    if path.extractFilename.len == 0:
      if tlsApi.ctxLoadVerify(ctx, nil, path.cstring) == 1:
        found = true
        break
    else:
      if tlsApi.ctxLoadVerify(ctx, path.cstring, nil) == 1:
        found = true
        break
  if not found:
    raise newException(IOError, "http: no SSL/TLS CA certificates found")

proc createTlsClientContext*(caFile: string): pointer =
  loadTlsApi()
  let tlsMethod = tlsApi.tlsMethod()
  if tlsMethod == nil:
    raise newException(IOError, "http: failed to create TLS context")
  let ctx = tlsApi.ctxNew(tlsMethod)
  if ctx == nil:
    raise newException(IOError, "http: failed to create TLS context")
  try:
    tlsApi.ctxSetVerify(ctx, cint(sslVerifyPeer), nil)
    if tlsApi.ctxSetCipherList(ctx, "DEFAULT:!aNULL:!eNULL") != 1:
      raise newException(IOError, "http: failed to configure TLS ciphers")
    loadTrustStore(ctx, caFile)
    result = ctx
  except CatchableError:
    tlsApi.ctxFree(ctx)
    raise

proc freeTlsClientContext*(ctx: pointer) =
  if ctx != nil and tlsApiLoaded:
    tlsApi.ctxFree(ctx)

proc verifyPeerIdentity(handle: pointer, host: string) =
  if tlsApi.sslGetVerifyResult(handle) != clong(x509VOk):
    raise newException(IOError,
      "http: TLS certificate chain verification failed")
  let certificate = tlsApi.sslGetPeerCert(handle)
  if certificate == nil:
    raise newException(IOError, "http: TLS peer certificate missing")
  try:
    if isIpAddressText(host):
      if tlsApi.x509CheckIpAsc(certificate, host.cstring, 0'u32) != 1:
        raise newException(IOError,
          "http: TLS certificate IP identity mismatch")
    else:
      if tlsApi.x509CheckHost(certificate, host.cstring, host.len.cint,
                              x509CheckNeverCheckSubject, nil) != 1:
        raise newException(IOError,
          "http: TLS certificate hostname mismatch")
  finally:
    tlsApi.x509Free(certificate)

proc connectTlsClient*(ctx: pointer, fd: SocketHandle, host: string,
                       deadline: Deadline): pointer =
  loadTlsApi()
  let handle = tlsApi.sslNew(ctx)
  if handle == nil:
    raise newException(IOError, "http: failed to create TLS session")
  var keep = false
  try:
    if tlsApi.sslSetFd(handle, fd) != 1:
      raise newException(IOError, "http: failed to attach TLS socket")
    if not isIpAddressText(host):
      discard tlsApi.sslCtrl(handle, cint(sslCtrlSetTlsextHostname),
        clong(tlsextNametypeHostName), cast[pointer](host.cstring))
    while true:
      checkDeadline(deadline)
      let ret = tlsApi.sslConnect(handle)
      if ret == 1:
        break
      let code = tlsApi.sslGetError(handle, ret)
      case code
      of sslErrorWantRead:
        waitFd(fd, deadline, false)
      of sslErrorWantWrite:
        waitFd(fd, deadline, true)
      of sslErrorZeroReturn:
        raise newException(IOError, "http: TLS handshake closed")
      of sslErrorSyscall:
        let error = osLastError()
        if error != 0.OSErrorCode:
          raiseOSError(error)
        raise newException(IOError, "http: TLS handshake failed")
      else:
        raise newException(IOError, "http: TLS handshake failed")
    checkDeadline(deadline)
    verifyPeerIdentity(handle, host)
    result = handle
    keep = true
  finally:
    if not keep and handle != nil:
      tlsApi.sslFree(handle)

proc freeTlsClientSession*(handle: pointer) =
  if handle != nil and tlsApiLoaded:
    tlsApi.sslFree(handle)

proc tlsClientSendAll*(handle: pointer, fd: SocketHandle,
                       deadline: Deadline, data: string) =
  var offset = 0
  while offset < data.len:
    checkDeadline(deadline)
    let sent = tlsApi.sslWrite(handle,
      cast[pointer](unsafeAddr data[offset]), cint(data.len - offset))
    if sent > 0:
      offset += sent
      continue
    let code = tlsApi.sslGetError(handle, sent)
    case code
    of sslErrorWantRead:
      waitFd(fd, deadline, false)
    of sslErrorWantWrite:
      waitFd(fd, deadline, true)
    of sslErrorZeroReturn:
      raise newException(IOError, "http: TLS connection closed")
    of sslErrorSyscall:
      let error = osLastError()
      if isWouldBlockError(error):
        waitFd(fd, deadline, true)
      elif error != 0.OSErrorCode:
        raiseOSError(error)
      else:
        raise newException(IOError, "http: TLS write failed")
    else:
      raise newException(IOError, "http: TLS write failed")

proc tlsClientRecvSome*(handle: pointer, fd: SocketHandle, deadline: Deadline,
                        buffer: pointer, maxBytes: int): int =
  if maxBytes <= 0:
    return 0
  while true:
    checkDeadline(deadline)
    if tlsApi.sslPending(handle) <= 0:
      waitFd(fd, deadline, false)
    let received = tlsApi.sslRead(handle, buffer, cint(maxBytes))
    if received > 0:
      return int(received)
    let code = tlsApi.sslGetError(handle, received)
    case code
    of sslErrorWantRead:
      waitFd(fd, deadline, false)
    of sslErrorWantWrite:
      waitFd(fd, deadline, true)
    of sslErrorZeroReturn:
      return 0
    of sslErrorSyscall:
      if received == 0:
        return 0
      let error = osLastError()
      if isWouldBlockError(error):
        if tlsApi.sslPending(handle) <= 0:
          waitFd(fd, deadline, false)
      elif error != 0.OSErrorCode:
        raiseOSError(error)
      else:
        raise newException(IOError, "http: TLS read failed")
    else:
      raise newException(IOError, "http: TLS read failed")
