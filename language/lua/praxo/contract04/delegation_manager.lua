local errors = require("praxo.errors")
local models = require("praxo.models")
local input = require("praxo.contract04.delegation_input")

local M = {}

M.STATUS_QUEUED = "queued"
M.STATUS_RUNNING = "running"
M.STATUS_COMPLETED = "completed"
M.STATUS_FAILED = "failed"
M.STATUS_CANCELED = "canceled"

local Manager = {}
Manager.__index = Manager

local Handle = {}
Handle.__index = Handle

local function new_handle(manager, node, id)
  return setmetatable({ manager = manager, node = node, id = id }, Handle)
end

function M.new(root, options)
  options = options or {}
  local workers = options.workers
  if workers == nil then workers = 4 end
  local capacity = options.capacity
  if capacity == nil then capacity = 64 end
  if type(root) ~= "table" or root.depth ~= 0 or root.parent ~= nil then
    input.raise("input-denied", "manager root must be a root node")
  end
  if type(workers) ~= "number" or math.type(workers) ~= "integer" or workers < 1 or workers > 1024
      or type(capacity) ~= "number" or math.type(capacity) ~= "integer"
      or capacity < 1 or capacity > 65536 then
    input.raise("input-denied", "invalid worker or queue capacity")
  end
  if options.runner ~= nil and (type(options.runner) ~= "table" or type(options.runner.run) ~= "function") then
    input.raise("input-denied", "runner must provide run")
  end
  local self = setmetatable({}, Manager)
  self.root_node = root
  self.workers = workers
  self.capacity = capacity
  self.runner = options.runner
  self.before_claim = options.before_claim
  self.queue = {}
  self.tasks = {}
  self.handles = {}
  self.sequence = 0
  self.closed = false
  self.active = 0
  self.root_handle = new_handle(self, root, "root")
  return self
end

function Manager:root()
  return self.root_handle
end

function Manager:owns_locked(handle)
  if type(handle) ~= "table" or getmetatable(handle) ~= Handle or handle.manager ~= self then
    return false
  end
  if handle == self.root_handle then return true end
  local known = self.handles[handle.id]
  return known ~= nil and known == handle
end

function Manager:owns(handle)
  return self:owns_locked(handle)
end

function Manager:timestamp()
  return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

function Manager:launch(parent, prompt, scope, additional_policy)
  if not self:owns_locked(parent) then
    input.raise("parent-denied", "unknown or foreign parent handle")
  end
  if self.closed then input.raise("cancelled", "manager is closed") end
  if #self.queue >= self.capacity then
    input.raise("queue-full", "delegation queue capacity reached")
  end
  local node = parent.node:child(scope, additional_policy)
  self.sequence = self.sequence + 1
  local handle = new_handle(self, node, "child-" .. tostring(self.sequence))
  local now = self:timestamp()
  local task = {
    id = handle.id,
    parent_session_id = parent.id,
    agent_id = "candidate",
    mode = "isolated",
    status = M.STATUS_QUEUED,
    output = "",
    error = "",
    created_at = now,
    updated_at = now,
  }
  local queued = {
    handle = handle,
    prompt = tostring(prompt or ""),
    task = task,
    done = false,
    runner_entered = false,
  }
  self.handles[handle.id] = handle
  self.tasks[handle.id] = queued
  self.queue[#self.queue + 1] = queued
  return handle
end

function Manager:launch_json(parent, data)
  local prompt, scope = input.parse_launch(data)
  return self:launch(parent, prompt, scope, nil)
end

function Manager:finish_locked(queued, status, output, error_message)
  if queued.done then return end
  queued.done = true
  queued.task.status = status
  if output ~= nil then queued.task.output = output end
  if error_message ~= nil then queued.task.error = error_message end
  queued.task.updated_at = self:timestamp()
end

function Manager:cancel(handle)
  if not self:owns_locked(handle) then
    input.raise("parent-denied", "unknown parent handle")
  end
  handle.node:cancel()
  for _, queued in pairs(self.tasks) do
    if queued.task.status == M.STATUS_QUEUED and queued.handle.node:is_cancelled() then
      self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
    end
  end
  self:compact_queue()
end

function Manager:compact_queue()
  local remaining = {}
  for _, queued in ipairs(self.queue) do
    if not queued.done then remaining[#remaining + 1] = queued end
  end
  self.queue = remaining
end

function Manager:copy_task(task)
  local out = {}
  for key, value in pairs(task) do out[key] = value end
  return out
end

function Manager:copy_request(queued)
  return {
    parent_session_id = queued.task.parent_session_id,
    agent_id = "candidate",
    prompt = queued.prompt,
    mode = "isolated",
  }
end

function Manager:run_queued(queued)
  queued.runner_entered = true
  local node = queued.handle.node
  local ok, result
  self.active = self.active + 1
  if self.runner ~= nil then
    ok, result = pcall(self.runner.run, self.runner, self:copy_request(queued))
  else
    ok, result = pcall(node.run, node, models.session({ id = queued.handle.id }), queued.prompt)
  end
  self.active = self.active - 1
  local failure = nil
  if not ok then
    failure = result
    result = nil
  end
  local canceled = node:is_cancelled() or self.closed
    or queued.task.status == M.STATUS_CANCELED
    or (failure ~= nil and input.is_delegation_error(failure) and failure.reason == "cancelled")
    or (failure ~= nil and errors.code(failure) == "AGENT_CANCELLED")
  if failure == nil then
    if canceled then
      self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
    else
      local output = type(result) == "table" and result.output ~= nil and tostring(result.output)
        or tostring(result)
      self:finish_locked(queued, M.STATUS_COMPLETED, output, nil)
    end
  elseif canceled then
    self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
  else
    local message = type(failure) == "table" and failure.message or tostring(failure)
    self:finish_locked(queued, M.STATUS_FAILED, nil, tostring(message))
  end
end

function Manager:process_next()
  local queued = nil
  for index, item in ipairs(self.queue) do
    if queued == nil or index == 1 then
      queued = item
      table.remove(self.queue, index)
      break
    end
  end
  if queued == nil then return false end
  if self.before_claim ~= nil then pcall(self.before_claim, queued) end
  if self.closed or queued.task.status ~= M.STATUS_QUEUED then
    if queued.task.status == M.STATUS_QUEUED then
      self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
    end
    return true
  end
  if queued.handle.node:is_cancelled() then
    self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
    return true
  end
  queued.task.status = M.STATUS_RUNNING
  queued.task.updated_at = self:timestamp()
  self:run_queued(queued)
  return true
end

function Manager:drain()
  while self:process_next() do end
end

function Manager:wait(handle, timeout)
  if not self:owns_locked(handle) or handle == self.root_handle then
    input.raise("parent-denied", "unknown or non-task handle")
  end
  local queued = self.tasks[handle.id]
  while not queued.done do
    if self:process_next() then
    else
      break
    end
  end
  if not queued.done then
    input.raise("timeout", "delegation wait timed out")
  end
  return self:copy_task(queued.task)
end

function Manager:close(timeout)
  if not self.closed then
    self.closed = true
    for _, queued in pairs(self.tasks) do
      if queued.task.status == M.STATUS_QUEUED then
        self:finish_locked(queued, M.STATUS_CANCELED, nil, nil)
      end
    end
    self.queue = {}
  end
  self.root_node:cancel()
  return self.active == 0
end

return M
