local sdk = assert(os.getenv("KELIVELA_OPEN_SDK_PATH"))
local source = debug.getinfo(1, "S").source
local test_dir = source:match("^@(.*[/\\])") or "./"
local root = test_dir .. "../"
package.path = sdk .. "/?.lua;" .. sdk .. "/?/init.lua;"
  .. root .. "?.lua;" .. root .. "?/init.lua;" .. package.path
local adapter = require("praxo.adapters.kelivela")
local json = require("praxo.json")

local files = {}
local transport = function(opts)
  local path = opts.url:match("/sandbox/v1([^?]*)")
  local target = opts.url:match("path=([^&]*)") or ""
  local function send(status, payload)
    return json.encode(payload), status >= 200 and status < 300, status
  end
  if path:match("/files$") then
    if opts.method == "PUT" then
      local body = json.parse(opts.body)
      files[target] = body.contentBase64
      return send(200, { path = target, name = target, size = 5 })
    elseif opts.method == "DELETE" then
      files[target] = nil
      return send(204, {})
    end
    return send(200, { path = target, name = target, contentBase64 = files[target] })
  elseif path:match("/operations/") then
    return send(200, { id = "op-1", sandboxId = "sbx-1", kind = "command",
      state = "succeeded", exitCode = 0, stdout = "ok" })
  elseif path:match("/operations$") then
    return send(202, { id = "op-1", sandboxId = "sbx-1", kind = "command", state = "queued" })
  end
  return send(200, { entries = {} })
end

local client = require("kelivela").new("http://127.0.0.1:18080", "token", transport)
local session = { client = client, sandbox = { id = "sbx-1" }, cleanup = "destroy" }
local tools = adapter.tools(session)
local by_name = {}
for _, tool in ipairs(tools) do by_name[tool.name] = tool end
assert(by_name["fs.write"], "write tool")
by_name["fs.write"].invoke({ path = "a.txt", content = "hello" })
local read = by_name["fs.read"].invoke({ path = "a.txt" })
assert(read.content:sub(1, 5) == "hello", "read")
assert(by_name["fs.execute"].invoke({ command = { "echo", "ok" } }).stdout == "ok", "execute")
print("Lua KELIVELA adapter self-test passed")
