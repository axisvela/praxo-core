local js = require("praxo.contract04.json_strict")

local M = {}

M.CLEANUP_FAILED = "CONFIG_CLEANUP_FAILED"
M.CLEANUP_INCOMPLETE = "CONFIG_CLEANUP_INCOMPLETE"
M.PRIMARY_CODE = "CONFIG_BINDING_UNRESOLVED"

local function diag(code, path, message)
  return {
    stage = "binding",
    code = code,
    path = js.deep_copy(path or {}),
    message = message or "candidate resource cleanup did not complete successfully",
  }
end

local function lower_text(value)
  if type(value) == "string" then return value:lower() end
  if type(value) == "table" then
    return tostring(value.code or ""):lower() .. " " .. tostring(value.message or ""):lower()
      .. " " .. tostring(value.kind or ""):lower()
  end
  return ""
end

local function incomplete_reason(value)
  local text = lower_text(value)
  return text:find("timeout", 1, true) ~= nil
    or text:find("timed out", 1, true) ~= nil
    or text:find("deadline", 1, true) ~= nil
    or text:find("cancel", 1, true) ~= nil
    or text:find("incomplete", 1, true) ~= nil
end

local function positive_bound(value, fallback)
  if value == nil then return fallback end
  if type(value) ~= "number" or value ~= value or value <= 0 or value == math.huge then
    return nil
  end
  return value
end

local Lifetime = {}
Lifetime.__index = Lifetime

function M.new(options)
  options = options or {}
  local cleanup_timeout = positive_bound(options.cleanup_timeout, 1.0)
  local open_timeout = positive_bound(options.open_timeout, 5.0)
  if not cleanup_timeout or not open_timeout then return nil, "invalid candidate timeout bound" end
  local clock = type(options.clock) == "function" and options.clock or os.clock
  return setmetatable({
    cleanup_timeout = cleanup_timeout,
    open_timeout = open_timeout,
    clock = clock,
    cancelled = type(options.cancelled) == "function" and options.cancelled or nil,
    entries = {},
    leases = {},
    released = false,
    cleanup_diagnostics = nil,
  }, Lifetime)
end

function Lifetime:is_cancelled()
  if not self.cancelled then return false end
  local ok, result = pcall(self.cancelled)
  return ok and result == true
end

function Lifetime:has_entries()
  return #self.entries > 0
end

function Lifetime:own(path, close_fn)
  local entry = {
    path = js.deep_copy(path or {}),
    close = close_fn,
    attempted = false,
  }
  self.entries[#self.entries + 1] = entry
  return entry
end

local function make_ctx(self, timeout)
  local deadline = self.clock() + timeout
  local ctx = { timeout = timeout, deadline = deadline, budget = timeout }
  ctx.remaining = function() return math.max(0, deadline - self.clock()) end
  ctx.expired = function() return self.clock() >= deadline end
  ctx.cancelled = function() return self:is_cancelled() end
  return ctx
end

function Lifetime:_run_bounded_close(entry)
  if entry.attempted then return true, "ok" end
  entry.attempted = true
  local ctx = make_ctx(self, self.cleanup_timeout)
  local co = coroutine.create(entry.close)
  local res = { coroutine.resume(co, ctx) }
  local kind = nil
  if coroutine.status(co) ~= "dead" then
    entry.pending_co = co
    kind = "incomplete"
  elseif not res[1] then
    kind = incomplete_reason(res[2]) and "incomplete" or "failed"
  else
    local first, second = res[2], res[3]
    local failed = false
    local detail = second
    if first == false then
      failed = true
    elseif first == nil and second ~= nil then
      failed = true
    elseif type(first) == "table" and first.ok == false then
      failed = true
      detail = first.error or second or first
    end
    if failed then
      kind = incomplete_reason(detail) and "incomplete" or "failed"
    end
  end
  if kind == nil and (self.clock() > ctx.deadline or self:is_cancelled()) then
    kind = "incomplete"
  end
  return kind == nil, kind or "ok"
end

local function extract_closer(resource)
  if type(resource) == "function" then return resource end
  if type(resource) == "table" and type(resource.close) == "function" then
    local close_fn = resource.close
    return function(ctx) return close_fn(ctx) end
  end
  return nil
end

function Lifetime:_close_lease_resource(lease)
  lease.closing = true
  if lease.close_attempted then return true end
  if not lease.open_done then
    lease.close_pending = true
    return false, "incomplete"
  end
  lease.close_attempted = true
  if not lease.closer then return true end
  local fake_entry = {
    attempted = false,
    close = lease.closer,
  }
  local ok, kind = self:_run_bounded_close(fake_entry)
  lease.close_finished = ok
  return ok, kind
end

function Lifetime:resume_pending()
  for _, lease in ipairs(self.leases) do
    if lease.co and coroutine.status(lease.co) == "suspended" then
      self:_resume_open(lease)
    end
  end
end

function Lifetime:_resume_open(lease)
  local co = lease.co
  local res = { coroutine.resume(co, lease.ctx) }
  if coroutine.status(co) == "dead" then
    lease.open_done = true
    lease.co = nil
    if not res[1] then
      lease.open_err = res[2]
      local partial = type(res[2]) == "table" and res[2].partial_resource or nil
      if partial then
        lease.resource = partial
        lease.closer = extract_closer(partial)
      end
    else
      lease.resource = res[2]
      lease.open_err = res[3]
      lease.closer = extract_closer(res[2])
    end
    if lease.closing or self.released then
      self:_close_lease_resource(lease)
    end
  end
end

function Lifetime:open_transport(path, open_fn, open_timeout)
  if self.released or self:is_cancelled() then
    return false, diag("CONFIG_BINDING_UNRESOLVED", path, "candidate preparation was canceled")
  end
  if type(open_fn) ~= "function" then
    return false, diag("CONFIG_BINDING_UNRESOLVED", path, "candidate MCP transport preparation failed")
  end
  local timeout = positive_bound(open_timeout, self.open_timeout) or self.open_timeout
  local lease = {
    path = js.deep_copy(path or {}),
    open_done = false,
    closing = false,
    close_attempted = false,
    ctx = make_ctx(self, timeout),
  }
  lease.co = coroutine.create(open_fn)
  self.leases[#self.leases + 1] = lease
  self:own(lease.path, function() return self:_close_lease_resource(lease) end)
  self:_resume_open(lease)

  local expired = self.clock() > lease.ctx.deadline or self:is_cancelled()
  if not lease.open_done then
    lease.closing = true
    return false, diag("CONFIG_BINDING_UNRESOLVED", lease.path, "candidate MCP transport preparation failed")
  end
  if lease.open_err ~= nil or expired or lease.resource == nil or (lease.resource ~= nil and lease.closer == nil) then
    return false, diag("CONFIG_BINDING_UNRESOLVED", lease.path, "candidate MCP transport preparation failed")
  end
  return true, nil, lease
end

function Lifetime:release()
  if self.released then
    return js.deep_copy(self.cleanup_diagnostics or {})
  end
  self.released = true
  self.cleanup_diagnostics = {}
  for index = #self.entries, 1, -1 do
    local entry = self.entries[index]
    local ok, kind = self:_run_bounded_close(entry)
    if not ok then
      local code = kind == "incomplete" and M.CLEANUP_INCOMPLETE or M.CLEANUP_FAILED
      self.cleanup_diagnostics[#self.cleanup_diagnostics + 1] = diag(code, entry.path)
    end
  end
  return js.deep_copy(self.cleanup_diagnostics)
end

function Lifetime:attach(report)
  report.lifetime = self
  if #self.entries == 0 then return end
  local function release_fn() return self:release() end
  report.release = release_fn
  report.release_context = release_fn
  report.Release = release_fn
  report.ReleaseContext = release_fn
end

M.attach_lifetime = function(lifetime, report)
  lifetime:attach(report)
end

M.diagnostic = diag
M.bounded_call = function(lifetime, fn, args, timeout)
  local budget = positive_bound(timeout, lifetime.open_timeout) or lifetime.open_timeout
  local ctx = make_ctx(lifetime, budget)
  local co = coroutine.create(function() return fn(table.unpack(args or {})) end)
  local res = { coroutine.resume(co) }
  if coroutine.status(co) ~= "dead" then
    return "timeout", nil, co
  end
  if not res[1] then
    return "error", res[2], nil
  end
  if lifetime.clock() > ctx.deadline then
    return "timeout", res[2], nil
  end
  return "ok", res[2], res[3]
end

return M
