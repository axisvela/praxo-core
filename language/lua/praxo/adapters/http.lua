local M = {}

local function escape_config_value(value)
  return (tostring(value)
    :gsub("\\", "\\\\")
    :gsub('"', '\\"')
    :gsub("\r", "\\r")
    :gsub("\n", "\\n"))
end

local function shell_quote(value)
  if package.config:sub(1, 1) == "\\" then
    if value:find('["%%!]') or value:find("[%c]") then
      error("http: invalid temporary path")
    end
    return '"' .. value .. '"'
  end
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function write_file(path, content)
  local handle = assert(io.open(path, "wb"))
  handle:write(content)
  handle:close()
end

local function remove(path)
  if path then os.remove(path) end
end

function M.request(opts)
  local method = opts.method or "POST"
  if type(method) ~= "string" or not method:match("^[A-Za-z]+$") then
    error("http: invalid request method")
  end
  local config_lines = {}
  for _, header in ipairs(opts.headers or {}) do
    config_lines[#config_lines + 1] = string.format('header = "%s: %s"',
      escape_config_value(header[1]), escape_config_value(header[2]))
  end
  config_lines[#config_lines + 1] =
    string.format('url = "%s"', escape_config_value(opts.url))
  config_lines[#config_lines + 1] =
    string.format('request = "%s"', method)

  local body_path
  if opts.body ~= nil then
    body_path = os.tmpname()
    write_file(body_path, opts.body)
    config_lines[#config_lines + 1] =
      string.format('data-binary = "@%s"', escape_config_value(body_path))
  end

  local out_path
  if opts.capture_status then
    out_path = os.tmpname()
    config_lines[#config_lines + 1] =
      string.format('output = "%s"', escape_config_value(out_path))
    config_lines[#config_lines + 1] = 'write-out = "%{http_code}"'
  end

  local config_path = os.tmpname()
  write_file(config_path, table.concat(config_lines, "\n"))

  local args = { "curl", "-sS" }
  if opts.stream then args[#args + 1] = "-N" end
  if opts.fail then args[#args + 1] = "-f" end
  args[#args + 1] = "-K"
  args[#args + 1] = shell_quote(config_path)

  local pipe = io.popen(table.concat(args, " "), "r")
  local output = pipe:read("*a")
  local ok = pipe:close()

  local body = output or ""
  local status
  if opts.capture_status then
    status = tonumber(output) or 0
    body = ""
    local out = io.open(out_path, "rb")
    if out then
      body = out:read("*a") or ""
      out:close()
    end
  end

  remove(config_path)
  remove(body_path)
  remove(out_path)
  return body, ok and true or false, status
end

return M
