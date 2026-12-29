import std/options

type
  CorrelationRecord* = object
    runId*: string
    rootRunId*: string
    parentRunId*: string
    sessionId*: string

var currentState {.threadvar.}: Option[CorrelationRecord]

proc currentCorrelationSnapshot*(): Option[CorrelationRecord] =
  return currentState

proc enterCorrelation*(runId: string,
                       sessionId: string): Option[CorrelationRecord] =
  result = currentState
  let parent = currentState
  var rootRunId = runId
  var parentRunId = ""
  if parent.isSome:
    let value = parent.get()
    if value.runId.len > 0:
      rootRunId = if value.rootRunId.len > 0: value.rootRunId else: value.runId
      parentRunId = value.runId
  currentState = some(CorrelationRecord(
    runId: runId, rootRunId: rootRunId, parentRunId: parentRunId,
    sessionId: sessionId))

proc leaveCorrelation*(previous: Option[CorrelationRecord]) =
  currentState = previous
