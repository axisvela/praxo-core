import std/json
import std/strutils
import kelivela
import praxo/adapters/kelivela_adapter

var files: seq[(string, string)] = @[]

proc transport(httpMethod, url: string, headers: seq[(string, string)],
    body: string): (int, string) =
  let path = url.split("?")[0].replace("http://127.0.0.1:18080/sandbox/v1", "")
  let target = if "path=" in url: url.split("path=")[1].split("&")[0] else: ""
  if httpMethod == "POST" and path == "/sandboxes":
    return (202, """{"id":"sbx-demo","state":"creating"}""")
  if httpMethod == "GET" and path == "/sandboxes/sbx-demo":
    return (200, """{"id":"sbx-demo","state":"ready"}""")
  if httpMethod == "PUT" and path.endsWith("/files"):
    let payload = parseJson(body)
    files.add((target, payload["contentBase64"].getStr))
    return (200, $ (%*{"path": target, "name": target, "size": 19}))
  if httpMethod == "GET" and path.endsWith("/files"):
    for (name, data) in files:
      if name == target:
        return (200, $ (%*{"path": target, "name": target, "contentBase64": data}))
    return (404, """{"error":{"code":"NOT_FOUND"}}""")
  if httpMethod == "GET" and path.endsWith("/entries"):
    return (200, """{"entries":[]}""")
  if httpMethod == "POST" and path.endsWith("/operations"):
    return (202, """{"id":"op-demo","state":"queued"}""")
  if httpMethod == "GET" and path.startsWith("/operations/"):
    return (200, """{"id":"op-demo","state":"succeeded","exitCode":0,"stdout":"ok\n","stderr":""}""")
  return (404, """{"error":{"code":"NOT_FOUND"}}""")

let client = newClient("http://127.0.0.1:18080", "demo-token", transport)
let session = KelivelaSession(
  client: client,
  sandbox: %*{"id": "sbx-demo"},
  cleanup: "destroy",
)
let tools = session.tools()
doAssert tools.len == 5
let write = tools[1]
doAssert write.name == "fs.write"
discard write.invoke(%*{"path": "notes.txt", "content": "hello from KELIVELA"})
let read = tools[0]
doAssert read.name == "fs.read"
doAssert read.invoke(%*{"path": "notes.txt"})["content"].getStr ==
  "hello from KELIVELA"
let execute = tools[4]
doAssert execute.invoke(%*{"command": ["sh", "-c", "printf ok"]})["stdout"].getStr ==
  "ok\n"
echo "kelivela example: ok"
