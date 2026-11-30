local M = {}

-- Escapes a value for a curl config file. curl reads `-K` files where values
-- may be double-quoted; inside quotes it honors \\ \" \r \n \t \v escapes.
local function escape_config_value(value)
  return (tostring(value)
    :gsub("\\", "\\\\")
    :gsub('"', '\\"')
    :gsub("\r", "\\r")
    :gsub("\n", "\\n"))
end

local function write_file(path, content)
  local handle = assert(io.open(path, "wb"))
  handle:write(content)
  handle:close()
end

local function remove(path)
  if path then os.remove(path) end
end

-- Performs an HTTP request with curl.
--
-- Headers are written to a curl config file and passed with -K so that secrets
-- such as API keys never appear in a process command line. The request body is
-- written to a temporary file and passed with --data-binary @file.
--
-- opts:
--   url            required destination URL
--   method         request method (default "POST")
--   headers        array of { name, value } pairs
--   body           request body string (optional)
--   stream         adds -N for unbuffered streaming
--   fail           adds -f so curl exits non-zero on HTTP >= 400
--   capture_status writes the body to a file and returns the numeric status
--
-- Returns body (string), ok (boolean), status (number or nil).
function M.request(opts)
  local header_lines = {}
  for _, header in ipairs(opts.headers or {}) do
    header_lines[#header_lines + 1] = string.format('header = "%s: %s"',
      escape_config_value(header[1]), escape_config_value(header[2]))
  end
  local config_path = os.tmpname()
  write_file(config_path, table.concat(header_lines, "\n"))

  local body_path
  if opts.body ~= nil then
    body_path = os.tmpname()
    write_file(body_path, opts.body)
  end

  local out_path
  local args = { "curl", "-sS", "-K", string.format("%q", config_path) }
  if opts.stream then args[#args + 1] = "-N" end
  if opts.fail then args[#args + 1] = "-f" end
  args[#args + 1] = "-X"
  args[#args + 1] = opts.method or "POST"
  if opts.capture_status then
    out_path = os.tmpname()
    args[#args + 1] = "-o"
    args[#args + 1] = string.format("%q", out_path)
    args[#args + 1] = "-w"
    args[#args + 1] = '"%{http_code}"'
  end
  if body_path then
    args[#args + 1] = "--data-binary"
    args[#args + 1] = string.format("@%q", body_path)
  end
  args[#args + 1] = string.format("%q", opts.url)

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
