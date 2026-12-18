local script_path = arg[0] or "language/lua/tests/http_integration.lua"
local script_dir = script_path:match("^(.*)[/\\][^/\\]*$") or "."
local root = script_dir .. "/../../.."
package.path = table.concat({
  root .. "/language/lua/?.lua",
  root .. "/language/lua/?/init.lua",
  package.path,
}, ";")

local json = require("praxo.json")
local http = require("praxo.adapters.http")

local temp_dir = arg[1]
local request_path = arg[2]
if not temp_dir or not request_path then
  io.stderr:write("usage: http_integration.lua <temp-dir> <request-json>\n")
  os.exit(2)
end

local separator = package.config:sub(1, 1)
local temp_paths = {}
local counter = 0
os.tmpname = function()
  counter = counter + 1
  local path = temp_dir .. separator .. "praxo-http-" .. counter .. ".tmp"
  temp_paths[#temp_paths + 1] = path
  return path
end

local function file_exists(path)
  local handle = io.open(path, "rb")
  if not handle then return false end
  handle:close()
  return true
end

local request_file = assert(io.open(request_path, "rb"))
local request_text = request_file:read("*a")
request_file:close()
local opts = json.parse(request_text)

local call_ok, first, second, third = pcall(http.request, opts)
local result = {
  call_ok = call_ok,
  temp_paths = json.array(temp_paths),
}
if call_ok then
  result.body = first
  result.ok = second
  result.status = third
else
  result.error = tostring(first)
end
local leftovers = {}
for _, path in ipairs(temp_paths) do
  if file_exists(path) then leftovers[#leftovers + 1] = path end
end
result.leftovers = json.array(leftovers)
io.stdout:write(json.encode(result) .. "\n")
