import std/[base64, httpclient, httpcore, json, os, random, strutils, times, uri]

type
  RemoteError = object of CatchableError
    code: string

  Config = object
    endpoint: string
    sessionMode: string
    sessionId: string
    ttl: float
    cleanup: string
    files: string
    execute: bool
    network: string
    commandTimeout: float
    maxOutputBytes: int

  Client = object
    base: string
    token: string
    http: HttpClient

const Terminal = ["succeeded", "failed", "canceled", "outcome_unknown"]

proc fail(code, message: string) {.noreturn.} =
  var error = newException(RemoteError, message)
  error.code = code
  raise error

proc config(endpoint: string): Config =
  Config(
    endpoint: endpoint,
    sessionMode: "create",
    sessionId: "",
    ttl: 60.0,
    cleanup: "destroy",
    files: "read-write",
    execute: true,
    network: "deny",
    commandTimeout: 30.0,
    maxOutputBytes: 1 shl 20,
  )

proc validate(value: Config) =
  let parsed = parseUri(value.endpoint)
  if parsed.scheme notin ["http", "https"]:
    fail("INVALID_ARGUMENT", "unsupported endpoint scheme")
  if parsed.hostname.len == 0:
    fail("INVALID_ARGUMENT", "endpoint host is required")
  if parsed.username.len > 0 or parsed.password.len > 0:
    fail("INVALID_ARGUMENT", "endpoint must not embed credentials")
  if parsed.query.len > 0 or parsed.anchor.len > 0:
    fail("INVALID_ARGUMENT", "endpoint must not include query or fragment")
  if parsed.scheme == "http" and parsed.hostname notin ["localhost", "::1"] and
      not parsed.hostname.startsWith("127."):
    fail("INVALID_ARGUMENT", "plain http is limited to loopback")
  if value.sessionMode notin ["create", "attach"]:
    fail("INVALID_ARGUMENT", "unsupported session mode")
  if value.sessionMode == "create" and value.sessionId.len > 0:
    fail("INVALID_ARGUMENT", "create mode must not set a session id")
  if value.sessionMode == "attach" and value.sessionId.len == 0:
    fail("INVALID_ARGUMENT", "attach mode requires a session id")
  if value.ttl <= 0 or value.ttl > 86400:
    fail("INVALID_ARGUMENT", "ttl is out of range")
  if value.cleanup notin ["destroy", "detach"]:
    fail("INVALID_ARGUMENT", "unsupported cleanup")
  if value.sessionMode == "create" and value.cleanup != "destroy":
    fail("INVALID_ARGUMENT", "created sessions must be destroyed")
  if value.files notin ["read", "read-write"]:
    fail("INVALID_ARGUMENT", "unsupported files mode")
  if value.network != "deny":
    fail("INVALID_ARGUMENT", "only network deny is supported")
  if value.commandTimeout <= 0 or value.commandTimeout > 3600:
    fail("INVALID_ARGUMENT", "command timeout is out of range")
  if value.maxOutputBytes <= 0 or value.maxOutputBytes > (16 shl 20):
    fail("INVALID_ARGUMENT", "max output bytes is out of range")

proc newClient(base, token: string): Client =
  Client(
    base: base.strip(chars = {'/'}, trailing = true),
    token: token,
    http: newHttpClient(timeout = 10000, maxRedirects = 0),
  )

proc httpError(status: int, body: string) {.noreturn.}

proc request(
    client: Client,
    verb: HttpMethod,
    path: string,
    query: seq[(string, string)] = @[],
    body: JsonNode = nil,
    key = "",
): JsonNode =
  var url = client.base & "/workspace/v1" & path
  if query.len > 0:
    var pairs: seq[string]
    for (name, value) in query:
      pairs.add(encodeUrl(name) & "=" & encodeUrl(value))
    url.add("?" & pairs.join("&"))
  var headers = newHttpHeaders()
  headers["Authorization"] = "Bearer " & client.token
  if key.len > 0:
    headers["Idempotency-Key"] = key
  var payload = ""
  if body != nil:
    headers["Content-Type"] = "application/json"
    payload = $body
  var response: Response
  try:
    response = client.http.request(url, verb, payload, headers)
  except CatchableError as error:
    fail("UNAVAILABLE", error.msg)
  let status = parseInt(response.status.split(' ')[0])
  if status >= 300:
    httpError(status, response.body)
  if response.body.len == 0:
    return newJObject()
  try:
    return parseJson(response.body)
  except CatchableError:
    fail("UNAVAILABLE", "invalid response")

proc httpError(status: int, body: string) {.noreturn.} =
  try:
    let payload = parseJson(body)
    if payload.hasKey("error") and payload["error"].kind == JObject:
      fail(
        payload["error"]["code"].getStr("UNAVAILABLE"),
        payload["error"]["message"].getStr(""),
      )
  except RemoteError:
    raise
  except CatchableError:
    discard
  let code =
    case status
    of 400: "INVALID_ARGUMENT"
    of 401: "UNAUTHENTICATED"
    of 403: "PERMISSION_DENIED"
    of 404: "NOT_FOUND"
    of 409: "CONFLICT"
    of 422: "CAPABILITY_UNSUPPORTED"
    of 429: "RESOURCE_EXHAUSTED"
    of 503: "UNAVAILABLE"
    of 504: "DEADLINE_EXCEEDED"
    else: "UNAVAILABLE"
  fail(code, "unexpected status " & $status)

proc text(node: JsonNode, key: string): string =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    ""

proc optText(node: JsonNode, key: string): string =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    ""

proc integer(node: JsonNode, key: string): int =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JInt:
    node[key].getInt
  else:
    -1

proc strings(node: JsonNode, key: string): seq[string] =
  result = @[]
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JArray:
    for item in node[key]:
      if item.kind == JString:
        result.add(item.getStr)

proc terminal(node: JsonNode): bool =
  text(node, "state") in Terminal

proc operationKey(prefix: string): string =
  prefix & "-" & $getTime().toUnix & "-" & $rand(1_000_000)

proc open(client: Client, value: Config, idempotencyKey: string): string =
  validate(value)
  if value.sessionMode == "attach":
    let attached = client.request(
      HttpPost,
      "/sessions/" & encodeUrl(value.sessionId) & "/attach",
    )
    return text(attached, "id")
  var capabilities = @["files.read"]
  if value.files == "read-write":
    capabilities.add("files.write")
  if value.execute:
    capabilities.add("commands.execute")
  let created = client.request(
    HttpPost,
    "/sessions",
    body = %*{
      "idempotencyKey": idempotencyKey,
      "ttlMs": int(value.ttl * 1000),
      "capabilities": %capabilities,
    },
    key = idempotencyKey,
  )
  text(created, "id")

proc createSession(client: Client, body: JsonNode): JsonNode =
  let key = text(body, "idempotencyKey")
  if key.len == 0:
    fail("INVALID_ARGUMENT", "idempotency key is required")
  client.request(HttpPost, "/sessions", body = body, key = key)

proc submitCommand(client: Client, sessionId: string, body: JsonNode): JsonNode =
  let key = text(body, "idempotencyKey")
  if key.len == 0:
    fail("INVALID_ARGUMENT", "idempotency key is required")
  client.request(
    HttpPost,
    "/sessions/" & encodeUrl(sessionId) & "/operations",
    body = body,
    key = key,
  )

proc getOperation(client: Client, id: string): JsonNode =
  client.request(HttpGet, "/operations/" & encodeUrl(id))

proc cancel(client: Client, id, key: string): JsonNode =
  client.request(HttpPost, "/operations/" & encodeUrl(id) & "/cancel", key = key)

proc closeSession(client: Client, id, key: string): JsonNode =
  client.request(HttpPost, "/sessions/" & encodeUrl(id) & "/close", key = key)

proc readFile(client: Client, sessionId, path: string): (string, JsonNode) =
  let payload = client.request(
    HttpGet,
    "/sessions/" & encodeUrl(sessionId) & "/files",
    query = @[("path", path)],
  )
  try:
    (decode(text(payload, "contentBase64")), payload)
  except CatchableError:
    fail("INVALID_ARGUMENT", "contentBase64 is invalid")

proc writeFile(client: Client, sessionId, path, data: string): JsonNode =
  client.request(
    HttpPut,
    "/sessions/" & encodeUrl(sessionId) & "/files",
    query = @[("path", path)],
    body = %*{"contentBase64": encode(data)},
  )

proc deleteFile(client: Client, sessionId, path: string): JsonNode =
  client.request(
    HttpDelete,
    "/sessions/" & encodeUrl(sessionId) & "/files",
    query = @[("path", path)],
  )

proc listEntries(client: Client, sessionId, path: string): seq[JsonNode] =
  let payload = client.request(
    HttpGet,
    "/sessions/" & encodeUrl(sessionId) & "/entries",
    query = @[("path", path)],
  )
  result = @[]
  if payload.hasKey("entries") and payload["entries"].kind == JArray:
    for item in payload["entries"]:
      if item.kind == JObject:
        result.add(item)

proc run(client: Client, sessionId: string, argv: seq[string]): JsonNode =
  if argv.len == 0:
    fail("INVALID_ARGUMENT", "argv is required")
  var operation = client.submitCommand(
    sessionId,
    %*{
      "idempotencyKey": operationKey("run"),
      "argv": %argv,
      "timeoutMs": 30000,
      "maxOutputBytes": 1 shl 20,
    },
  )
  let deadline = epochTime() + 35
  while not terminal(operation):
    if epochTime() > deadline:
      try:
        discard client.cancel(text(operation, "id"), operationKey("cancel"))
      except RemoteError:
        discard
      fail("OUTCOME_UNKNOWN", "command did not finish")
    sleep(10)
    operation = client.getOperation(text(operation, "id"))
  if text(operation, "state") != "succeeded":
    let code =
      if operation.hasKey("error") and operation["error"].kind == JObject:
        text(operation["error"], "code")
      else:
        "UNAVAILABLE"
    fail(code, "operation ended " & text(operation, "state"))
  operation

proc expectError(code: string, action: proc()) =
  try:
    action()
  except RemoteError as error:
    if error.code != code:
      fail("UNAVAILABLE", "error " & error.code & " != " & code)
    return
  fail("UNAVAILABLE", "expected error " & code)

proc runStep(scenarioId: string, step: JsonNode, client: Client, sessionId: string) =
  let operation = text(step, "op")
  let expectedError = optText(step, "errorCode")
  case operation
  of "write":
    let data = decode(text(step, "contentBase64"))
    let path = text(step, "path")
    if expectedError.len > 0:
      expectError(expectedError, proc() = discard client.writeFile(sessionId, path, data))
    else:
      discard client.writeFile(sessionId, path, data)
  of "read":
    let path = text(step, "path")
    if expectedError.len > 0:
      expectError(expectedError, proc() = discard client.readFile(sessionId, path))
    else:
      let (actual, _) = client.readFile(sessionId, path)
      if actual != decode(text(step, "contentBase64")):
        fail("UNAVAILABLE", "file content differs")
  of "list":
    var paths: seq[string]
    for entry in client.listEntries(sessionId, optText(step, "path")):
      paths.add(text(entry, "path"))
    if paths != strings(step, "paths"):
      fail("UNAVAILABLE", "paths differ")
  of "delete":
    discard client.deleteFile(sessionId, text(step, "path"))
  of "run":
    let result = client.run(sessionId, strings(step, "argv"))
    var state = optText(step, "state")
    if state.len == 0:
      state = "succeeded"
    if text(result, "state") != state:
      fail("UNAVAILABLE", "state differs")
    if step.hasKey("exitCode") and integer(result, "exitCode") != integer(step, "exitCode"):
      fail("UNAVAILABLE", "exit code differs")
    if step.hasKey("stdout") and text(result, "stdout") != text(step, "stdout"):
      fail("UNAVAILABLE", "stdout differs")
  of "idempotent":
    let body = %*{
      "idempotencyKey": scenarioId & "-key",
      "argv": %strings(step, "argv"),
    }
    let first = client.submitCommand(sessionId, body)
    let second = client.submitCommand(sessionId, body)
    if text(first, "id") != text(second, "id"):
      fail("UNAVAILABLE", "idempotent operation id changed")
  else:
    fail("UNAVAILABLE", "unknown scenario operation " & operation)

proc main() =
  randomize()
  let arguments = commandLineParams()
  if arguments.len < 3:
    stderr.writeLine("usage: remote_workspace_scenarios <baseUrl> <token> <scenarios.json>")
    quit(2)
  let fixture = parseJson(readFile(arguments[2]))
  let client = newClient(arguments[0], arguments[1])
  let value = config(arguments[0])
  validate(value)
  let session = client.open(value, "scenario-session")
  var failures = 0
  if fixture.hasKey("scenarios") and fixture["scenarios"].kind == JArray:
    for scenario in fixture["scenarios"]:
      let id = text(scenario, "id")
      try:
        if scenario.hasKey("steps") and scenario["steps"].kind == JArray:
          for step in scenario["steps"]:
            runStep(id, step, client, session)
        echo "PASS ", id
      except CatchableError as error:
        failures.inc
        echo "FAIL ", id, ": ", error.msg
  try:
    discard client.closeSession(session, "scenario-close")
  except RemoteError:
    discard
  close(client.http)
  quit(if failures == 0: 0 else: 1)

main()
