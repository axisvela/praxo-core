local json = require("praxo.json")

local M = {}

M.MAX_INPUT_BYTES = 1048576
local MAX_DEPTH = 128

local function fail(code, message)
  error({ code = code, message = message or code, _config_error = true }, 0)
end

local function pure_sequence(value)
  local count, max_index = 0, 0
  for key in pairs(value) do
    if type(key) ~= "number" or math.type(key) ~= "integer" or key < 1 then
      return false
    end
    count = count + 1
    if key > max_index then max_index = key end
  end
  return count > 0 and count == max_index
end

function M.is_array(value)
  if type(value) ~= "table" or json.is_null(value) then return false end
  return json.is_array(value) or pure_sequence(value)
end

function M.is_object(value)
  return type(value) == "table" and not json.is_null(value) and not M.is_array(value)
end

function M.deep_equal(left, right)
  if json.is_null(left) or json.is_null(right) then
    return json.is_null(left) and json.is_null(right)
  end
  if type(left) ~= type(right) then return false end
  if type(left) ~= "table" then return left == right end
  local left_array = M.is_array(left)
  if left_array ~= M.is_array(right) then return false end
  if left_array then
    if #left ~= #right then return false end
    for index = 1, #left do
      if not M.deep_equal(left[index], right[index]) then return false end
    end
    return true
  end
  for key, value in pairs(left) do
    if not M.deep_equal(value, right[key]) then return false end
  end
  for key in pairs(right) do
    if left[key] == nil then return false end
  end
  return true
end

function M.deep_copy(value)
  if json.is_null(value) then return json.null end
  if type(value) ~= "table" then return value end
  local out = {}
  if M.is_array(value) then
    for index = 1, #value do out[index] = M.deep_copy(value[index]) end
    return json.array(out)
  end
  for key, item in pairs(value) do out[key] = M.deep_copy(item) end
  return out
end

local Parser = {}
Parser.__index = Parser

local function is_space(byte)
  return byte == 32 or byte == 9 or byte == 10 or byte == 13
end

function Parser:skip_space()
  while self.pos <= self.len and is_space(self.text:byte(self.pos)) do
    self.pos = self.pos + 1
  end
end

local function hex4(text, pos)
  local chunk = text:sub(pos, pos + 3)
  if #chunk ~= 4 or not chunk:match("^%x%x%x%x$") then
    fail("CONFIG_JSON_INVALID", "invalid unicode escape")
  end
  return tonumber(chunk, 16)
end

function Parser:parse_string()
  self.pos = self.pos + 1
  local out = {}
  while true do
    if self.pos > self.len then
      fail("CONFIG_JSON_INVALID", "unterminated string")
    end
    local byte = self.text:byte(self.pos)
    if byte == 34 then
      self.pos = self.pos + 1
      return table.concat(out)
    elseif byte == 92 then
      local esc = self.text:sub(self.pos + 1, self.pos + 1)
      if esc == '"' or esc == "\\" or esc == "/" then
        out[#out + 1] = esc
        self.pos = self.pos + 2
      elseif esc == "b" then
        out[#out + 1] = "\b"
        self.pos = self.pos + 2
      elseif esc == "f" then
        out[#out + 1] = "\f"
        self.pos = self.pos + 2
      elseif esc == "n" then
        out[#out + 1] = "\n"
        self.pos = self.pos + 2
      elseif esc == "r" then
        out[#out + 1] = "\r"
        self.pos = self.pos + 2
      elseif esc == "t" then
        out[#out + 1] = "\t"
        self.pos = self.pos + 2
      elseif esc == "u" then
        local code = hex4(self.text, self.pos + 2)
        self.pos = self.pos + 6
        if code >= 0xD800 and code <= 0xDBFF then
          if self.text:sub(self.pos, self.pos + 1) ~= "\\u" then
            fail("CONFIG_JSON_INVALID", "unpaired surrogate")
          end
          local low = hex4(self.text, self.pos + 2)
          if low < 0xDC00 or low > 0xDFFF then
            fail("CONFIG_JSON_INVALID", "unpaired surrogate")
          end
          self.pos = self.pos + 6
          code = 0x10000 + (code - 0xD800) * 1024 + (low - 0xDC00)
        elseif code >= 0xDC00 and code <= 0xDFFF then
          fail("CONFIG_JSON_INVALID", "unpaired surrogate")
        end
        out[#out + 1] = utf8.char(code)
      else
        fail("CONFIG_JSON_INVALID", "invalid string escape")
      end
    elseif byte < 32 then
      fail("CONFIG_JSON_INVALID", "unescaped control character")
    else
      out[#out + 1] = string.char(byte)
      self.pos = self.pos + 1
    end
  end
end

function Parser:parse_number()
  local start = self.pos
  if self.text:sub(self.pos, self.pos) == "-" then self.pos = self.pos + 1 end
  local first = self.text:sub(self.pos, self.pos)
  if first == "0" then
    self.pos = self.pos + 1
  elseif first:match("^[1-9]$") then
    self.pos = self.pos + 1
    while self.pos <= self.len and self.text:sub(self.pos, self.pos):match("^%d$") do
      self.pos = self.pos + 1
    end
  else
    fail("CONFIG_JSON_INVALID", "invalid number")
  end
  if self.text:sub(self.pos, self.pos) == "." then
    self.pos = self.pos + 1
    if not self.text:sub(self.pos, self.pos):match("^%d$") then
      fail("CONFIG_JSON_INVALID", "invalid fraction")
    end
    while self.pos <= self.len and self.text:sub(self.pos, self.pos):match("^%d$") do
      self.pos = self.pos + 1
    end
  end
  local e = self.text:sub(self.pos, self.pos)
  if e == "e" or e == "E" then
    self.pos = self.pos + 1
    local sign = self.text:sub(self.pos, self.pos)
    if sign == "+" or sign == "-" then self.pos = self.pos + 1 end
    if not self.text:sub(self.pos, self.pos):match("^%d$") then
      fail("CONFIG_JSON_INVALID", "invalid exponent")
    end
    while self.pos <= self.len and self.text:sub(self.pos, self.pos):match("^%d$") do
      self.pos = self.pos + 1
    end
  end
  local value = tonumber(self.text:sub(start, self.pos - 1))
  if value == nil or value ~= value or value == math.huge or value == -math.huge then
    fail("CONFIG_JSON_INVALID", "non-finite number")
  end
  return value
end

function Parser:parse_object(depth)
  if depth > MAX_DEPTH then fail("CONFIG_JSON_INVALID", "maximum depth exceeded") end
  self.pos = self.pos + 1
  local out, seen = {}, {}
  self:skip_space()
  if self.text:sub(self.pos, self.pos) == "}" then
    self.pos = self.pos + 1
    return out
  end
  while true do
    self:skip_space()
    if self.text:sub(self.pos, self.pos) ~= '"' then
      fail("CONFIG_JSON_INVALID", "expected object key")
    end
    local key = self:parse_string()
    if seen[key] then fail("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key") end
    seen[key] = true
    self:skip_space()
    if self.text:sub(self.pos, self.pos) ~= ":" then
      fail("CONFIG_JSON_INVALID", "expected colon")
    end
    self.pos = self.pos + 1
    out[key] = self:parse_value(depth + 1)
    self:skip_space()
    local sep = self.text:sub(self.pos, self.pos)
    self.pos = self.pos + 1
    if sep == "}" then return out end
    if sep ~= "," then fail("CONFIG_JSON_INVALID", "expected comma or object end") end
  end
end

function Parser:parse_array(depth)
  if depth > MAX_DEPTH then fail("CONFIG_JSON_INVALID", "maximum depth exceeded") end
  self.pos = self.pos + 1
  local out = json.array()
  self:skip_space()
  if self.text:sub(self.pos, self.pos) == "]" then
    self.pos = self.pos + 1
    return out
  end
  while true do
    out[#out + 1] = self:parse_value(depth + 1)
    self:skip_space()
    local sep = self.text:sub(self.pos, self.pos)
    self.pos = self.pos + 1
    if sep == "]" then return out end
    if sep ~= "," then fail("CONFIG_JSON_INVALID", "expected comma or array end") end
  end
end

function Parser:parse_value(depth)
  self:skip_space()
  local ch = self.text:sub(self.pos, self.pos)
  if ch == "{" then return self:parse_object(depth) end
  if ch == "[" then return self:parse_array(depth) end
  if ch == '"' then return self:parse_string() end
  if self.text:sub(self.pos, self.pos + 3) == "null" then
    self.pos = self.pos + 4
    return json.null
  end
  if self.text:sub(self.pos, self.pos + 3) == "true" then
    self.pos = self.pos + 4
    return true
  end
  if self.text:sub(self.pos, self.pos + 4) == "false" then
    self.pos = self.pos + 5
    return false
  end
  if ch == "N" or ch == "I" or self.text:sub(self.pos, self.pos + 8) == "-Infinity" then
    fail("CONFIG_JSON_INVALID", "non-finite literal is not allowed")
  end
  return self:parse_number()
end

function M.parse_any(text)
  if type(text) ~= "string" then fail("CONFIG_JSON_INVALID", "input must be a string") end
  if #text > M.MAX_INPUT_BYTES then fail("CONFIG_JSON_TOO_LARGE", "input exceeds byte limit") end
  if utf8.len(text) == nil then fail("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8") end
  local parser = setmetatable({ text = text, pos = 1, len = #text }, Parser)
  parser:skip_space()
  local value = parser:parse_value(1)
  parser:skip_space()
  if parser.pos <= parser.len then
    fail("CONFIG_JSON_TRAILING", "trailing data after JSON value")
  end
  return value
end

function M.parse(text)
  local value = M.parse_any(text)
  if not M.is_object(value) then
    fail("CONFIG_JSON_NOT_OBJECT", "top-level JSON value must be an object")
  end
  return value
end

function M.try_parse(text)
  local ok, result = pcall(M.parse, text)
  if ok then return result, nil end
  if type(result) == "table" and result.code then return nil, result.code end
  return nil, "CONFIG_JSON_INVALID"
end

return M
