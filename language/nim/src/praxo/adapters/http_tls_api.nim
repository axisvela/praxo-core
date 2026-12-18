import std/[dynlib, nativesockets]

const
  sslErrorWantRead* = 2
  sslErrorWantWrite* = 3
  sslErrorSyscall* = 5
  sslErrorZeroReturn* = 6
  sslVerifyPeer* = 0x00000001
  sslCtrlSetTlsextHostname* = 55
  tlsextNametypeHostName* = 0
  x509VOk* = 0
  x509CheckNeverCheckSubject* = 0x20'u32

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

type
  TlsMethodProc* = proc(): pointer {.cdecl.}
  CtxNewProc* = proc(tlsMethod: pointer): pointer {.cdecl.}
  CtxFreeProc* = proc(ctx: pointer) {.cdecl.}
  CtxSetVerifyProc* = proc(ctx: pointer, mode: cint,
                           callback: pointer) {.cdecl.}
  CtxLoadVerifyProc* = proc(ctx: pointer, caFile: cstring,
                            caPath: cstring): cint {.cdecl.}
  CtxSetCipherListProc* = proc(ctx: pointer,
                               ciphers: cstring): cint {.cdecl.}
  SslNewProc* = proc(ctx: pointer): pointer {.cdecl.}
  SslFreeProc* = proc(ssl: pointer) {.cdecl.}
  SslSetFdProc* = proc(ssl: pointer, fd: SocketHandle): cint {.cdecl.}
  SslCtrlProc* = proc(ssl: pointer, cmd: cint, larg: clong,
                      parg: pointer): clong {.cdecl.}
  SslConnectProc* = proc(ssl: pointer): cint {.cdecl.}
  SslReadProc* = proc(ssl: pointer, buf: pointer, num: cint): cint {.cdecl.}
  SslWriteProc* = proc(ssl: pointer, buf: pointer,
                       num: cint): cint {.cdecl.}
  SslGetErrorProc* = proc(ssl: pointer, ret: cint): cint {.cdecl.}
  SslGetVerifyResultProc* = proc(ssl: pointer): clong {.cdecl.}
  SslPendingProc* = proc(ssl: pointer): cint {.cdecl.}
  SslGetPeerCertProc* = proc(ssl: pointer): pointer {.cdecl.}
  X509CheckHostProc* = proc(cert: pointer, name: cstring, namelen: cint,
                            flags: cuint, peername: cstring): cint {.cdecl.}
  X509CheckIpAscProc* = proc(cert: pointer, ipasc: cstring,
                             flags: cuint): cint {.cdecl.}
  X509FreeProc* = proc(cert: pointer) {.cdecl.}

  TlsApi* = object
    tlsMethod*: TlsMethodProc
    ctxNew*: CtxNewProc
    ctxFree*: CtxFreeProc
    ctxSetVerify*: CtxSetVerifyProc
    ctxLoadVerify*: CtxLoadVerifyProc
    ctxSetCipherList*: CtxSetCipherListProc
    sslNew*: SslNewProc
    sslFree*: SslFreeProc
    sslSetFd*: SslSetFdProc
    sslCtrl*: SslCtrlProc
    sslConnect*: SslConnectProc
    sslRead*: SslReadProc
    sslWrite*: SslWriteProc
    sslGetError*: SslGetErrorProc
    sslGetVerifyResult*: SslGetVerifyResultProc
    sslPending*: SslPendingProc
    sslGetPeerCert*: SslGetPeerCertProc
    x509CheckHost*: X509CheckHostProc
    x509CheckIpAsc*: X509CheckIpAscProc
    x509Free*: X509FreeProc

var
  tlsApi*: TlsApi
  tlsApiLoaded* = false
  sslLibrary: LibHandle
  cryptoLibrary: LibHandle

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
  if result == nil:
    raise newException(IOError, "http: TLS symbol unavailable: " & label)

proc loadTlsLibraries() =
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
      return
    unloadLib(candidateSsl)
  raise newException(IOError, "http: TLS library unavailable")

proc loadTlsApi*() =
  if tlsApiLoaded:
    return
  loadTlsLibraries()
  tlsApi.tlsMethod = cast[TlsMethodProc](
    requireSymbol(sslLibrary, ["TLS_method", "SSLv23_method"], "TLS_method"))
  tlsApi.ctxNew = cast[CtxNewProc](
    requireSymbol(sslLibrary, ["SSL_CTX_new"], "SSL_CTX_new"))
  tlsApi.ctxFree = cast[CtxFreeProc](
    requireSymbol(sslLibrary, ["SSL_CTX_free"], "SSL_CTX_free"))
  tlsApi.ctxSetVerify = cast[CtxSetVerifyProc](
    requireSymbol(sslLibrary, ["SSL_CTX_set_verify"], "SSL_CTX_set_verify"))
  tlsApi.ctxLoadVerify = cast[CtxLoadVerifyProc](
    requireSymbol(sslLibrary, ["SSL_CTX_load_verify_locations"],
                  "SSL_CTX_load_verify_locations"))
  tlsApi.ctxSetCipherList = cast[CtxSetCipherListProc](
    requireSymbol(sslLibrary, ["SSL_CTX_set_cipher_list"],
                  "SSL_CTX_set_cipher_list"))
  tlsApi.sslNew = cast[SslNewProc](
    requireSymbol(sslLibrary, ["SSL_new"], "SSL_new"))
  tlsApi.sslFree = cast[SslFreeProc](
    requireSymbol(sslLibrary, ["SSL_free"], "SSL_free"))
  tlsApi.sslSetFd = cast[SslSetFdProc](
    requireSymbol(sslLibrary, ["SSL_set_fd"], "SSL_set_fd"))
  tlsApi.sslCtrl = cast[SslCtrlProc](
    requireSymbol(sslLibrary, ["SSL_ctrl"], "SSL_ctrl"))
  tlsApi.sslConnect = cast[SslConnectProc](
    requireSymbol(sslLibrary, ["SSL_connect"], "SSL_connect"))
  tlsApi.sslRead = cast[SslReadProc](
    requireSymbol(sslLibrary, ["SSL_read"], "SSL_read"))
  tlsApi.sslWrite = cast[SslWriteProc](
    requireSymbol(sslLibrary, ["SSL_write"], "SSL_write"))
  tlsApi.sslGetError = cast[SslGetErrorProc](
    requireSymbol(sslLibrary, ["SSL_get_error"], "SSL_get_error"))
  tlsApi.sslGetVerifyResult = cast[SslGetVerifyResultProc](
    requireSymbol(sslLibrary, ["SSL_get_verify_result"],
                  "SSL_get_verify_result"))
  tlsApi.sslPending = cast[SslPendingProc](
    requireSymbol(sslLibrary, ["SSL_pending"], "SSL_pending"))
  tlsApi.sslGetPeerCert = cast[SslGetPeerCertProc](
    requireSymbol(sslLibrary,
      ["SSL_get1_peer_certificate", "SSL_get_peer_certificate"],
      "SSL_get_peer_certificate"))
  tlsApi.x509CheckHost = cast[X509CheckHostProc](
    requireSymbol(cryptoLibrary, ["X509_check_host"], "X509_check_host"))
  tlsApi.x509CheckIpAsc = cast[X509CheckIpAscProc](
    requireSymbol(cryptoLibrary, ["X509_check_ip_asc"], "X509_check_ip_asc"))
  tlsApi.x509Free = cast[X509FreeProc](
    requireSymbol(cryptoLibrary, ["X509_free"], "X509_free"))
  tlsApiLoaded = true
