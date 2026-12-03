local sdk = assert(
  os.getenv("KELIVELA_OPEN_SDK_PATH"),
  "set KELIVELA_OPEN_SDK_PATH to the kelivela-open Lua sdk")
package.path = sdk .. "/?.lua;" .. sdk .. "/?/init.lua;./?.lua;./?/init.lua;"
  .. package.path
local adapter = require("praxo.adapters.kelivela")
local json = require("praxo.json")

local files = {}
local closed = false
local transport = function(opts)
  local path = opts.url:match("/sandbox/v1([^?]*)")
  local target = opts.url:match("path=([^&]*)") or ""
  local function send(status, payload)
    return json.encode(payload), status >= 200 and status < 300, status
  end
  if path == "/sandboxes" then
    return send(202, { id = "sbx-demo", state = "creating" })
  end
  if path == "/sandboxes/sbx-demo" then
    return send(200, { id = "sbx-demo", state = closed and "closed" or "ready" })
  end
  if path:match("/files$") then
    if opts.method == "PUT" then
      local body = json.parse(opts.body)
      files[target] = body.contentBase64
      return send(200, { path = target, name = target, size = 19 })
    elseif opts.method == "DELETE" then
      files[target] = nil
      return send(204, {})
    end
    return send(200, { path = target, name = target, contentBase64 = files[target] })
  elseif path:match("/operations/") then
    return send(200, { id = "op-demo", sandboxId = "sbx-demo", kind = "command",
      state = "succeeded", exitCode = 0, stdout = "ok\n" })
  elseif path:match("/operations$") then
    return send(202, { id = "op-demo", sandboxId = "sbx-demo", kind = "command",
      state = "queued" })
  elseif path:match("/entries$") then
    local entries = {}
    for name, _ in pairs(files) do
      entries[#entries + 1] = { path = name, name = name }
    end
    return send(200, { entries = entries })
  elseif path:match("/close$") then
    closed = true
    return send(200, { id = "sbx-demo", state = "closed" })
  end
  return send(404, { error = { code = "NOT_FOUND" } })
end

local client = require("kelivela").new(
  "http://127.0.0.1:18080", "demo-token", transport)
local session = { client = client, sandbox = { id = "sbx-demo" }, cleanup = "destroy" }
local tools = adapter.tools(session)
local by_name = {}
for _, tool in ipairs(tools) do by_name[tool.name] = tool end
assert(#tools == 5, "tools")
by_name["fs.write"].invoke({ path = "notes.txt", content = "hello from KELIVELA" })
assert(by_name["fs.read"].invoke({ path = "notes.txt" }).content == "hello from KELIVELA",
  "read")
assert(#by_name["fs.list"].invoke({}).entries == 1, "list")
assert(by_name["fs.execute"].invoke({ command = { "sh", "-c", "printf ok" } }).stdout == "ok\n",
  "execute")
adapter.close(session)
assert(closed, "close")
print("kelivela example: ok")
