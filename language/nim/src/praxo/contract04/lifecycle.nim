import std/[locks, monotimes, os, tables, times, typedthreads]

import ./config_schema

type
  PartialResourceError04* = object of Exception
    resource*: string

  OpenProc04* = proc(): string {.closure.}
  CloseProc04* = proc(resource: string) {.closure.}

proc raisePartialResource04*(resource: string) {.noreturn.} =
  var err = newException(PartialResourceError04, "partial resource preparation failure")
  err.resource = resource
  raise err

type
  SharedLeaseState = object
    lock: Lock
    releaseRequested: bool
    openDone: bool
    openOk: bool
    hasResource: bool
    resourceLen: int
    resourceBuf: array[1024, char]
    closeStarted: bool
    closeDone: bool
    closeFailed: bool
    closeIncomplete: bool

  LeaseCallbacks04 = ref object
    openFn: OpenProc04
    closeFn: CloseProc04

  OpenJobShared = object
    state: ptr SharedLeaseState
    cbId: int

  CloseJobShared = object
    state: ptr SharedLeaseState
    cbId: int
    resourceLen: int
    resourceBuf: array[1024, char]

  LifetimeEntry04 = ref object
    state: ptr SharedLeaseState
    cbId: int
    path: string

  OwnedLifetime04* = ref object
    entries: seq[LifetimeEntry04]
    releasing: bool
    released: bool
    releaseResult: seq[Diagnostic04]
    cleanupTimeoutMs: int

var
  cbRegistryLock: Lock
  cbRegistry: Table[int, LeaseCallbacks04]
  cbRegistryNext = 1

initLock(cbRegistryLock)

proc registerCallbacks04(pair: LeaseCallbacks04): int =
  cbRegistryLock.acquire()
  result = cbRegistryNext
  inc cbRegistryNext
  cbRegistry[result] = pair
  cbRegistryLock.release()

proc lookupCallbacks04(id: int): LeaseCallbacks04 =
  cbRegistryLock.acquire()
  try:
    result = cbRegistry.getOrDefault(id, nil)
  finally:
    cbRegistryLock.release()

proc storeResource(st: ptr SharedLeaseState, token: string) =
  let n = min(token.len, 1023)
  st[].resourceLen = n
  if n > 0:
    copyMem(addr st[].resourceBuf[0], unsafeAddr token[0], n)
  st[].resourceBuf[n] = '\0'

proc readResource(st: ptr SharedLeaseState): string =
  result = newString(st[].resourceLen)
  if st[].resourceLen > 0:
    copyMem(addr result[0], addr st[].resourceBuf[0], st[].resourceLen)

proc closeWorker(arg: pointer) {.thread.} =
  let job = cast[ptr CloseJobShared](arg)
  let st = job[].state
  var pair: LeaseCallbacks04
  {.cast(gcsafe).}:
    pair = lookupCallbacks04(job[].cbId)
  var failed = false
  var token = ""
  try:
    token = newString(job[].resourceLen)
    if job[].resourceLen > 0:
      copyMem(addr token[0], addr job[].resourceBuf[0], job[].resourceLen)
  except Exception:
    failed = true
  if not failed:
    if pair.isNil or pair.closeFn.isNil:
      failed = true
    else:
      try:
        {.cast(gcsafe).}:
          pair.closeFn(token)
      except Exception:
        failed = true
  st[].lock.acquire()
  st[].closeFailed = failed
  st[].closeDone = true
  st[].lock.release()

proc startCloseLocked(st: ptr SharedLeaseState, cbId: int): ptr Thread[pointer] =
  st[].closeStarted = true
  let job = cast[ptr CloseJobShared](allocShared0(sizeof(CloseJobShared)))
  job[].state = st
  job[].cbId = cbId
  job[].resourceLen = st[].resourceLen
  if job[].resourceLen > 0:
    copyMem(addr job[].resourceBuf[0], addr st[].resourceBuf[0], job[].resourceLen)
  result = cast[ptr Thread[pointer]](allocShared0(sizeof(Thread[pointer])))
  createThread(result[], closeWorker, cast[pointer](job))

proc pollUntilFlag(st: ptr SharedLeaseState, timeoutMs: int): bool =
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while true:
    st[].lock.acquire()
    let done = st[].closeDone
    st[].lock.release()
    if done:
      return true
    if getMonoTime() >= deadline:
      return false
    sleep(1)

proc runBoundedClose(st: ptr SharedLeaseState, cbId: int, timeoutMs: int): bool =
  var thr: ptr Thread[pointer] = nil
  st[].lock.acquire()
  if st[].closeDone:
    let ok = not st[].closeFailed
    st[].lock.release()
    return ok
  if not st[].closeStarted:
    thr = startCloseLocked(st, cbId)
  st[].lock.release()
  if pollUntilFlag(st, timeoutMs):
    if not thr.isNil:
      joinThread(thr[])
    st[].lock.acquire()
    result = not st[].closeFailed
    st[].lock.release()
  else:
    st[].lock.acquire()
    st[].closeIncomplete = true
    st[].lock.release()
    result = false

proc openWorker(arg: pointer) {.thread.} =
  let job = cast[ptr OpenJobShared](arg)
  let st = job[].state
  var pair: LeaseCallbacks04
  {.cast(gcsafe).}:
    pair = lookupCallbacks04(job[].cbId)
  var token = ""
  var openOk = false
  var hasRes = false
  try:
    if pair.isNil or pair.openFn.isNil:
      openOk = false
    else:
      {.cast(gcsafe).}:
        token = pair.openFn()
      openOk = true
      hasRes = true
  except PartialResourceError04 as error:
    openOk = false
    if error.resource.len > 0:
      hasRes = true
      token = error.resource
  except Exception:
    openOk = false

  var shouldStartClose = false
  st[].lock.acquire()
  st[].openOk = openOk
  st[].hasResource = hasRes
  if hasRes:
    storeResource(st, token)
  st[].openDone = true
  if st[].releaseRequested and hasRes and not st[].closeStarted:
    shouldStartClose = true
  elif st[].releaseRequested and not hasRes and not st[].closeStarted:
    st[].closeStarted = true
    st[].closeDone = true
  st[].lock.release()

  if shouldStartClose:
    discard runBoundedClose(st, job[].cbId, 1000)

proc leaseReleaseBounded04(entry: LifetimeEntry04, timeoutMs: int): tuple[ok: bool, incomplete: bool] =
  let st = entry.state
  st[].lock.acquire()
  if st[].closeDone:
    let ok = not st[].closeFailed
    let inc = st[].closeIncomplete
    st[].lock.release()
    return (ok and not inc, inc)
  st[].releaseRequested = true
  if st[].openDone and not st[].closeStarted and st[].hasResource:
    let thr = startCloseLocked(st, entry.cbId)
    st[].lock.release()
    if pollUntilFlag(st, timeoutMs):
      joinThread(thr[])
      st[].lock.acquire()
      let ok = not st[].closeFailed
      st[].lock.release()
      return (ok, false)
    return (false, true)
  elif st[].openDone and not st[].hasResource:
    st[].closeStarted = true
    st[].closeDone = true
    st[].lock.release()
    return (true, false)
  st[].lock.release()

  if pollUntilFlag(st, timeoutMs):
    st[].lock.acquire()
    let ok = not st[].closeFailed and not st[].closeIncomplete
    let inc = st[].closeIncomplete
    st[].lock.release()
    return (ok and not inc, inc)
  return (false, true)

proc newLifetime04*(cleanupTimeoutMs: int = 1000): OwnedLifetime04 =
  let bounded = if cleanupTimeoutMs > 0: cleanupTimeoutMs else: 1
  result = OwnedLifetime04(entries: @[], cleanupTimeoutMs: bounded)

proc releaseLifetime04*(lifetime: OwnedLifetime04): seq[Diagnostic04] =
  if lifetime.isNil:
    return @[]
  if lifetime.released:
    return lifetime.releaseResult
  lifetime.releasing = true
  var diags: seq[Diagnostic04] = @[]
  for index in countdown(lifetime.entries.high, 0):
    let entry = lifetime.entries[index]
    let outcome = leaseReleaseBounded04(entry, lifetime.cleanupTimeoutMs)
    if not outcome.ok:
      let code = if outcome.incomplete: "CONFIG_CLEANUP_INCOMPLETE" else: "CONFIG_CLEANUP_FAILED"
      diags.add(diag04("binding", code, entry.path,
        "candidate resource cleanup did not complete successfully"))
  lifetime.releaseResult = diags
  lifetime.released = true
  return diags

proc openOwned04*(lifetime: OwnedLifetime04, path: string,
                  openProc: OpenProc04, closeProc: CloseProc04,
                  failureCode: string = "CONFIG_BINDING_UNRESOLVED",
                  openTimeoutMs: int = 5000): string =
  if openTimeoutMs <= 0 or lifetime.cleanupTimeoutMs <= 0:
    raiseConfig04(@[diag04("binding", failureCode, path,
      "candidate preparation bounds are unavailable")])
  let cbId = registerCallbacks04(LeaseCallbacks04(openFn: openProc, closeFn: closeProc))
  let st = cast[ptr SharedLeaseState](allocShared0(sizeof(SharedLeaseState)))
  initLock(st[].lock)
  let entry = LifetimeEntry04(state: st, cbId: cbId, path: path)
  lifetime.entries.add(entry)

  let job = cast[ptr OpenJobShared](allocShared0(sizeof(OpenJobShared)))
  job[].state = st
  job[].cbId = cbId
  let thr = cast[ptr Thread[pointer]](allocShared0(sizeof(Thread[pointer])))
  createThread(thr[], openWorker, cast[pointer](job))

  let deadline = getMonoTime() + initDuration(milliseconds = openTimeoutMs)
  var completed = false
  while true:
    st[].lock.acquire()
    completed = st[].openDone
    st[].lock.release()
    if completed or getMonoTime() >= deadline:
      break
    sleep(1)

  if not completed:
    st[].lock.acquire()
    completed = st[].openDone
    if not completed:
      st[].releaseRequested = true
      st[].lock.release()
      raiseConfig04(@[diag04("binding", failureCode, path,
        "candidate resource preparation timed out")])
    st[].lock.release()
    completed = true

  joinThread(thr[])
  st[].lock.acquire()
  let openOk = st[].openOk and st[].hasResource
  let token = readResource(st)
  st[].lock.release()

  if not openOk:
    st[].lock.acquire()
    st[].releaseRequested = true
    st[].lock.release()
    discard runBoundedClose(st, cbId, lifetime.cleanupTimeoutMs)
    raiseConfig04(@[diag04("binding", failureCode, path,
      "candidate resource preparation failed")])

  result = token
