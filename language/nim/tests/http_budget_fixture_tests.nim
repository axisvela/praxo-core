import std/[monotimes, nativesockets, os, osproc, strutils, times]

import praxo/errors
import praxo/models
import praxo/adapters/http_budget
import praxo/adapters/http_transport
import praxo/adapters/openai_compatible
import praxo/adapters/anthropic
import praxo/adapters/gemini
import praxo/adapters/harmovela_sink
import praxo/adapters/otel_sink
import praxo/runtime
import ./http_fixture_server
import ./http_tls_fixtures

when defined(posix):
  import std/posix

type
  FixtureCase = object
    client: string
    scenario: string
    family: string
    host: string
    expectServerExit: int
    skipWithoutSsl: bool

proc callBounded(url: string, limit, timeoutMs: int, caFile: string = "",
                 headerLimit: int = httpHeaderLimit,
                 trailerLimit: int = httpTrailerLimit,
                 trailerCountLimit: int = httpTrailerCountLimit,
                 informationalLimit: int = httpInformationalLimit):
                 HttpResponse =
  boundedRequest(url, "POST", @[("Content-Type", "application/json")], "{}",
    limit, timeoutMs, "PROVIDER_HTTP", "provider", caFile = caFile,
    headerLimit = headerLimit, trailerLimit = trailerLimit,
    trailerCountLimit = trailerCountLimit,
    informationalLimit = informationalLimit)

proc expectSuccess(url, body: string, limit, timeoutMs: int,
                   caFile: string = "",
                   trailerLimit: int = httpTrailerLimit,
                   trailerCountLimit: int = httpTrailerCountLimit,
                   informationalLimit: int = httpInformationalLimit) =
  let response = callBounded(url, limit, timeoutMs, caFile = caFile,
    trailerLimit = trailerLimit, trailerCountLimit = trailerCountLimit,
    informationalLimit = informationalLimit)
  assert response.status == 200
  assert response.body == body

proc expectFailure(url, detail: string, limit, timeoutMs: int,
                   caFile: string = "",
                   trailerLimit: int = httpTrailerLimit,
                   trailerCountLimit: int = httpTrailerCountLimit,
                   informationalLimit: int = httpInformationalLimit) =
  var caught = ""
  var message = ""
  try:
    discard callBounded(url, limit, timeoutMs, caFile = caFile,
      trailerLimit = trailerLimit, trailerCountLimit = trailerCountLimit,
      informationalLimit = informationalLimit)
    assert false, "expected failure containing " & detail
  except PraxoError as error:
    caught = errorCode(error)
    message = error.msg
  assert caught == "PROVIDER_HTTP"
  if detail.len > 0:
    assert message.contains(detail),
      "expected '" & detail & "' in '" & message & "'"

proc expectPraxo(code, detail: string, action: proc()) =
  var caught = ""
  var message = ""
  try:
    action()
    assert false, "expected error containing " & detail
  except PraxoError as error:
    caught = errorCode(error)
    message = error.msg
  assert caught == code, "expected " & code & ", got " & caught
  assert message.contains(detail),
    "expected '" & detail & "' in '" & message & "'"

proc runHttpFixtureClient(caseName, url, fixtureDir: string) =
  let caFile = fixtureDir / "ca.pem"
  let wrongCaFile = fixtureDir / "other-ca.pem"
  case caseName
  of "fixed":
    expectSuccess(url, "alpha", 1024, 3000)
  of "fixed-exact":
    expectSuccess(url, "alpha", 5, 3000)
  of "fixed-over":
    expectFailure(url, "exceeds size limit", 4, 3000)
  of "chunked":
    expectSuccess(url, "alpha bravo", 1024, 3000)
  of "chunked-over":
    expectFailure(url, "exceeds size limit", 10, 3000)
  of "sse-lines":
    var lines: seq[string] = @[]
    let response = boundedRequest(url, "POST",
      @[("Content-Type", "application/json")], "{}", 1024, 3000,
      "PROVIDER_HTTP", "provider",
      onLine = proc(line: string) = lines.add(line))
    assert response.status == 200
    assert response.body == "data: one\n\ndata: two\n\n"
    assert lines == @["data: one", "", "data: two", ""]
  of "openai-stream":
    var deltas: seq[string] = @[]
    let adapter = newOpenAICompatible(baseUrl = url, model = "test-model")
    let response = adapter.generateStream(
      newRequest(@[newMessage(ROLE_USER, "hi")]),
      proc(delta: string) = deltas.add(delta))
    assert deltas == @["he", "llo"]
    assert response.message.content == "hello"
  of "anthropic-stream":
    var deltas: seq[string] = @[]
    let adapter = newAnthropicCompatible(baseUrl = url, model = "test-model",
                                         apiKey = "key")
    let response = adapter.generateStream(
      newRequest(@[newMessage(ROLE_USER, "hi")]),
      proc(delta: string) = deltas.add(delta))
    assert deltas == @["he", "llo"]
    assert response.message.content == "hello"
  of "gemini-stream":
    var deltas: seq[string] = @[]
    let adapter = newGeminiCompatible(baseUrl = url, model = "test-model",
                                      apiKey = "key")
    let response = adapter.generateStream(
      newRequest(@[newMessage(ROLE_USER, "hi")]),
      proc(delta: string) = deltas.add(delta))
    assert deltas == @["he", "llo"]
    assert response.message.content == "hello"
  of "openai-json":
    let adapter = newOpenAICompatible(baseUrl = url, model = "test-model")
    let response = adapter.generate(
      newRequest(@[newMessage(ROLE_USER, "hi")]))
    assert response.message.content == "hello"
    assert response.usage.inputTokens == 2
    assert response.usage.outputTokens == 3
  of "anthropic-json":
    let adapter = newAnthropicCompatible(baseUrl = url,
      model = "test-model", apiKey = "key")
    let response = adapter.generate(
      newRequest(@[newMessage(ROLE_USER, "hi")]))
    assert response.message.content == "hello"
    assert response.usage.inputTokens == 2
    assert response.usage.outputTokens == 3
  of "gemini-json":
    let adapter = newGeminiCompatible(baseUrl = url,
      model = "test-model", apiKey = "key")
    let response = adapter.generate(
      newRequest(@[newMessage(ROLE_USER, "hi")]))
    assert response.message.content == "hello"
    assert response.usage.inputTokens == 2
    assert response.usage.outputTokens == 3
  of "openai-redirect":
    let adapter = newOpenAICompatible(baseUrl = url, model = "test-model")
    expectPraxo("PROVIDER_HTTP", "redirect responses are not supported", proc() =
      discard adapter.generate(newRequest(@[newMessage(ROLE_USER, "hi")])))
  of "anthropic-redirect":
    let adapter = newAnthropicCompatible(baseUrl = url,
      model = "test-model", apiKey = "key")
    expectPraxo("PROVIDER_HTTP", "redirect responses are not supported", proc() =
      discard adapter.generate(newRequest(@[newMessage(ROLE_USER, "hi")])))
  of "gemini-redirect":
    let adapter = newGeminiCompatible(baseUrl = url,
      model = "test-model", apiKey = "key")
    expectPraxo("PROVIDER_HTTP", "redirect responses are not supported", proc() =
      discard adapter.generate(newRequest(@[newMessage(ROLE_USER, "hi")])))
  of "harmovela-ok":
    let sink = newHarmovelaSink(baseUrl = url, timeoutMs = 3000)
    sink.emit(newEvent("tool.call", "s1"))
  of "harmovela-redirect":
    let sink = newHarmovelaSink(baseUrl = url, timeoutMs = 3000)
    expectPraxo("HARMOVELA_HTTP", "redirect responses are not supported", proc() =
      sink.emit(newEvent("tool.call", "s1")))
  of "harmovela-timeout":
    let sink = newHarmovelaSink(baseUrl = url, timeoutMs = 250)
    expectPraxo("HARMOVELA_HTTP", "timed out", proc() =
      sink.emit(newEvent("tool.call", "s1")))
  of "otel-ok":
    let sink = newOtelSink(endpoint = url, timeoutMs = 3000)
    sink.emit(newEvent("tool.call", "s1"))
  of "otel-redirect":
    let sink = newOtelSink(endpoint = url, timeoutMs = 3000)
    expectPraxo("OTEL_HTTP", "redirect responses are not supported", proc() =
      sink.emit(newEvent("tool.call", "s1")))
  of "otel-timeout":
    let sink = newOtelSink(endpoint = url, timeoutMs = 250)
    expectPraxo("OTEL_HTTP", "timed out", proc() =
      sink.emit(newEvent("tool.call", "s1")))
  of "otel-metrics-ok":
    let metrics = newOtelMetrics(endpoint = url, timeoutMs = 3000)
    metrics.recordFailure(@[("code", "AGENT_MAX_STEPS"),
      ("category", "resource"), ("operation", "run.execute")])
  of "otel-metrics-redirect":
    let metrics = newOtelMetrics(endpoint = url, timeoutMs = 3000)
    expectPraxo("OTEL_HTTP", "redirect responses are not supported", proc() =
      metrics.recordFailure(@[("code", "AGENT_MAX_STEPS"),
        ("category", "resource"), ("operation", "run.execute")]))
  of "otel-metrics-timeout":
    let metrics = newOtelMetrics(endpoint = url, timeoutMs = 250)
    expectPraxo("OTEL_HTTP", "timed out", proc() =
      metrics.recordFailure(@[("code", "AGENT_MAX_STEPS"),
        ("category", "resource"), ("operation", "run.execute")]))
  of "close":
    expectSuccess(url, "close body", 1024, 3000)
  of "truncated":
    expectFailure(url, "connection closed before complete body", 1024, 3000)
  of "truncated-chunk":
    expectFailure(url, "connection closed before complete body", 1024, 3000)
  of "redirect":
    expectFailure(url, "redirect responses are not supported", 1024, 3000)
  of "informational":
    expectSuccess(url, "ok", 1024, 3000)
  of "informational-many":
    expectFailure(url, "too many informational responses", 1024, 3000,
      informationalLimit = 2)
  of "upgrade":
    expectFailure(url, "unsupported protocol upgrade", 1024, 3000)
  of "stall":
    let started = getMonoTime()
    expectFailure(url, "timed out", 1024, 250)
    assert (getMonoTime() - started).inMilliseconds < 2000
  of "trickle":
    let started = getMonoTime()
    expectFailure(url, "timed out", 1024, 350)
    assert (getMonoTime() - started).inMilliseconds < 2000
  of "trailers-exact":
    expectSuccess(url, "tr", 1024, 3000, trailerLimit = 37,
      trailerCountLimit = 5)
  of "trailers-over-bytes":
    expectFailure(url, "response trailers too large", 1024, 3000,
      trailerLimit = 36, trailerCountLimit = 5)
  of "trailers-over-count":
    expectFailure(url, "too many response trailers", 1024, 3000,
      trailerLimit = 1024, trailerCountLimit = 4)
  of "trailers-truncated":
    expectFailure(url, "connection closed", 1024, 3000)
  of "ipv6":
    expectSuccess(url, "alpha", 1024, 3000)
  of "ssl-dns-good":
    expectSuccess(url, "alpha", 1024, 3000, caFile = caFile)
  of "ssl-ip-good":
    expectSuccess(url, "alpha", 1024, 3000, caFile = caFile)
  of "ssl-dns-mismatch":
    expectFailure(url, "hostname mismatch", 1024, 3000, caFile = caFile)
  of "ssl-ip-mismatch":
    expectFailure(url, "IP identity mismatch", 1024, 3000, caFile = caFile)
  of "ssl-untrusted":
    expectFailure(url, "", 1024, 3000, caFile = wrongCaFile)
  else:
    raise newException(ValueError, "unknown fixture client: " & caseName)

proc ipv6LoopbackAvailable(): bool =
  try:
    let addresses = getAddrInfo("::1", Port(0), Domain.AF_INET6,
                                SockType.SOCK_STREAM, Protocol.IPPROTO_TCP)
    defer: freeAddrInfo(addresses)
    let fd = createNativeSocket(Domain.AF_INET6, SockType.SOCK_STREAM,
                                Protocol.IPPROTO_TCP)
    if fd == osInvalidSocket:
      return false
    try:
      result = bindAddr(fd, addresses.ai_addr,
                        addresses.ai_addrlen.SockLen) >= 0
    finally:
      close(fd)
  except CatchableError:
    result = false

proc fixtureCases(): seq[FixtureCase] =
  result = @[
    FixtureCase(client: "fixed", scenario: "fixed", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "fixed-exact", scenario: "fixed", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "fixed-over", scenario: "fixed", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "chunked", scenario: "chunked", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "chunked-over", scenario: "chunked", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "sse-lines", scenario: "sse-lines", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "openai-stream", scenario: "sse-openai", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "anthropic-stream", scenario: "sse-anthropic",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "gemini-stream", scenario: "sse-gemini", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "openai-json", scenario: "json-openai", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "anthropic-json", scenario: "json-anthropic",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "gemini-json", scenario: "json-gemini", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "openai-redirect", scenario: "redirect", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "anthropic-redirect", scenario: "redirect",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "gemini-redirect", scenario: "redirect", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "harmovela-ok", scenario: "accepted", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "harmovela-redirect", scenario: "redirect",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "harmovela-timeout", scenario: "stall", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-ok", scenario: "accepted", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-redirect", scenario: "redirect", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-timeout", scenario: "stall", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-metrics-ok", scenario: "accepted", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-metrics-redirect", scenario: "redirect",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "otel-metrics-timeout", scenario: "stall",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "close", scenario: "close", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "truncated", scenario: "truncated", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "truncated-chunk", scenario: "truncated-chunk",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "redirect", scenario: "redirect", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "informational", scenario: "informational",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "informational-many", scenario: "informational-many",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "upgrade", scenario: "upgrade", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "stall", scenario: "stall", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "trickle", scenario: "trickle", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "trailers-exact", scenario: "trailers-five",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "trailers-over-bytes", scenario: "trailers-five",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "trailers-over-count", scenario: "trailers-five",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "trailers-truncated", scenario: "trailers-truncated",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0),
    FixtureCase(client: "ipv6", scenario: "fixed", family: "ipv6",
                host: "[::1]", expectServerExit: 0),
    FixtureCase(client: "ssl-dns-good", scenario: "ssl-good", family: "ipv4",
                host: "localhost", expectServerExit: 0, skipWithoutSsl: true),
    FixtureCase(client: "ssl-ip-good", scenario: "ssl-good", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0, skipWithoutSsl: true),
    FixtureCase(client: "ssl-dns-mismatch", scenario: "ssl-bad",
                family: "ipv4", host: "localhost", expectServerExit: 0,
                skipWithoutSsl: true),
    FixtureCase(client: "ssl-ip-mismatch", scenario: "ssl-bad",
                family: "ipv4", host: "127.0.0.1", expectServerExit: 0,
                skipWithoutSsl: true),
    FixtureCase(client: "ssl-untrusted", scenario: "ssl-good", family: "ipv4",
                host: "127.0.0.1", expectServerExit: 0,
                skipWithoutSsl: true)
  ]

proc runFixtureCase(item: FixtureCase, index: int, tempDir,
                    fixtureDir: string) =
  if item.skipWithoutSsl and not defined(ssl):
    echo "skip http fixture ", item.client, ": SSL support not compiled"
    return
  if item.family == "ipv6" and not ipv6LoopbackAvailable():
    echo "skip http fixture ", item.client, ": IPv6 loopback unavailable"
    return
  let readyFile = tempDir / ("ready-" & $index & ".txt")
  try:
    removeFile(readyFile)
  except OSError:
    discard
  var server: Process
  var client: Process
  try:
    server = startProcess(getAppFilename(), args = @[
      "--http-fixture-server", item.scenario, item.family, readyFile,
      fixtureDir
    ], options = {poParentStreams})
    var portText = ""
    var ready = false
    for _ in 0 ..< 500:
      if fileExists(readyFile):
        portText = readFile(readyFile).strip()
        if portText.len > 0:
          ready = true
          break
      if not server.running():
        break
      sleep(10)
    if not ready:
      raise newException(IOError,
        "fixture server did not become ready: " & item.client)
    let port = parseInt(portText)
    let scheme = if item.client.startsWith("ssl-"): "https" else: "http"
    let url = scheme & "://" & item.host & ":" & $port & "/test"
    client = startProcess(getAppFilename(), args = @[
      "--http-fixture-client", item.client, url, fixtureDir
    ], options = {poParentStreams})
    let clientCode = client.waitForExit(8000)
    if clientCode != 0:
      raise newException(IOError,
        "fixture client failed: " & item.client & " (exit " & $clientCode & ")")
    let serverCode = server.waitForExit(3000)
    if serverCode != item.expectServerExit:
      raise newException(IOError,
        "fixture server exit mismatch: " & item.client & " expected " &
        $item.expectServerExit & " got " & $serverCode)
  finally:
    if not client.isNil:
      try:
        if client.running():
          kill(client)
      except CatchableError:
        discard
      try:
        client.close()
      except CatchableError:
        discard
    if not server.isNil:
      try:
        if server.running():
          kill(server)
      except CatchableError:
        discard
      try:
        server.close()
      except CatchableError:
        discard
    try:
      removeFile(readyFile)
    except OSError:
      discard

proc testConnectionCleanup() =
  var empty = newHttpConnection()
  assert not empty.isOpen
  empty.closeHttp()
  empty.closeHttp()

  when defined(posix):
    let stdinFlags = fcntl(0, F_GETFD)
    assert stdinFlags >= 0

  expectFailure("http://127.0.0.1:1/", "", 1024, 500)

  when defined(posix):
    assert fcntl(0, F_GETFD) == stdinFlags

  let probe = createNativeSocket(Domain.AF_INET, SockType.SOCK_STREAM,
                                 Protocol.IPPROTO_TCP)
  assert probe != osInvalidSocket
  close(probe)

proc runHttpBudgetFixtureTests*() =
  testConnectionCleanup()
  let tempDir = getTempDir() / ("praxo-nim-http-" & $getCurrentProcessId())
  let fixtureDir = tempDir / "tls"
  createDir(tempDir)
  prepareTlsFixtures(fixtureDir)
  try:
    let cases = fixtureCases()
    for index, item in cases:
      runFixtureCase(item, index, tempDir, fixtureDir)
      if (not item.skipWithoutSsl or defined(ssl)) and
          (item.family != "ipv6" or ipv6LoopbackAvailable()):
        echo "ok http fixture ", item.client
  finally:
    for name in @["ca.pem", "server.pem", "server.key", "bad.pem", "bad.key",
                   "other-ca.pem"]:
      try:
        removeFile(fixtureDir / name)
      except OSError:
        discard
    try:
      removeDir(fixtureDir)
    except OSError:
      discard
    try:
      removeDir(tempDir)
    except OSError:
      discard

proc handleHttpFixtureCommandLine*(): bool =
  let args = commandLineParams()
  if args.len == 0:
    return false
  if args[0] == "--http-fixture-server":
    if args.len < 5:
      stderr.writeLine("fixture server requires 4 arguments")
      quit(2)
    try:
      let code = runHttpFixtureServer(args[1], args[2], args[3], args[4])
      quit(code)
    except CatchableError as error:
      stderr.writeLine("fixture server failed: " & error.msg)
      quit(1)
  if args[0] == "--http-fixture-client":
    if args.len < 4:
      stderr.writeLine("fixture client requires 3 arguments")
      quit(2)
    try:
      runHttpFixtureClient(args[1], args[2], args[3])
      quit(0)
    except CatchableError as error:
      stderr.writeLine("fixture client failed: " & error.msg)
      quit(1)
  result = false
