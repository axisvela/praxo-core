import std/[atomics, json, os, times]

import praxo/agent
import praxo/errors
import praxo/jsonutil
import praxo/models
import praxo/contract04/delegation
import praxo/contract04/delegation_types
import praxo/contract04/delegation_agent
import ./spec04_support

proc lifecycleManager04(children, models, tools, workers: int): DelegationManager04 =
  newDelegation04(%2, limitsJson04(children, models, tools), @["read"], @["read"], @["read"],
    workers = workers, queueCapacity = 64)

proc releaseGateWorker(arg: pointer) {.thread.} =
  sleep(20)
  discard cast[ptr Atomic[int]](arg)[].fetchAdd(1)

proc workerLifecycleSuite04*() =
  var tests = 0

  for round in 0 ..< 50:
    let m = lifecycleManager04(4, 8, 2, 2)
    let task = launchAgent04(m, rootNode04(m), @[], staticModel("ok-" & $round),
      Session(id: "cycle-" & $round), "go")
    let res = waitTask04(m, task)
    check04(res.state == "completed" and res.output == "ok-" & $round,
      "cycle completes: " & $res)
    closeDelegation04(m)
    closeDelegation04(m)
    check04(waitTask04(m, task).state == "completed",
      "terminal state survives idempotent close")
  inc tests

  for round in 0 ..< 20:
    let m = lifecycleManager04(4, 4, 2, 1)
    pauseDelegation04(m)
    let entered = newCounter04()
    let model = callbackModel(proc(request: Request): Response =
      discard entered.inc()
      return newResponse(newMessageAssistant("unexpected")))
    let first = launchAgent04(m, rootNode04(m), @[], model,
      Session(id: "q1-" & $round), "go")
    let second = launchAgent04(m, rootNode04(m), @[], model,
      Session(id: "q2-" & $round), "go")
    closeDelegation04(m)
    check04(waitTask04(m, first).state == "cancelled" and
      waitTask04(m, second).state == "cancelled",
      "queued tasks cancelled by close")
    check04(entered.value == 0, "closed queued tasks never enter runner")
    var rejected = false
    try:
      discard launchAgent04(m, rootNode04(m), @[], staticModel("x"),
        Session(id: "after-close"), "go")
    except CatchableError as error:
      rejected = errorCode(error) == "AGENT_INVALID_OPTIONS"
    check04(rejected, "closed manager rejects launch")
  inc tests

  let inflight = lifecycleManager04(2, 4, 2, 1)
  var started: Atomic[int]
  var releaseGate: Atomic[int]
  var finished: Atomic[int]
  let slowModel = callbackModel(proc(request: Request): Response =
    discard started.fetchAdd(1)
    while releaseGate.load() == 0:
      sleep(1)
    discard finished.fetchAdd(1)
    return newResponse(newMessageAssistant("slow-ok")))
  let slowTask = launchAgent04(inflight, rootNode04(inflight), @[], slowModel,
    Session(id: "slow"), "go")
  while started.load() == 0:
    sleep(1)
  var releaserThread: Thread[pointer]
  createThread(releaserThread, releaseGateWorker, cast[pointer](addr releaseGate))
  closeDelegation04(inflight)
  check04(finished.load() == 1, "close joined active worker after completion")
  check04(waitTask04(inflight, slowTask).state == "completed" and
    waitTask04(inflight, slowTask).output == "slow-ok",
    "in-flight result preserved across close")
  joinThread(releaserThread)
  inc tests

  echo "SPEC04 worker lifecycle tests=", tests, " cycles=50 queued=20 inflight=1 passed"
