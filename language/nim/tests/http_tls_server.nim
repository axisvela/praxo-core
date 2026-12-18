when defined(ssl):
  import std/[dynlib, nativesockets]

  type
    TlsServerConn* = object
      ctx: pointer
      ssl: pointer

    TlsMethodProc = proc(): pointer {.cdecl.}
    CtxNewProc = proc(tlsMethod: pointer): pointer {.cdecl.}
    CtxFreeProc = proc(ctx: pointer) {.cdecl.}
    CtxUseCertProc = proc(ctx: pointer, filename: cstring): cint {.cdecl.}
    CtxUseKeyProc = proc(ctx: pointer, filename: cstring,
                         fileType: cint): cint {.cdecl.}
    CtxCheckKeyProc = proc(ctx: pointer): cint {.cdecl.}
    SslNewProc = proc(ctx: pointer): pointer {.cdecl.}
    SslFreeProc = proc(ssl: pointer) {.cdecl.}
    SslSetFdProc = proc(ssl: pointer, fd: SocketHandle): cint {.cdecl.}
    SslAcceptProc = proc(ssl: pointer): cint {.cdecl.}
    SslReadProc = proc(ssl: pointer, buf: pointer, num: cint): cint {.cdecl.}
    SslWriteProc = proc(ssl: pointer, buf: pointer,
                        num: cint): cint {.cdecl.}

  type
    TlsServerApi = object
      tlsMethod: TlsMethodProc
      ctxNew: CtxNewProc
      ctxFree: CtxFreeProc
      ctxUseCert: CtxUseCertProc
      ctxUseKey: CtxUseKeyProc
      ctxCheckKey: CtxCheckKeyProc
      sslNew: SslNewProc
      sslFree: SslFreeProc
      sslSetFd: SslSetFdProc
      sslAccept: SslAcceptProc
      sslRead: SslReadProc
      sslWrite: SslWriteProc

  var
    api: TlsServerApi
    apiLoaded = false
    sslLibrary: LibHandle
    cryptoLibrary: LibHandle

  const
    sslFileTypePem = 1

  when defined(windows):
    const
      sslLibraryNames = [
        "libssl-3-x64.dll", "libssl-3.dll", "libssl-1_1-x64.dll",
        "libssl-1_1.dll", "ssleay64.dll", "ssleay32.dll",
        "libssl64.dll", "libssl32.dll"
      ]
      cryptoLibraryNames = [
        "libcrypto-3-x64.dll", "libcrypto-3.dll",
        "libcrypto-1_1-x64.dll", "libcrypto-1_1.dll",
        "libeay64.dll", "libeay32.dll"
      ]
  elif defined(macosx):
    const
      sslLibraryNames = [
        "libssl.3.dylib", "libssl.1.1.dylib", "libssl.48.dylib",
        "libssl.46.dylib", "libssl.44.dylib", "libssl.dylib"
      ]
      cryptoLibraryNames = [
        "libcrypto.3.dylib", "libcrypto.1.1.dylib", "libcrypto.48.dylib",
        "libcrypto.46.dylib", "libcrypto.44.dylib", "libcrypto.dylib"
      ]
  else:
    const
      sslLibraryNames = [
        "libssl.so.3", "libssl.so.1.1", "libssl.so.1.0.0",
        "libssl.so.48", "libssl.so.46", "libssl.so.44",
        "libssl.so.43", "libssl.so.41", "libssl.so.39",
        "libssl.so.38", "libssl.so.10", "libssl.so"
      ]
      cryptoLibraryNames = [
        "libcrypto.so.3", "libcrypto.so.1.1", "libcrypto.so.1.0.0",
        "libcrypto.so.48", "libcrypto.so.46", "libcrypto.so.44",
        "libcrypto.so.43", "libcrypto.so.41", "libcrypto.so.39",
        "libcrypto.so.38", "libcrypto.so.10", "libcrypto.so"
      ]

  proc requireSymbol(library: LibHandle, names: openArray[string],
                     label: string): pointer =
    for name in names:
      result = symAddr(library, name.cstring)
      if result != nil:
        return
    if result == nil:
      let currentLibrary = loadLib()
      if not currentLibrary.isNil:
        for name in names:
          result = symAddr(currentLibrary, name.cstring)
          if result != nil:
            return
    raise newException(IOError, "fixture TLS symbol unavailable: " & label)

  proc loadApi() =
    if apiLoaded:
      return
    for sslName in sslLibraryNames:
      let candidateSsl = loadLib(sslName)
      if candidateSsl.isNil:
        continue
      var candidateCrypto: LibHandle
      for cryptoName in cryptoLibraryNames:
        candidateCrypto = loadLib(cryptoName)
        if not candidateCrypto.isNil:
          break
      if not candidateCrypto.isNil:
        sslLibrary = candidateSsl
        cryptoLibrary = candidateCrypto
        break
      unloadLib(candidateSsl)
    if sslLibrary.isNil or cryptoLibrary.isNil:
      raise newException(IOError, "fixture TLS library unavailable")
    api.tlsMethod = cast[TlsMethodProc](
      requireSymbol(sslLibrary, ["TLS_method", "SSLv23_method"], "TLS_method"))
    api.ctxNew = cast[CtxNewProc](
      requireSymbol(sslLibrary, ["SSL_CTX_new"], "SSL_CTX_new"))
    api.ctxFree = cast[CtxFreeProc](
      requireSymbol(sslLibrary, ["SSL_CTX_free"], "SSL_CTX_free"))
    api.ctxUseCert = cast[CtxUseCertProc](
      requireSymbol(sslLibrary, ["SSL_CTX_use_certificate_chain_file"],
                    "SSL_CTX_use_certificate_chain_file"))
    api.ctxUseKey = cast[CtxUseKeyProc](
      requireSymbol(sslLibrary, ["SSL_CTX_use_PrivateKey_file"],
                    "SSL_CTX_use_PrivateKey_file"))
    api.ctxCheckKey = cast[CtxCheckKeyProc](
      requireSymbol(sslLibrary, ["SSL_CTX_check_private_key"],
                    "SSL_CTX_check_private_key"))
    api.sslNew = cast[SslNewProc](
      requireSymbol(sslLibrary, ["SSL_new"], "SSL_new"))
    api.sslFree = cast[SslFreeProc](
      requireSymbol(sslLibrary, ["SSL_free"], "SSL_free"))
    api.sslSetFd = cast[SslSetFdProc](
      requireSymbol(sslLibrary, ["SSL_set_fd"], "SSL_set_fd"))
    api.sslAccept = cast[SslAcceptProc](
      requireSymbol(sslLibrary, ["SSL_accept"], "SSL_accept"))
    api.sslRead = cast[SslReadProc](
      requireSymbol(sslLibrary, ["SSL_read"], "SSL_read"))
    api.sslWrite = cast[SslWriteProc](
      requireSymbol(sslLibrary, ["SSL_write"], "SSL_write"))
    apiLoaded = true

  proc tlsServerAccept*(clientFd: SocketHandle, certFile, keyFile: string):
      TlsServerConn =
    loadApi()
    let tlsMethod = api.tlsMethod()
    if tlsMethod.isNil:
      raise newException(IOError, "fixture TLS method unavailable")
    let ctx = api.ctxNew(tlsMethod)
    if ctx.isNil:
      raise newException(IOError, "fixture TLS context unavailable")
    var ssl: pointer
    try:
      if api.ctxUseCert(ctx, certFile.cstring) != 1:
        raise newException(IOError, "fixture TLS certificate load failed")
      if api.ctxUseKey(ctx, keyFile.cstring, cint(sslFileTypePem)) != 1:
        raise newException(IOError, "fixture TLS key load failed")
      if api.ctxCheckKey(ctx) != 1:
        raise newException(IOError, "fixture TLS key check failed")
      ssl = api.sslNew(ctx)
      if ssl.isNil:
        raise newException(IOError, "fixture TLS session unavailable")
      if api.sslSetFd(ssl, clientFd) != 1:
        raise newException(IOError, "fixture TLS socket attach failed")
      if api.sslAccept(ssl) != 1:
        raise newException(IOError, "fixture TLS handshake failed")
      result = TlsServerConn(ctx: ctx, ssl: ssl)
    except CatchableError:
      if not ssl.isNil:
        api.sslFree(ssl)
      api.ctxFree(ctx)
      raise

  proc tlsServerRead*(connection: TlsServerConn, maxBytes: int): string =
    if maxBytes <= 0:
      return ""
    var buffer = newString(maxBytes)
    let received = api.sslRead(connection.ssl,
      cast[pointer](addr buffer[0]), cint(maxBytes))
    if received <= 0:
      return ""
    buffer.setLen(received)
    result = buffer

  proc tlsServerSendAll*(connection: TlsServerConn, data: string) =
    var offset = 0
    while offset < data.len:
      let sent = api.sslWrite(connection.ssl,
        cast[pointer](unsafeAddr data[offset]), cint(data.len - offset))
      if sent <= 0:
        raise newException(IOError, "fixture TLS send failed")
      offset += sent

  proc closeTlsServerConn*(connection: var TlsServerConn) =
    if not connection.ssl.isNil:
      api.sslFree(connection.ssl)
      connection.ssl = nil
    if not connection.ctx.isNil:
      api.ctxFree(connection.ctx)
      connection.ctx = nil
