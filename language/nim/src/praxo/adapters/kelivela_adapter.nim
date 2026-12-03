import std/json
import std/times
import ../agent
import ../errors
import kelivela

type
  KelivelaSession* = ref object
    client*: Client
    sandbox*: JsonNode
    cleanup*: string

proc praxoError(code, message: string): ref PraxoError =
  newException(PraxoError, message)

proc open*(endpoint, token, templateId, templateVersion, key: string): KelivelaSession =
  if key.len == 0: raise newException(ValueError, "idempotencyKey is required")
  let client = newClient(endpoint, token)
  var sandbox = client.createSandbox(key, %*{
    "templateId": templateId,
    "templateVersion": templateVersion,
    "ttlSeconds": 60,
    "capabilities": ["files.read", "files.write", "commands.execute"],
    "requirements": {"network": "deny", "isolation": "none"}
  })
  sandbox = client.waitSandbox(sandbox["id"].getStr, 30000)
  if sandbox["state"].getStr != "ready":
    raise newException(KelivelaError, "kelivela: sandbox is " & sandbox["state"].getStr)
  KelivelaSession(client: client, sandbox: sandbox, cleanup: "destroy")

proc attach*(endpoint, token, sandboxId: string, cleanup = "destroy"): KelivelaSession =
  let client = newClient(endpoint, token)
  KelivelaSession(client: client, sandbox: client.attachSandbox(sandboxId), cleanup: cleanup)

proc tools*(session: KelivelaSession): seq[Tool] =
  let client = session.client
  let id = session.sandbox["id"].getStr
  result = @[
    newTool("fs.read", "Read a UTF-8 file from the remote sandbox.",
      proc(args: JsonNode): JsonNode =
        let (data, _) = client.readFile(id, args["path"].getStr)
        %*{"path": args["path"].getStr, "content": data}),
    newTool("fs.write", "Write a UTF-8 file in the remote sandbox.",
      proc(args: JsonNode): JsonNode =
        client.writeFile(id, args["path"].getStr, args["content"].getStr)),
    newTool("fs.list", "List files in a remote sandbox directory.",
      proc(args: JsonNode): JsonNode =
        let path = if args.hasKey("path"): args["path"].getStr else: ""
        %*{"entries": client.listEntries(id, path)}),
    newTool("fs.delete", "Delete a file or directory in the remote sandbox.",
      proc(args: JsonNode): JsonNode =
        let recursive = args.hasKey("recursive") and args["recursive"].getBool
        client.deleteFile(id, args["path"].getStr, recursive)
        %*{"path": args["path"].getStr, "status": "deleted"}),
    newTool("fs.execute", "Execute a command in the remote sandbox.",
      proc(args: JsonNode): JsonNode =
        var body = %*{"kind": "command", "argv": args["command"]}
        if args.hasKey("timeoutMs"): body["timeoutMs"] = args["timeoutMs"]
        let operation = client.submitOperation(id, $epochTime(), body)
        let finished = client.waitOperation(operation["id"].getStr, 35000)
        %*{"exitCode": finished["exitCode"].getInt(0),
           "stdout": finished["stdout"].getStr(""),
           "stderr": finished["stderr"].getStr("")})
  ]

proc close*(session: KelivelaSession): JsonNode =
  if session.cleanup == "detach": return session.sandbox
  let id = session.sandbox["id"].getStr
  discard session.client.closeSandbox(id, $epochTime())
  session.client.waitSandboxClosed(id, 30000)
