local M = {}

function M.raise(code, message, operation)
  error({ code = code, message = message, operation = operation, _praxo_error = true })
end

function M.code(error_value)
  if type(error_value) == "table" and error_value.code then
    return error_value.code
  end
  return ""
end

function M.attach_secondary(primary, secondary)
  if secondary == nil or secondary == primary then return primary end
  if type(primary) ~= "table" then return primary end
  local list = primary.secondary_errors
  if type(list) ~= "table" then
    list = {}
    primary.secondary_errors = list
  end
  for _, existing in ipairs(list) do
    if existing == secondary then return primary end
  end
  list[#list + 1] = secondary
  return primary
end

function M.secondary_errors(error_value)
  if type(error_value) == "table" and type(error_value.secondary_errors) == "table" then
    local out = {}
    for index, item in ipairs(error_value.secondary_errors) do
      out[index] = item
    end
    return out
  end
  return {}
end

return M
