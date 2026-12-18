local http = require("praxo.adapters.http")

local function check(condition, message)
  if not condition then error(message) end
end

local function run(name, fn)
  local ok, failure = pcall(fn)
  if not ok then error("lua http test: " .. name .. ": " .. tostring(failure), 0) end
  print("lua http test: " .. name)
end

local function contains(text, needle)
  return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

local function make_handle(options)
  options = options or {}
  local handle = { writes = {}, closed = 0 }
  function handle:write(content)
    if options.write_throw then error(options.write_throw) end
    if options.write_error then return nil, options.write_error end
    self.writes[#self.writes + 1] = content
    return self
  end
  function handle:read(_limit)
    if options.read_throw then error(options.read_throw) end
    if options.read_error then return nil, options.read_error end
    return options.read_value
  end
  function handle:close()
    self.closed = self.closed + 1
    if options.close_throw then error(options.close_throw) end
    if options.close_error then return nil, options.close_error end
    return true
  end
  return handle
end

local function install_fakes(spec)
  spec = spec or {}
  local names = spec.temp_names
    or { "praxo-http-body.tmp", "praxo-http-out.tmp", "praxo-http-config.tmp" }
  local state = {
    temp_paths = {},
    removed = {},
    opens = {},
    commands = {},
    handles = {},
    tmp_calls = 0,
    pipe = nil,
  }
  local fakes = {}
  fakes["os.tmpname"] = function()
    if spec.tmpname_throw then error(spec.tmpname_throw) end
    if spec.tmpname_error then return nil, spec.tmpname_error end
    state.tmp_calls = state.tmp_calls + 1
    local path = names[state.tmp_calls]
    if path == nil then error("unexpected os.tmpname call " .. state.tmp_calls) end
    state.temp_paths[#state.temp_paths + 1] = path
    return path
  end
  fakes["os.remove"] = function(path)
    state.removed[#state.removed + 1] = path
    if spec.remove_error and spec.remove_error(path) then
      error("remove failed")
    end
    return true
  end
  fakes["io.open"] = function(path, mode)
    state.opens[#state.opens + 1] = { path = path, mode = mode }
    if spec.open then
      local handled, result, open_error =
        pcall(spec.open, path, mode, state, #state.opens)
      if not handled then error(result) end
      if result ~= nil or open_error ~= nil then return result, open_error end
    end
    if mode == "wb" then
      local options = spec.write_handle and spec.write_handle(path, state) or {}
      local handle = make_handle(options)
      state.handles[path] = handle
      state.last_write_handle = handle
      return handle
    end
    if mode == "rb" then
      local options = spec.read_handle and spec.read_handle(path, state)
        or { read_value = spec.out_body }
      local handle = make_handle(options)
      state.handles[path] = handle
      state.last_read_handle = handle
      return handle
    end
    error("unexpected io.open mode " .. tostring(mode))
  end
  fakes["io.popen"] = function(command, mode)
    state.commands[#state.commands + 1] = { command = command, mode = mode }
    if spec.popen then
      local result, popen_error = spec.popen(command, mode, state)
      return result, popen_error
    end
    local options = spec.pipe or {}
    local pipe = { closed = 0, read_calls = 0 }
    function pipe:read(limit)
      self.read_calls = self.read_calls + 1
      if options.read_throw then error(options.read_throw) end
      if options.read_error then return nil, options.read_error end
      if options.read_hook then return options.read_hook(limit, state) end
      return options.read_value
    end
    function pipe:close()
      self.closed = self.closed + 1
      if options.close_throw then error(options.close_throw) end
      if options.close_error then return nil, options.close_error, 7 end
      return true
    end
    state.pipe = pipe
    return pipe
  end
  return state, fakes
end

local function with_fakes(spec, fn)
  local state, fakes = install_fakes(spec)
  local saved = {}
  for key, fake in pairs(fakes) do
    local namespace, name = key:match("^([^.]+)%.(.+)$")
    local target = _G[namespace]
    saved[#saved + 1] = { target = target, name = name, original = target[name] }
    target[name] = fake
  end
  local results = table.pack(xpcall(function() return fn(state) end, debug.traceback))
  for index = #saved, 1, -1 do
    saved[index].target[saved[index].name] = saved[index].original
  end
  if not results[1] then error(results[2], 0) end
  return table.unpack(results, 2, results.n)
end

local function check_cleaned(state)
  local seen = {}
  for _, path in ipairs(state.removed) do seen[path] = true end
  for _, path in ipairs(state.temp_paths) do
    check(seen[path], "temporary file not removed: " .. tostring(path))
  end
end

local function expect_error(spec, opts, needle)
  local ok, failure = with_fakes(spec, function(state)
    local call_ok, err = pcall(http.request, opts)
    check_cleaned(state)
    return call_ok, err
  end)
  check(not ok, needle)
  check(contains(failure, needle), "unexpected error: " .. tostring(failure))
end


return {
  http = http,
  check = check,
  run = run,
  contains = contains,
  with_fakes = with_fakes,
  expect_error = expect_error,
  check_cleaned = check_cleaned,
}
