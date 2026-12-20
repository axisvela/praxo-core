import std/monotimes
import std/options
import std/strutils

import ./errors

const
  EXECUTION_STATES* = ["succeeded", "failed", "cancelled"]
  EFFECT_CERTAINTIES* = ["committed", "no-effect", "unknown"]
  METRIC_FIELDS* = ["code", "category", "operation"]

type
  ExecutionOutcome* = object
    state*: string
    reason*: string
    effectCertainty*: string
    retryAuthorized*: bool

  DeadlineScope* = object
    previousActive: bool
    previousTicks: int64
    previousOwned: bool

  OutcomeRecord* = object
    runId*: string
    sessionId*: string
    state*: string
    reason*: string
    effectCertainty*: string
    retryAuthorized*: bool

  OutcomeLedger* = proc(record: OutcomeRecord) {.closure.}

  MemoryOutcomeLedger* = ref object
    records*: seq[OutcomeRecord]

var deadlineActiveFlag {.threadvar.}: bool
var deadlineAtTicks {.threadvar.}: int64
var deadlineOwnedFlag {.threadvar.}: bool

proc deadlineNowTicks(): int64 =
  return ticks(getMonoTime())

proc enterDeadline*(timeoutMs: int): DeadlineScope =
  result = DeadlineScope(previousActive: deadlineActiveFlag,
                         previousTicks: deadlineAtTicks,
                         previousOwned: deadlineOwnedFlag)
  if timeoutMs > 0:
    deadlineActiveFlag = true
    deadlineAtTicks = deadlineNowTicks() + int64(timeoutMs) * 1_000_000
    deadlineOwnedFlag = true
  else:
    deadlineActiveFlag = false
    deadlineAtTicks = 0
    deadlineOwnedFlag = false

proc close*(scope: var DeadlineScope) =
  deadlineActiveFlag = scope.previousActive
  deadlineAtTicks = scope.previousTicks
  deadlineOwnedFlag = scope.previousOwned

proc deadlineActive*(): bool =
  return deadlineActiveFlag

proc currentDeadlineMs*(): Option[int64] =
  if not deadlineActiveFlag:
    return none(int64)
  return some(deadlineAtTicks div 1_000_000)

proc remainingTimeMs*(): Option[int64] =
  if not deadlineActiveFlag:
    return none(int64)
  let remaining = deadlineAtTicks - deadlineNowTicks()
  if remaining <= 0:
    return some(int64(0))
  return some(remaining div 1_000_000)

proc deadlineExpired*(): bool =
  return deadlineActiveFlag and deadlineNowTicks() >= deadlineAtTicks

proc deadlineOwned*(): bool =
  return deadlineActiveFlag and deadlineOwnedFlag

proc newMemoryOutcomeLedger*(): MemoryOutcomeLedger =
  return MemoryOutcomeLedger(records: @[])

proc validateOutcomeRecord*(record: OutcomeRecord) =
  if record.runId.strip.len == 0:
    raise newException(ValueError, "execution: outcome run id required")
  if record.state notin EXECUTION_STATES:
    raise newException(ValueError, "execution: invalid state: " & record.state)
  if record.reason.strip.len == 0:
    raise newException(ValueError, "execution: reason code required")
  if record.effectCertainty notin EFFECT_CERTAINTIES:
    raise newException(ValueError, "execution: invalid effect certainty")
  if record.retryAuthorized and record.effectCertainty == "unknown":
    raise newException(ValueError, "execution: retry requires known effect certainty")

proc recordOutcome*(ledger: MemoryOutcomeLedger, record: OutcomeRecord) =
  validateOutcomeRecord(record)
  for index in 0 ..< ledger.records.len:
    if ledger.records[index].runId == record.runId:
      ledger.records[index] = record
      return
  ledger.records.add(record)

proc loadOutcome*(ledger: MemoryOutcomeLedger, runId: string): Option[OutcomeRecord] =
  for record in ledger.records:
    if record.runId == runId:
      return some(record)
  return none(OutcomeRecord)

proc allRecords*(ledger: MemoryOutcomeLedger): seq[OutcomeRecord] =
  return ledger.records

proc newExecutionOutcome*(state: string = "failed", reason: string = "",
                          effectCertainty: string = "unknown",
                          effectVerified: bool = false,
                          retrySafe: bool = false): ExecutionOutcome =
  if state notin EXECUTION_STATES:
    raise newException(ValueError, "invalid execution state: " & state)
  if effectCertainty notin EFFECT_CERTAINTIES:
    raise newException(ValueError, "invalid effect certainty: " & effectCertainty)
  let retry = effectVerified and retrySafe and effectCertainty != "unknown"
  return ExecutionOutcome(
    state: state,
    reason: reason,
    effectCertainty: effectCertainty,
    retryAuthorized: retry
  )

proc outcome*(error: CandidateError, state: string = "failed", reason: string = "",
              effectCertainty: string = "unknown",
              effectVerified: bool = false,
              retrySafe: bool = false): ExecutionOutcome =
  let why = if reason.len > 0: reason else: error.code
  return newExecutionOutcome(state, why, effectCertainty,
                             effectVerified, retrySafe)

proc metricLabels*(code, category, operation: string,
                   extra: seq[(string, string)] = @[]): seq[(string, string)] =
  for entry in extra:
    if entry[0] notin METRIC_FIELDS:
      raise newException(ValueError, "invalid metric label: " & entry[0])
  var labels: seq[(string, string)] = @[
    ("code", code),
    ("category", category),
    ("operation", operation),
  ]
  for entry in extra:
    for index in 0 ..< labels.len:
      if labels[index][0] == entry[0]:
        labels[index] = (entry[0], entry[1])
  return labels

proc metricLabels*(error: CandidateError,
                   extra: seq[(string, string)] = @[]): seq[(string, string)] =
  return metricLabels(error.code, error.category, error.operation, extra)
