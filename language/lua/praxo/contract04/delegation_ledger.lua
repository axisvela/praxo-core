local input = require("praxo.contract04.delegation_input")

local M = {}

local UNITS = { childRuns = true, modelCalls = true, toolCalls = true }

local Ledger = {}
Ledger.__index = Ledger

function M.new_ledger(limits)
  return setmetatable({
    limits = limits,
    used = { childRuns = 0, modelCalls = 0, toolCalls = 0 },
    reserved = { childRuns = 0, modelCalls = 0, toolCalls = 0 },
    pending = {},
    pending_order = {},
    named_pending = {},
    used_keys = {},
  }, Ledger)
end

function Ledger:reserve_locked(owner, unit)
  if not UNITS[unit] then input.raise("input-denied", "unknown budget unit") end
  if owner:is_cancelled() then input.raise("cancelled", "owner is canceled") end
  local limit = input.limit_for(self.limits, unit)
  if self.used[unit] + self.reserved[unit] >= limit then
    input.raise("budget-denied", "shared delegation budget exhausted")
  end
  local reservation = {
    ledger = self,
    owner = owner,
    unit = unit,
    state = 0,
  }
  function reservation:dispatch() return self.ledger:dispatch_reservation(self) end
  function reservation:release() return self.ledger:release_reservation(self) end
  self.reserved[unit] = self.reserved[unit] + 1
  self.pending[reservation] = true
  self.pending_order[#self.pending_order + 1] = reservation
  return reservation
end

function Ledger:reserve(owner, unit)
  return self:reserve_locked(owner, unit)
end

function Ledger:reserve_named(owner, unit, key)
  if self.used_keys[key] then
    input.raise("reservation-denied", "reservation key was already used")
  end
  local reservation = self:reserve_locked(owner, unit)
  self.used_keys[key] = true
  self.named_pending[key] = reservation
  return reservation
end

function Ledger:dispatch_named(key)
  local reservation = self.named_pending[key]
  if reservation == nil then
    input.raise("reservation-denied", "unknown named reservation")
  end
  self.named_pending[key] = nil
  return self:dispatch_reservation_locked(reservation)
end

function Ledger:release_named(key)
  local reservation = self.named_pending[key]
  if reservation == nil then
    input.raise("reservation-denied", "unknown named reservation")
  end
  self.named_pending[key] = nil
  if reservation.state ~= 0 then
    input.raise("reservation-denied", "reservation cannot be released")
  end
  return self:release_locked(reservation)
end

function Ledger:usage()
  return {
    self.used.childRuns,
    self.used.modelCalls,
    self.used.toolCalls,
  }
end

function Ledger:release_locked(reservation)
  self.reserved[reservation.unit] = self.reserved[reservation.unit] - 1
  self.pending[reservation] = nil
  reservation.state = 2
end

function Ledger:release_canceled()
  local list = {}
  for _, reservation in ipairs(self.pending_order) do
    if self.pending[reservation] and reservation.owner:is_cancelled() then
      list[#list + 1] = reservation
    end
  end
  for _, reservation in ipairs(list) do
    self:release_locked(reservation)
  end
  for key, reservation in pairs(self.named_pending) do
    if reservation.state ~= 0 then self.named_pending[key] = nil end
  end
end

function Ledger:dispatch_reservation_locked(reservation)
  if reservation.state ~= 0 then
    input.raise("reservation-denied", "reservation is no longer pending")
  end
  if reservation.owner:is_cancelled() then
    self:release_locked(reservation)
    input.raise("cancelled", "owner is canceled")
  end
  self.reserved[reservation.unit] = self.reserved[reservation.unit] - 1
  self.used[reservation.unit] = self.used[reservation.unit] + 1
  self.pending[reservation] = nil
  reservation.state = 1
end

function Ledger:dispatch_reservation(reservation)
  return self:dispatch_reservation_locked(reservation)
end

function Ledger:release_reservation(reservation)
  if reservation.state ~= 0 then
    input.raise("reservation-denied", "reservation cannot be released")
  end
  return self:release_locked(reservation)
end

function M.new_prepared(reservation, invoke, authorize)
  local call = { reservation = reservation }
  function call:dispatch()
    if self.authorize then
      local ok, err = pcall(self.authorize)
      if not ok then
        if self.reservation.state == 0 then
          pcall(function() self.reservation:release() end)
        end
        error(err, 0)
      end
    end
    self.reservation:dispatch()
    return self.invoke()
  end
  call.authorize = authorize
  call.invoke = invoke
  return call
end

return M
