local json = require("praxo.json")
local js = require("praxo.contract04.json_strict")
local pattern = require("praxo.contract04.schema_pattern")

local M = {}

local function extend_path(path, part)
  local out = {}
  for index = 1, #path do out[index] = path[index] end
  out[#out + 1] = part
  return out
end

local function add_error(out, path, message)
  out[#out + 1] = {
    stage = "schema",
    code = "CONFIG_SCHEMA_INVALID",
    path = path,
    message = message or "schema constraint failed",
  }
end

local function is_finite_number(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function matches_type(kind, data)
  if kind == "object" then return js.is_object(data) end
  if kind == "array" then return js.is_array(data) end
  if kind == "string" then return type(data) == "string" end
  if kind == "boolean" then return type(data) == "boolean" end
  if kind == "null" then return json.is_null(data) end
  if kind == "number" then return is_finite_number(data) end
  if kind == "integer" then return is_finite_number(data) and math.floor(data) == data end
  return false
end

local function resolve_ref(ref, root)
  if type(ref) ~= "string" or ref:sub(1, 1) ~= "#" then return nil end
  local node = root
  if ref == "#" then return node end
  for part in ref:sub(2):gmatch("[^/]+") do
    part = part:gsub("~1", "/"):gsub("~0", "~")
    if type(node) ~= "table" then return nil end
    node = node[part] or node[tonumber(part)]
    if node == nil then return nil end
  end
  return node
end

local check_node

local function check_object(schema, data, root, path, out)
  local ok = true
  local start = #out
  if js.is_array(schema.required) then
    for _, name in ipairs(schema.required) do
      if type(name) == "string" and data[name] == nil then
        add_error(out, path, "required field missing")
      end
    end
  end
  if type(schema.properties) == "table" and not js.is_array(schema.properties) then
    for name, child in pairs(schema.properties) do
      if data[name] ~= nil then
        check_node(child, data[name], root, extend_path(path, name), out)
      end
    end
  end
  if schema.additionalProperties ~= nil and schema.additionalProperties ~= true then
    local properties = type(schema.properties) == "table" and schema.properties or {}
    for key, value in pairs(data) do
      if type(key) == "string" and properties[key] == nil then
        if schema.additionalProperties == false then
          add_error(out, path, "additional property is not allowed")
        elseif type(schema.additionalProperties) == "table" then
          check_node(schema.additionalProperties, value, root, extend_path(path, key), out)
        end
      end
    end
  end
  local count = 0
  for _ in pairs(data) do count = count + 1 end
  if type(schema.minProperties) == "number" and count < schema.minProperties then
    add_error(out, path, "minProperties failed")
  end
  if type(schema.maxProperties) == "number" and count > schema.maxProperties then
    add_error(out, path, "maxProperties failed")
  end
  return #out == start
end

local function check_array(schema, data, root, path, out)
  local start = #out
  if type(schema.items) == "table" then
    for index = 1, #data do
      check_node(schema.items, data[index], root, extend_path(path, index - 1), out)
    end
  elseif js.is_array(schema.items) then
    for index = 1, math.min(#data, #schema.items) do
      check_node(schema.items[index], data[index], root, extend_path(path, index - 1), out)
    end
  end
  if type(schema.minItems) == "number" and #data < schema.minItems then
    add_error(out, path, "minItems failed")
  end
  if type(schema.maxItems) == "number" and #data > schema.maxItems then
    add_error(out, path, "maxItems failed")
  end
  if schema.uniqueItems == true then
    for left = 1, #data do
      for right = left + 1, #data do
        if js.deep_equal(data[left], data[right]) then
          add_error(out, extend_path(path, right - 1), "duplicate array item")
          left = #data + 1
          break
        end
      end
    end
  end
  return #out == start
end

local function check_string(schema, data, path, out)
  local start = #out
  local length = utf8.len(data) or #data
  if type(schema.minLength) == "number" and length < schema.minLength then
    add_error(out, path, "minLength failed")
  end
  if type(schema.maxLength) == "number" and length > schema.maxLength then
    add_error(out, path, "maxLength failed")
  end
  if type(schema.pattern) == "string" and not pattern.match(schema.pattern, data) then
    add_error(out, path, "pattern failed")
  end
  if schema.format == "uri" and not data:match("^%a[%w+.-]*:") then
    add_error(out, path, "format uri failed")
  end
  return #out == start
end

local function check_number(schema, data, path, out)
  local start = #out
  if type(schema.minimum) == "number" and data < schema.minimum then
    add_error(out, path, "minimum failed")
  end
  if type(schema.maximum) == "number" and data > schema.maximum then
    add_error(out, path, "maximum failed")
  end
  if type(schema.exclusiveMinimum) == "number" and data <= schema.exclusiveMinimum then
    add_error(out, path, "exclusiveMinimum failed")
  end
  if type(schema.exclusiveMaximum) == "number" and data >= schema.exclusiveMaximum then
    add_error(out, path, "exclusiveMaximum failed")
  end
  return #out == start
end

local function check_combinators(schema, data, root, path, out)
  local start = #out
  if js.is_array(schema.allOf) then
    for _, sub in ipairs(schema.allOf) do
      check_node(sub, data, root, path, out)
    end
  end
  if js.is_array(schema.anyOf) then
    local matched = false
    for _, sub in ipairs(schema.anyOf) do
      if check_node(sub, data, root, path, {}) then matched = true end
    end
    if not matched then add_error(out, path, "anyOf failed") end
  end
  if js.is_array(schema.oneOf) then
    local count = 0
    for _, sub in ipairs(schema.oneOf) do
      if check_node(sub, data, root, path, {}) then count = count + 1 end
    end
    if count ~= 1 then add_error(out, path, "oneOf failed") end
  end
  if type(schema["not"]) == "table" then
    if check_node(schema["not"], data, root, path, {}) then
      add_error(out, path, "not failed")
    end
  end
  if type(schema["if"]) == "table" then
    if check_node(schema["if"], data, root, path, {}) then
      if type(schema["then"]) == "table" then
        check_node(schema["then"], data, root, path, out)
      end
    elseif type(schema["else"]) == "table" then
      check_node(schema["else"], data, root, path, out)
    end
  end
  return #out == start
end

check_node = function(schema, data, root, path, out)
  if schema == true then return true end
  if schema == false then
    add_error(out, path, "false schema")
    return false
  end
  if type(schema) ~= "table" then return true end
  local start = #out
  if type(schema["$ref"]) == "string" then
    local target = resolve_ref(schema["$ref"], root)
    if target then
      check_node(target, data, root, path, out)
    else
      add_error(out, path, "unresolved schema reference")
    end
  end
  if schema.type ~= nil then
    local type_ok = false
    if type(schema.type) == "string" then
      type_ok = matches_type(schema.type, data)
    elseif type(schema.type) == "table" then
      for _, kind in ipairs(schema.type) do
        if matches_type(kind, data) then type_ok = true end
      end
    end
    if not type_ok then
      add_error(out, path, "type mismatch")
      return false
    end
  end
  if schema.const ~= nil and not js.deep_equal(schema.const, data) then
    add_error(out, path, "const failed")
  end
  if type(schema.enum) == "table" then
    local found = false
    for _, item in ipairs(schema.enum) do
      if js.deep_equal(item, data) then found = true end
    end
    if not found then add_error(out, path, "enum failed") end
  end
  check_combinators(schema, data, root, path, out)
  if js.is_object(data) then check_object(schema, data, root, path, out) end
  if js.is_array(data) then check_array(schema, data, root, path, out) end
  if type(data) == "string" then check_string(schema, data, path, out) end
  if is_finite_number(data) then check_number(schema, data, path, out) end
  return #out == start
end

function M.validate(document, schema)
  local out = {}
  if type(schema) ~= "table" then return out end
  check_node(schema, document, schema, {}, out)
  return out
end

function M.is_valid(document, schema)
  return #M.validate(document, schema) == 0
end

M.is_object = js.is_object
M.is_array = js.is_array

return M
