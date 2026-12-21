local M = {}

local DEFAULT_RESPONSE_LIMIT = 16 * 1024 * 1024
local STREAM_RESPONSE_LIMIT = 64 * 1024 * 1024
local DEFAULT_CONNECT_TIMEOUT = 10
local DEFAULT_MAX_TIME = 60

local function escape_config_value(value)
  local text = tostring(value)
  if text:find("%c") then
    error("http: invalid control character")
  end
  return (text
    :gsub("\\", "\\\\")
    :gsub('"', '\\"'))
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

local function timeout_text(value, default, name)
  if value == nil then value = default end
  if type(value) ~= "number" or value ~= value or value <= 0
      or value == math.huge then
    error("http: invalid " .. name)
  end
  local text = string.format("%.3f", value)
  if tonumber(text) == nil or tonumber(text) <= 0 then
    error("http: invalid " .. name)
  end
  return (text:gsub("0+$", ""):gsub("%.$", ""))
end

local function write_file(path, content)
  local handle, open_error = io.open(path, "wb")
  if not handle then
    error("http: cannot open temporary file: " .. tostring(open_error))
  end
  local write_ok, write_result, write_error = pcall(handle.write, handle, content)
  if not write_ok then
    pcall(handle.close, handle)
    error("http: cannot write temporary file: " .. tostring(write_result))
  end
  if not write_result then
    pcall(handle.close, handle)
    error("http: cannot write temporary file: " .. tostring(write_error or "write failed"))
  end
  local close_ok, close_result, close_error = pcall(handle.close, handle)
  if not close_ok then
    error("http: cannot close temporary file: " .. tostring(close_result))
  end
  if not close_result then
    error("http: cannot close temporary file: " .. tostring(close_error or "close failed"))
  end
end

local function read_file(path, max_bytes)
  local handle, open_error = io.open(path, "rb")
  if not handle then
    error("http: cannot open response file: " .. tostring(open_error))
  end
  local read_ok, content, read_error = pcall(handle.read, handle, max_bytes + 1)
  if not read_ok then
    pcall(handle.close, handle)
    error("http: cannot read response file: " .. tostring(content))
  end
  if content == nil and read_error ~= nil then
    pcall(handle.close, handle)
    error("http: cannot read response file: " .. tostring(read_error))
  end
  local close_ok, close_result, close_error = pcall(handle.close, handle)
  if not close_ok then
    error("http: cannot close response file: " .. tostring(close_result))
  end
  if not close_result then
    error("http: cannot close response file: " .. tostring(close_error or "close failed"))
  end
  return content or ""
end

local function remove_all(paths)
  for _, path in ipairs(paths) do
    pcall(os.remove, path)
  end
end

function M.request(opts)
  if type(opts) ~= "table" then error("http: options required") end
  local method = opts.method or "POST"
  if type(method) ~= "string" or not method:match("^[A-Za-z]+$") then
    error("http: invalid request method")
  end
  local max_bytes = opts.max_bytes
  if max_bytes == nil then
    max_bytes = opts.stream and STREAM_RESPONSE_LIMIT or DEFAULT_RESPONSE_LIMIT
  end
  if type(max_bytes) ~= "number" or max_bytes < 1
      or max_bytes ~= math.floor(max_bytes) then
    error("http: invalid response size limit")
  end
  local on_line = opts.on_line
  if on_line ~= nil and type(on_line) ~= "function" then
    error("http: invalid line callback")
  end
  if on_line ~= nil and opts.capture_status then
    error("http: line callback cannot be combined with capture_status")
  end
  local connect_timeout = timeout_text(
    opts.connect_timeout, DEFAULT_CONNECT_TIMEOUT, "connect_timeout")
  local max_time = timeout_text(opts.max_time, DEFAULT_MAX_TIME, "max_time")

  local config_lines = {}
  for _, header in ipairs(opts.headers or {}) do
    config_lines[#config_lines + 1] = string.format('header = "%s: %s"',
      escape_config_value(header[1]), escape_config_value(header[2]))
  end
  config_lines[#config_lines + 1] =
    string.format('url = "%s"', escape_config_value(opts.url))
  config_lines[#config_lines + 1] =
    string.format('request = "%s"', method)

  local temp_paths = {}
  local function create_temp()
    local path, temp_error = os.tmpname()
    if type(path) ~= "string" or path == "" then
      error("http: cannot create temporary path: " .. tostring(temp_error))
    end
    temp_paths[#temp_paths + 1] = path
    return path
  end

  local function execute()
    local body_path
    if opts.body ~= nil then
      body_path = create_temp()
      write_file(body_path, opts.body)
      config_lines[#config_lines + 1] =
        string.format('data-binary = "@%s"', escape_config_value(body_path))
    end

    local out_path
    if opts.capture_status then
      out_path = create_temp()
      config_lines[#config_lines + 1] =
        string.format('output = "%s"', escape_config_value(out_path))
      config_lines[#config_lines + 1] = 'write-out = "%{http_code}"'
    end

    local config_path = create_temp()
    write_file(config_path, table.concat(config_lines, "\n"))

    local args = {
      "curl", "-q", "-sS",
      "--connect-timeout", connect_timeout,
      "--max-time", max_time,
      "--max-filesize", tostring(max_bytes),
    }
    if opts.stream then args[#args + 1] = "-N" end
    if opts.fail then args[#args + 1] = "-f" end
    args[#args + 1] = "-K"
    args[#args + 1] = shell_quote(config_path)

    local pipe, popen_error = io.popen(table.concat(args, " "), "r")
    if not pipe then
      error("http: cannot start curl: " .. tostring(popen_error))
    end
    if on_line then
      local lines = {}
      local total_bytes = 0
      local oversized = false
      local read_failure = nil
      local callback_failure = nil
      while true do
        local read_ok, line, read_error = pcall(pipe.read, pipe, "*l")
        if not read_ok then
          read_failure = tostring(line)
          break
        end
        if line == nil then
          if read_error ~= nil then read_failure = tostring(read_error) end
          break
        end
        total_bytes = total_bytes + #line + 1
        if total_bytes > max_bytes then
          oversized = true
          break
        end
        lines[#lines + 1] = line
        local callback_ok, callback_error = pcall(on_line, line)
        if not callback_ok then
          callback_failure = tostring(callback_error)
          break
        end
      end
      local closed, close_result = pcall(pipe.close, pipe)
      if read_failure then
        error("http: cannot read curl output: " .. read_failure, 0)
      end
      if callback_failure then
        error("http: line callback failed: " .. callback_failure, 0)
      end
      if not closed then
        error("http: cannot close curl process: " .. tostring(close_result), 0)
      end
      local output = table.concat(lines, "\n")
      local ok = close_result and true or false
      if oversized then
        ok = false
        output = ""
      end
      return output, ok and true or false, status
    end
    local read_ok, output, read_error = pcall(pipe.read, pipe, max_bytes + 1)
    local closed, close_result = pcall(pipe.close, pipe)
    if not read_ok then
      error("http: cannot read curl output: " .. tostring(output))
    end
    if not closed then
      error("http: cannot close curl process: " .. tostring(close_result))
    end
    if output == nil and read_error ~= nil then
      error("http: cannot read curl output: " .. tostring(read_error))
    end
    output = output or ""
    local oversized = #output > max_bytes
    local ok = close_result and true or false
    if oversized then
      ok = false
      output = ""
    end

    local body = output or ""
    local status
    if opts.capture_status then
      status = tonumber(output) or 0
      body = ""
      local out_ok, out_body = pcall(read_file, out_path, max_bytes)
      if not out_ok then
        if ok then error(out_body, 0) end
        out_body = ""
      end
      body = out_body
      if #body > max_bytes then
        body = ""
        ok = false
      end
    end
    return body, ok and true or false, status
  end

  local completed, body, ok, status = pcall(execute)
  remove_all(temp_paths)
  if not completed then error(body, 0) end
  return body, ok, status
end

return M
