import std/[monotimes, strutils, sysrand, times]
import ./errors

type
  LifecycleRecord* = object
    phase*, name*, id*, parentId*, runId*, actionId*, attemptId*: string
    outcome*, code*, category*, operation*: string
    atUnixNano*, durationNano*: int64
  LifecycleObserver* = proc(record: LifecycleRecord) {.closure.}
  LifecycleSpan* = ref object
    record: LifecycleRecord
    started: MonoTime
    closed: bool
  LifecycleContext = ref object
    observer: LifecycleObserver
    runId: string
    active: seq[LifecycleSpan]
    all: seq[LifecycleSpan]
  LifecycleScope* = object
    previous: LifecycleContext

var context {.threadvar.}: LifecycleContext

proc lifecycleId*(): string =
  var bytes: array[16, byte]
  if not urandom(bytes):
    raise newException(IOError, "execution identity unavailable")
  bytes[6] = (bytes[6] and 15) or 64
  bytes[8] = (bytes[8] and 63) or 128
  for i, value in bytes:
    if i in [4, 6, 8, 10]: result.add('-')
    result.add(toHex(value, 2).toLowerAscii())

proc notify(record: LifecycleRecord) =
  if context.isNil or context.observer.isNil: return
  try: context.observer(record)
  except CatchableError: discard

proc enterLifecycle*(observer: LifecycleObserver, runId: string): LifecycleScope =
  result.previous = context
  context = LifecycleContext(observer: observer, runId: runId)

proc startLifecycleSpan*(name: string, parent: LifecycleSpan = nil): LifecycleSpan =
  if context.isNil: return nil
  var ancestor = parent
  if ancestor.isNil and context.active.len > 0:
    ancestor = context.active[^1]
  let now = getTime()
  result = LifecycleSpan(started: getMonoTime(), record: LifecycleRecord(
    phase: "start", name: name, id: lifecycleId(), runId: context.runId,
    atUnixNano: now.toUnix * 1_000_000_000 + now.nanosecond.int64,
    code: "OK", category: "none", operation: name))
  if not ancestor.isNil:
    result.record.parentId = ancestor.record.id
    result.record.actionId = ancestor.record.actionId
  if name in ["model.generate", "tool.invoke"]:
    result.record.actionId = result.record.id
  if name in ["model.attempt", "tool.attempt"]:
    result.record.attemptId = result.record.id
  context.active.add(result)
  context.all.add(result)
  notify(result.record)

proc lifecycleOutcome*(code: string): string =
  if code == "OK": return "completed"
  if code in ["AGENT_POLICY_DENIED", "AGENT_TOOL_NOT_ALLOWED",
              "AGENT_APPROVAL_DENIED"]: return "policy-denied"
  if code in ["AGENT_CANCELLED", "AGENT_ABORTED"]: return "cancelled"
  if code.contains("TIMEOUT") or code.contains("DEADLINE"): return "timeout"
  return "failed"

proc finishLifecycleSpan*(span: LifecycleSpan, code: string = "OK") =
  if span.isNil or span.closed or context.isNil: return
  span.closed = true
  span.record.phase = "end"
  span.record.code = code
  span.record.outcome = lifecycleOutcome(code)
  span.record.category = if code == "OK": "none" else: "execution"
  span.record.durationNano = max(0'i64, (getMonoTime() - span.started).inNanoseconds)
  for i in countdown(context.active.high, 0):
    if context.active[i] == span: context.active.delete(i)
  notify(span.record)

proc suspendLifecycleSpan*(span: LifecycleSpan) =
  if context.isNil: return
  for i in countdown(context.active.high, 0):
    if context.active[i] == span: context.active.delete(i)

proc activateLifecycleSpan*(span: LifecycleSpan) =
  if not context.isNil and not span.isNil and not span.closed:
    context.active.add(span)

proc leaveLifecycle*(scope: LifecycleScope, code: string = "OK") =
  if not context.isNil:
    for i in countdown(context.all.high, 0):
      finishLifecycleSpan(context.all[i], code)
  context = scope.previous

template observeLifecycle*(name: string, body: untyped): untyped =
  block:
    let lifecycleSpan = startLifecycleSpan(name)
    var lifecycleCode = "OK"
    try:
      body
    except CatchableError as lifecycleError:
      lifecycleCode = errorCode(lifecycleError)
      raise
    finally:
      finishLifecycleSpan(lifecycleSpan, lifecycleCode)
