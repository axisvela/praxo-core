local M = {}

local function pred_match(pred, byte)
  if pred == "d" then return byte >= 48 and byte <= 57 end
  if pred == "D" then return not (byte >= 48 and byte <= 57) end
  if pred == "w" then
    return (byte >= 48 and byte <= 57) or (byte >= 65 and byte <= 90)
      or (byte >= 97 and byte <= 122) or byte == 95
  end
  if pred == "W" then
    return not ((byte >= 48 and byte <= 57) or (byte >= 65 and byte <= 90)
      or (byte >= 97 and byte <= 122) or byte == 95)
  end
  if pred == "s" then
    return byte == 32 or byte == 9 or byte == 10 or byte == 11 or byte == 12 or byte == 13
  end
  if pred == "S" then
    return not (byte == 32 or byte == 9 or byte == 10 or byte == 11 or byte == 12 or byte == 13)
  end
  return false
end

local function escape_char(text, pos)
  local ch = text:sub(pos, pos)
  if ch == "n" then return { kind = "char", ch = 10 }, pos + 1 end
  if ch == "r" then return { kind = "char", ch = 13 }, pos + 1 end
  if ch == "t" then return { kind = "char", ch = 9 }, pos + 1 end
  if ch == "f" then return { kind = "char", ch = 12 }, pos + 1 end
  if ch == "v" then return { kind = "char", ch = 11 }, pos + 1 end
  if ch == "d" or ch == "D" or ch == "w" or ch == "W" or ch == "s" or ch == "S" then
    return { kind = "pred", pred = ch }, pos + 1
  end
  return { kind = "char", ch = ch:byte() }, pos + 1
end

local parse_alt

local function parse_class(text, pos)
  pos = pos + 1
  local node = { kind = "class", negate = false, items = {} }
  if text:sub(pos, pos) == "^" then
    node.negate = true
    pos = pos + 1
  end
  local first = true
  while pos <= #text do
    local ch = text:sub(pos, pos)
    if ch == "]" and not first then
      return node, pos + 1
    end
    first = false
    local item, next_pos
    if ch == "\\" then
      item, next_pos = escape_char(text, pos + 1)
    else
      item = { kind = "char", ch = ch:byte() }
      next_pos = pos + 1
    end
    if item.kind == "char" and text:sub(next_pos, next_pos) == "-"
        and text:sub(next_pos + 1, next_pos + 1) ~= "" and text:sub(next_pos + 1, next_pos + 1) ~= "]" then
      local hi_node, after_hi
      if text:sub(next_pos + 1, next_pos + 1) == "\\" then
        hi_node, after_hi = escape_char(text, next_pos + 2)
      else
        hi_node = { kind = "char", ch = text:byte(next_pos + 1) }
        after_hi = next_pos + 2
      end
      node.items[#node.items + 1] = { lo = item.ch, hi = hi_node.ch }
      pos = after_hi
    elseif item.kind == "pred" then
      node.items[#node.items + 1] = { pred = item.pred }
      pos = next_pos
    else
      node.items[#node.items + 1] = { ch = item.ch }
      pos = next_pos
    end
  end
  error("unterminated character class", 0)
end

local function parse_atom(text, pos, depth)
  if depth > 32 then error("pattern nesting too deep", 0) end
  local ch = text:sub(pos, pos)
  if ch == "(" then
    pos = pos + 1
    if text:sub(pos, pos + 1) == "?:" then pos = pos + 2 end
    local alt, next_pos = parse_alt(text, pos, depth + 1)
    if text:sub(next_pos, next_pos) ~= ")" then error("unclosed group", 0) end
    return { kind = "group", alt = alt }, next_pos + 1
  elseif ch == "[" then
    return parse_class(text, pos)
  elseif ch == "." then
    return { kind = "any" }, pos + 1
  elseif ch == "^" then
    return { kind = "start" }, pos + 1
  elseif ch == "$" then
    return { kind = "end" }, pos + 1
  elseif ch == "\\" then
    return escape_char(text, pos + 1)
  end
  return { kind = "char", ch = ch:byte() }, pos + 1
end

local function parse_seq(text, pos, depth)
  local items = {}
  while pos <= #text do
    local ch = text:sub(pos, pos)
    if ch == ")" or ch == "|" then break end
    local node, next_pos = parse_atom(text, pos, depth)
    node.min, node.max = 1, 1
    local q = text:sub(next_pos, next_pos)
    if q == "*" then
      node.min, node.max = 0, math.huge
      next_pos = next_pos + 1
    elseif q == "+" then
      node.min, node.max = 1, math.huge
      next_pos = next_pos + 1
    elseif q == "?" then
      node.min, node.max = 0, 1
      next_pos = next_pos + 1
    elseif q == "{" then
      local _, close_end = text:find("^%{%s*(%d+)%s*(,?%s*%d*)%s*%}", next_pos)
      if not close_end then error("invalid counted quantifier", 0) end
      local raw = text:sub(next_pos, close_end):gsub("[%{%}%s]", "")
      local lo_s, hi_s = raw:match("^(%d+),(.*)$")
      local lo_only = raw:match("^(%d+)$")
      node.min = tonumber(lo_s or lo_only)
      if lo_s then node.max = (hi_s == "" and math.huge) or tonumber(hi_s) else node.max = node.min end
      if node.max < node.min then error("inverted quantifier range", 0) end
      next_pos = close_end + 1
    end
    items[#items + 1] = node
    pos = next_pos
  end
  return { kind = "seq", items = items }, pos
end

parse_alt = function(text, pos, depth)
  local branches = {}
  local seq, next_pos = parse_seq(text, pos, depth)
  branches[#branches + 1] = seq
  while text:sub(next_pos, next_pos) == "|" do
    seq, next_pos = parse_seq(text, next_pos + 1, depth)
    branches[#branches + 1] = seq
  end
  return { kind = "alt", branches = branches }, next_pos
end

local function compile(pattern)
  local ast, pos = parse_alt(pattern, 1, 0)
  if pos <= #pattern then error("trailing pattern tokens", 0) end
  return ast
end

local function class_match(node, byte)
  local hit = false
  for _, item in ipairs(node.items) do
    if item.pred then
      if pred_match(item.pred, byte) then hit = true break end
    elseif item.lo then
      if byte >= item.lo and byte <= item.hi then hit = true break end
    elseif byte == item.ch then
      hit = true
      break
    end
  end
  if node.negate then return not hit end
  return hit
end

local match_seq_cps
local steps_left = 0

local function match_atom_positions(node, str, pos)
  local kind = node.kind
  if kind == "start" then
    return pos == 1 and { pos } or {}
  elseif kind == "end" then
    return pos == #str + 1 and { pos } or {}
  elseif kind == "char" then
    return str:byte(pos) == node.ch and { pos + 1 } or {}
  elseif kind == "any" then
    local b = str:byte(pos)
    return (b ~= nil and b ~= 10 and b ~= 13) and { pos + 1 } or {}
  elseif kind == "pred" then
    local b = str:byte(pos)
    return (b ~= nil and pred_match(node.pred, b)) and { pos + 1 } or {}
  elseif kind == "class" then
    local b = str:byte(pos)
    return (b ~= nil and class_match(node, b)) and { pos + 1 } or {}
  elseif kind == "group" then
    local ends = {}
    local seen = {}
    for _, branch in ipairs(node.alt.branches) do
      match_seq_cps(branch.items, 1, str, pos, function(p)
        if not seen[p] then
          seen[p] = true
          ends[#ends + 1] = p
        end
        return false
      end)
    end
    table.sort(ends, function(a, b) return a > b end)
    return ends
  end
  return {}
end

local function match_repeat(node, min_count, max_count, count, str, pos, cont)
  steps_left = steps_left - 1
  if steps_left <= 0 then return false end
  if count < max_count then
    local ends = match_atom_positions(node, str, pos)
    for _, next_pos in ipairs(ends) do
      if next_pos > pos then
        if match_repeat(node, min_count, max_count, count + 1, str, next_pos, cont) then
          return true
        end
      end
    end
  end
  if count >= min_count then
    return cont(pos) and true or false
  end
  return false
end

match_seq_cps = function(items, idx, str, pos, cont)
  if idx > #items then return cont(pos) and true or false end
  local node = items[idx]
  local function rest(rest_pos)
    return match_seq_cps(items, idx + 1, str, rest_pos, cont)
  end
  if node.min == 1 and node.max == 1 then
    local ends = match_atom_positions(node, str, pos)
    for _, next_pos in ipairs(ends) do
      if rest(next_pos) then return true end
    end
    return false
  end
  return match_repeat(node, node.min, node.max, 0, str, pos, rest)
end

local cache = {}

function M.match(pattern, value)
  if type(pattern) ~= "string" or type(value) ~= "string" then return false end
  local ast = cache[pattern]
  if ast == nil then
    local ok, compiled = pcall(compile, pattern)
    ast = ok and compiled or false
    cache[pattern] = ast
  end
  if not ast then return false end
  steps_left = 50000 + #value * 32
  local accept = function() return true end
  for start = 1, #value + 1 do
    for _, branch in ipairs(ast.branches) do
      if match_seq_cps(branch.items, 1, value, start, accept) then return true end
    end
  end
  return false
end

return M
